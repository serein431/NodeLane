import Foundation
import Darwin
import Network

public enum Routing {
    public static let tunnelAddresses = ["172.30.253.1/30", "fd91:848f:634e:1::1/126"]

    public static func configuration(plan: LanePlan, interface: String, snapshot: NetworkSnapshot,
                                     routes: [UUID: [Data]] = [:]) throws -> Data {
        let assigned = try LaunchRequest(plan: plan, routes: routes).outbounds()
        try snapshot.checkStart()
        guard validInterface(interface), snapshot.interface == interface else { throw PlanError("分流接口名称无效。") }
        guard !plan.activeRules.isEmpty else { throw PlanError("请先为应用选择节点。") }

        var outbounds: [[String: Any]] = [["type": "direct", "tag": "direct"]]
        outbounds.append(contentsOf: assigned)

        // A child app or executable explicitly selected by the user takes precedence over its enclosing bundle.
        var rules: [[String: Any]] = []
        for rule in plan.activeRules.sorted(by: { $0.path.count > $1.path.count }) {
            guard let node = rule.nodeID else { continue }
            let pattern = try processPattern(path: rule.path)
            rules.append(["process_path_regex": [pattern], "action": "route", "outbound": node.uuidString])
        }
        let tun: [String: Any] = [
            "type": "tun", "interface_name": interface, "address": tunnelAddresses,
            "auto_route": true, "dns_mode": "disabled", "stack": "mixed",
            "route_exclude_address": snapshot.exclusions.sorted()
        ]
        let config: [String: Any] = [
            "log": ["level": "warn"],
            "dns": ["servers": [["tag": "system", "type": "local"]]],
            "inbounds": [tun], "outbounds": outbounds,
            "route": ["rules": rules, "auto_detect_interface": true, "find_process": true,
                      "default_domain_resolver": "system", "final": "direct"]
        ]
        return try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    static func processPattern(path: String) throws -> String {
        let url = URL(fileURLWithPath: path)
        guard path.hasPrefix("/"), path == url.standardizedFileURL.path,
              !path.hasPrefix("/dev/"), !path.hasPrefix("/System/Library/"),
              !path.hasPrefix("/usr/libexec/"), !path.hasPrefix("/sbin/"),
              !["LaneHelper", "NodeLane", "sing-box"].contains(url.lastPathComponent) else {
            throw PlanError("请选择普通应用或可执行文件。")
        }
        // sing-box accepts Go RE2 expressions. Escape metacharacters only, including a literal backslash.
        // macOS can report /tmp and /var executables with their physical /private prefix.
        let alias = path.hasPrefix("/private/tmp/") || path.hasPrefix("/private/var/")
        let canonical = alias ? String(path.dropFirst("/private".count)) : path
        let prefix = canonical.hasPrefix("/tmp/") || canonical.hasPrefix("/var/") ? "^(/private)?" : "^"
        let literal = canonical.reduce(into: "") { result, character in
            if #"\.+*?()|[]{}^$"#.contains(character) { result.append("\\") }
            result.append(character)
        }
        return prefix + literal + (url.pathExtension.lowercased() == "app" ? "/Contents/.+$" : "$")
    }

    static func validInterface(_ name: String) -> Bool {
        guard name.hasPrefix("utun"), let unit = Int(name.dropFirst(4)) else { return false }
        return (1024...32767).contains(unit) && name == "utun\(unit)"
    }

    public static func snapshot(interface: String) throws -> NetworkSnapshot {
        guard validInterface(interface) else { throw PlanError("分流接口名称无效。") }
        let index = if_nametoindex(interface)
        let routes = try read("/usr/sbin/netstat", ["-rn"])
        let dns = try read("/usr/sbin/scutil", ["--dns"])
        guard index == if_nametoindex(interface) else { throw PlanError("网络接口正在切换，请稍后重试。") }
        return try NetworkSnapshot(interface: interface, index: index, routes: routes, dns: dns)
    }

    private static func read(_ executable: String, _ arguments: [String]) throws -> String {
        let task = Process()
        let output = Pipe()
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/usr/sbin:/bin:/sbin"]
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.standardOutput = output
        try task.run()
        let deadline = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: deadline)
        defer { deadline.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0, data.count <= 8_388_608,
              let text = String(data: data, encoding: .utf8) else { throw PlanError("暂时无法读取 macOS 网络状态。") }
        return text
    }
}

public struct NetworkSnapshot: Equatable, Sendable {
    public let interface: String
    public let index: UInt32
    public let exclusions: Set<String>
    public let conflict: String?
    public let online: Bool
    public let tunnelReady: Bool
    let tunnelRoutes: Set<String>
    let tunneledDNS: Set<String>

