import Foundation
import LaneCore

public struct EndpointGroup: Identifiable, Sendable {
    public let id: String
    public let client: String
    public let profile: String
    public let endpoints: [DiscoveredEndpoint]
    public let lineReferences: [LineReference]
    public var lines: [String] { lineReferences.map(\.name) }
    public let note: String?
}

public struct DiscoveredEndpoint: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let host: String
    public let port: Int
    public let kinds: [ProxyKind]
    public let binding: String?
    public let status: String
    public let selectable: Bool

    public var address: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }

    public func matches(_ node: LaneNode) -> Bool {
        node.line == nil && kinds.contains(node.kind) && port == node.port && host.caseInsensitiveCompare(node.host) == .orderedSame
    }
}
