import Foundation
import Darwin

public enum ProxyKind: String, Codable, CaseIterable, Sendable {
    case http, socks5

    public var title: String { rawValue.uppercased() }
}

public struct LaneNode: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var host: String
    public var port: Int
    public var kind: ProxyKind

    public init(id: UUID = UUID(), name: String, host: String, port: Int, kind: ProxyKind) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.kind = kind
    }

    public var endpoint: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }

    public func hasSameEndpoint(as other: LaneNode) -> Bool {
        kind == other.kind && port == other.port && host.caseInsensitiveCompare(other.host) == .orderedSame
    }

    public func check() throws {
        guard (1...65535).contains(port) else { throw PlanError("端口应在 1 到 65535 之间。") }
        guard name.isValidLaneLabel else { throw PlanError("请填写 1 到 60 个字符的节点名称。") }
        var bytes = in6_addr()
        if !host.utf8.contains(0), inet_pton(AF_INET6, host, &bytes) == 1 { return }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard host.utf8.count <= 253, !host.isEmpty, labels.allSatisfy({ label in
            (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }) else { throw PlanError("请填写有效的主机名、IPv4 或 IPv6 地址。") }
        if labels.count == 4, labels.allSatisfy({ $0.allSatisfy(\.isNumber) }),
           !labels.allSatisfy({ UInt8($0) != nil }) { throw PlanError("IPv4 地址超出范围。") }
    }

    public static func parse(_ input: String, defaultKind: ProxyKind, name: String = "", id: UUID = UUID()) throws -> Self {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = value.contains("://") ? value : "\(defaultKind.rawValue)://\(value)"
        guard value.utf8.count <= 1024, !value.contains(where: \.isWhitespace),
              let parts = URLComponents(string: link), let scheme = parts.scheme?.lowercased(),
              let kind = ProxyKind(rawValue: scheme), let host = parts.host, let port = parts.port,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/" else {
            throw PlanError("请输入主机和端口，或无需认证的 HTTP、SOCKS5 地址。")
        }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var node = LaneNode(id: id, name: label, host: host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")), port: port, kind: kind)
        if label.isEmpty { node.name = "\(kind.title) · \(node.endpoint)" }
        try node.check()
        return node
    }
}

public struct LaneRule: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var path: String
    public var nodeID: UUID?

    public init(id: UUID = UUID(), name: String, path: String, nodeID: UUID? = nil) {
        self.id = id
        self.name = name
        self.path = path
        self.nodeID = nodeID
    }
}

public struct LanePlan: Codable, Equatable, Sendable {
    public var rules: [LaneRule]
    public var nodes: [LaneNode]

    public init(rules: [LaneRule] = [], nodes: [LaneNode] = []) {
        self.rules = rules
        self.nodes = nodes
    }

    public var activeRules: [LaneRule] { rules.filter { $0.nodeID != nil } }

    public func check() throws {
        let ids = Set(nodes.map(\.id))
        guard nodes.count <= 128, rules.count <= 256, ids.count == nodes.count,
              Set(rules.map(\.id)).count == rules.count else { throw PlanError("配置数量或标识无效。") }
        for node in nodes { try node.check() }
        var paths = Set<String>()
        for rule in rules {
            guard rule.name.isValidLaneLabel, rule.path.hasPrefix("/"), rule.path.utf8.count < 4096,
                  rule.path != "/", !rule.path.contains("/../"), !rule.path.contains("/./"),
                  rule.path.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw PlanError("应用路径无效，请重新选择。")
            }
            guard paths.insert(rule.path).inserted else { throw PlanError("这个应用已经在列表中。") }
            if let id = rule.nodeID, !ids.contains(id) { throw PlanError("请为\(rule.name)重新选择节点。") }
        }
    }
}

private extension String {
    var isValidLaneLabel: Bool {
        !trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && count <= 60
            && rangeOfCharacter(from: .controlCharacters) == nil
    }
}

public struct PlanError: LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