    public func checkStart() throws {
        if let conflict { throw PlanError(conflict) }
        guard index == 0, tunnelRoutes.isEmpty else { throw PlanError("分流接口仍在使用，请等待上次连接释放。") }
        guard online else { throw PlanError("网络尚未连接，请在网络恢复后重试。") }
    }

    init(interface: String, index: UInt32, routes: String, dns: String) throws {
        self.interface = interface
        self.index = index
        let table = try Route.table(routes)
        let owned = table.filter { $0.device == interface && $0.staticGateway }
        tunnelRoutes = Set(owned.map { "\($0.destination) \($0.gateway)" })
        tunnelReady = index != 0 && owned.contains { !$0.gateway.contains(":") } && owned.contains { $0.gateway.contains(":") }
        online = table.contains { $0.device != interface && $0.destination == "default" && !$0.isTunnel }
        let others = table.filter { $0.device != interface }
        if let competing = others.first(where: \.takesDefault) {
            conflict = "\(competing.device) 正在接管网络，请先关闭对应的 VPN 或 TUN。"
        } else if others.contains(where: { $0.overlapsTunnel(allowLocal: index != 0) }) {
            conflict = "分流地址与现有网络重叠，请检查其他 VPN 或 TUN。"
        } else {
            conflict = nil
        }

        let resolvers = Self.resolvers(dns)
        // A scoped IPv6 server can change its scope ID on wake. Keep the entire link-local block local.
        exclusions = resolvers.union(["fe80::/10", "169.254.0.0/16"])
        tunneledDNS = Set(resolvers.filter { resolver in
            guard let address = Prefix(resolver) else { return false }
            var best = -1
            var usesTunnel = false
            for route in table {
                guard let prefix = route.prefix, prefix.bits >= best, prefix.contains(address) else { continue }
                usesTunnel = route.device == interface || (prefix.bits == best && usesTunnel)
                best = prefix.bits
            }
            return usesTunnel
        })
    }

    static func resolvers(_ dns: String) -> Set<String> {
        var result: Set<String> = []
        for line in dns.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count == 3, parts[0].hasPrefix("nameserver["), parts[1] == ":",
                  let host = parts[2].split(separator: "%").first else { continue }
            if let ip = IPv4Address(String(host)), ip != .any, !ip.isLoopback, !ip.isMulticast, !ip.isLinkLocal {
                result.insert("\(ip)/32")
            } else if let ip = IPv6Address(String(host)), ip != .any, !ip.isLoopback, !ip.isMulticast, !ip.isLinkLocal {
                result.insert("\(ip)/128")
            }
        }
        return result
    }
}

/// Darwin abbreviates IPv4 routes, e.g. `192.168.1` or `128.0/1`.
private struct Prefix {
    let bytes: Data
    let bits: Int

    init?(_ destination: String) {
        let parts = destination.split(separator: "/")
        guard let value = parts.first?.split(separator: "%").first else { return nil }
        let naturalLength: Int
        if value.contains(":"), let ip = IPv6Address(String(value)) {
            bytes = ip.rawValue
            naturalLength = 128
        } else {
            let octets = value.split(separator: ".", omittingEmptySubsequences: false)
            let values = octets.compactMap { UInt8($0) }
            guard !values.isEmpty, values.count == octets.count, values.count <= 4 else { return nil }
            bytes = Data(values + Array(repeating: 0, count: 4 - values.count))
            naturalLength = values.count * 8
        }
        bits = parts.count == 1 ? naturalLength : (Int(parts[1]) ?? -1)
        guard (0...bytes.count * 8).contains(bits) else { return nil }
    }

