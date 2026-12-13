import Foundation
import Darwin

/// Runtime-only material. PlanStore and exports only encode the source references in LanePlan.
public struct LaunchRequest: Codable, Equatable, Sendable {
    public let plan: LanePlan
    public let routes: [UUID: [Data]]

    public init(plan: LanePlan, routes: [UUID: [Data]] = [:]) {
        self.plan = plan
        self.routes = routes
    }

    public func outbounds() throws -> [[String: Any]] {
        try plan.check()
        let assigned = Set(plan.activeRules.compactMap(\.nodeID))
        var required = Set<UUID>()
        var result = [[String: Any]]()
        for node in plan.nodes where assigned.contains(node.id) {
            let tag = node.id.uuidString
            if node.line == nil {
                var outbound: [String: Any] = ["tag": tag, "server": node.host, "server_port": node.port,
                                              "type": node.kind == .socks5 ? "socks" : "http"]
                if node.kind == .socks5 { outbound["version"] = "5" }
                result.append(outbound)
                continue
            }
            required.insert(node.id)
            guard let chain = routes[node.id], (1...8).contains(chain.count) else {
                throw PlanError("请重新选择“\(node.name)”的来源线路。")
            }
            for (index, data) in chain.enumerated() {
                var hop = try Self.checkedHop(data)
                hop["tag"] = index == 0 ? tag : "\(tag).\(index)"
                if index + 1 < chain.count { hop["detour"] = "\(tag).\(index + 1)" }
                result.append(hop)
            }
        }
        guard required == Set(routes.keys) else { throw PlanError("线路与所选应用不匹配。") }
        return result
    }

    // Recheck the app's outbound fragments at the privileged process boundary. Only the helper
    // assigns tags, chains and routing. No paths, certificates on disk or external plugins.
    private static let fields: Set<String> = [
        "type", "server", "server_port", "version", "username", "password", "uuid", "method", "security",
        "alter_id", "flow", "tls", "transport", "plugin", "plugin_opts", "network", "udp_over_tcp", "obfs",
        "server_ports", "hop_interval", "up_mbps", "down_mbps", "packet_encoding", "congestion_control",
        "udp_relay_mode", "udp_over_stream", "zero_rtt_handshake", "heartbeat", "idle_session_check_interval",
        "idle_session_timeout", "min_idle_session", "headers", "path"
    ]
    private static let children: [String: Set<String>] = [
        "tls": ["enabled", "server_name", "insecure", "disable_sni", "alpn", "utls", "reality", "certificate_public_key_sha256"],
        "utls": ["enabled", "fingerprint"], "reality": ["enabled", "public_key", "short_id"],
        "transport": ["type", "path", "host", "method", "headers", "service_name", "max_early_data", "early_data_header_name"],
        "obfs": ["type", "password"], "udp_over_tcp": ["enabled", "version"]
    ]

    private static func checkedHop(_ data: Data) throws -> [String: Any] {
        let invalid = PlanError("这条线路含有不支持的连接选项，请重新选择。")
        guard data.count <= 65_536, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = object["type"] as? String,
              ["socks", "http", "shadowsocks", "anytls", "trojan", "vless", "vmess", "tuic", "hysteria2"].contains(kind),
              let host = object["server"] as? String, !host.isEmpty,
              ((object["server_port"] as? Int).map { (1...65535).contains($0) } ?? false) ||
                (kind == "hysteria2" && (object["server_ports"] as? [String])?.isEmpty == false),
              object["plugin"] == nil || (kind == "shadowsocks" && object["plugin"] as? String == "obfs-local"),
              validFields(object, allowed: fields) else { throw invalid }
        return object
    }

    private static func validFields(_ object: [String: Any], allowed: Set<String>) -> Bool {
        for (key, value) in object {
            guard allowed.contains(key) else { return false }
            if let child = value as? [String: Any] {
                if key == "headers" {
                    guard child.keys.allSatisfy({ ["host", "user-agent"].contains($0.lowercased()) }),
                          child.values.allSatisfy({ $0 is String || $0 is [String] }) else { return false }
                } else {
                    guard let keys = children[key], validFields(child, allowed: keys) else { return false }
                }
            } else if !(value is String || value is NSNumber || value is [String]) { return false }
        }
        return true
    }
}

/// Unlink before writing so a crash never leaves a readable configuration file behind.
public func anonymousInput(_ data: Data, in directory: URL) throws -> FileHandle {
    var path = Array(directory.appendingPathComponent(".nodelane.XXXXXXXX").path.utf8CString)
    let fd = mkstemp(&path)
    guard fd >= 0 else { throw PlanError("无法创建运行时输入。") }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    guard unlink(path) == 0 else { try? handle.close(); throw PlanError("无法准备运行时输入。") }
    try handle.write(contentsOf: data)
    try handle.seek(toOffset: 0)
    return handle
}