    func contains(_ address: Prefix) -> Bool {
        guard address.bytes.count == bytes.count else { return false }
        let octets = bits / 8, remainder = bits % 8
        guard bytes.prefix(octets) == address.bytes.prefix(octets) else { return false }
        return remainder == 0 || (bytes[octets] ^ address.bytes[octets]) >> (8 - remainder) == 0
    }
}

private struct Route {
    let destination: String
    let gateway: String
    let flags: String
    let device: String
    let prefix: Prefix?

    static func table(_ text: String) throws -> [Route] {
        var deviceColumn: Int?
        var rows: [Route] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.first == "Destination" {
                deviceColumn = parts.firstIndex(of: "Netif")
                continue
            }
            guard let column = deviceColumn, parts.count > column, column >= 3,
                  parts[2].contains("U"), !parts[2].contains("I"), !parts[2].contains("R") else { continue }
            let destination = String(parts[0])
            rows.append(Route(destination: destination, gateway: String(parts[1]), flags: String(parts[2]),
                              device: String(parts[column]), prefix: Prefix(destination)))
        }
        guard deviceColumn != nil else { throw PlanError("暂时无法读取 macOS 路由表。") }
        return rows
    }

    var staticGateway: Bool {
        flags.contains("G") && flags.contains("S") && !flags.contains("W")
    }

    var isTunnel: Bool {
        ["utun", "tun", "tap", "ipsec", "ppp"].contains { device.hasPrefix($0) }
    }

    var takesDefault: Bool {
        guard isTunnel else { return false }
        if destination == "default" { return true }
        guard let prefix else { return false }
        // Split defaults are common when DNS hosts have been subtracted from a catch-all route.
        return prefix.bits <= 2 || (prefix.bits == 3 && prefix.bytes.count == 16 && prefix.bytes.first == 0x20)
    }

    private static let tunnelPrefixes = Routing.tunnelAddresses.compactMap(Prefix.init)

    func overlapsTunnel(allowLocal: Bool) -> Bool {
        guard let prefix, prefix.bits > 2 else { return false }
        return Self.tunnelPrefixes.contains { target in
            if allowLocal && device == "lo0" && prefix.bytes == target.bytes { return false }
            return prefix.contains(target) || target.contains(prefix)
        }
    }
}

public enum RecoveryDecision: Equatable, Sendable {
    case healthy, wait, restart, stop(String)
}

public struct NetworkRecovery: Sendable {
    private let baseline: NetworkSnapshot
    private var pending: Fault?
    private var firstSeen: TimeInterval = 0
    private var samples = 0

    private enum Fault: Equatable, Sendable {
        case unreadable, tunnel, dns(Set<String>)
    }

    /// Capture the baseline only after the core has installed its routes.
    public init(baseline: NetworkSnapshot) {
        self.baseline = baseline
    }

    public mutating func observe(_ snapshot: NetworkSnapshot?, coreAlive: Bool = true,
                                 now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> RecoveryDecision {
        guard let snapshot else {
            return persistent(.unreadable, now: now) ? .stop("持续无法读取网络状态，请检查连接。") : .wait
        }
        if let conflict = snapshot.conflict { return .stop(conflict) }
        if snapshot.interface != baseline.interface || (snapshot.index != 0 && snapshot.index != baseline.index) {
            return .stop("分流接口归属已改变，请检查其他网络工具。")
        }
        guard snapshot.online else {
            pending = nil
            return .wait
        }
        if !coreAlive || !snapshot.tunnelReady || !baseline.tunnelRoutes.isSubset(of: snapshot.tunnelRoutes) {
            return persistent(.tunnel, now: now) ? .restart : .wait
        }
        // DNS can change between generating the config and taking the first live snapshot.
        // Trust the current longest-prefix route, not what that first snapshot expected to exclude.
        if !snapshot.tunneledDNS.isEmpty {
            return persistent(.dns(snapshot.tunneledDNS), now: now) ? .restart : .wait
        }
        pending = nil
        return .healthy
    }

    private mutating func persistent(_ fault: Fault, now: TimeInterval) -> Bool {
        if pending != fault || now < firstSeen {
            pending = fault
            firstSeen = now
            samples = 1
            return false
        }
        samples += 1
        return samples >= 3 && now - firstSeen >= (fault == .unreadable ? 15 : 5)
    }
}
