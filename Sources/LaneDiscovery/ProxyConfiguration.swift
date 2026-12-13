import Foundation
import LaneCore
import Yams

struct ProxyEntry {
    let host: String
    let port: Int
    var kinds: [ProxyKind]
    var label: String?
    var binding: String?
    var restriction: String?

    var key: String { "\(host):\(port)" }

    init?(host: String, port: Int?, kinds: [ProxyKind], label: String? = nil,
          binding: String? = nil, restriction: String? = nil) {
        guard let port, (1...65535).contains(port), !kinds.isEmpty else { return nil }
        let address = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        switch address {
        case "", "*", "0.0.0.0", "localhost": self.host = "127.0.0.1"
        case "::": self.host = "::1"
        default: self.host = address
        }
        self.port = port
        self.kinds = kinds
        self.label = label
        self.binding = binding
        self.restriction = restriction
        let node = LaneNode(name: "Proxy", host: self.host, port: port, kind: kinds[0])
        guard (try? node.check()) != nil else { return nil }
    }
}

struct ProxyConfiguration {
    var entries: [ProxyEntry] = []
    var lines: [String] = []
    var definitions: [String: [LineDefinition]] = [:]
    var groups: [String: [String]] = [:]

    mutating func add(_ entry: ProxyEntry?) {
        guard let entry else { return }
        guard let i = entries.firstIndex(where: { $0.key == entry.key }) else {
            entries.append(entry)
            return
        }
        for kind in entry.kinds where !entries[i].kinds.contains(kind) { entries[i].kinds.append(kind) }
        if entries[i].binding != entry.binding {
            entries[i].binding = nil
            entries[i].restriction = "端口绑定冲突"
        } else if let restriction = entry.restriction {
            entries[i].restriction = restriction
        }
    }

    // Only retain display names from remote lines. Only inbound listeners supply addresses.
    static func parse(_ text: String) -> ProxyConfiguration? {
        guard let parsed = try? Yams.compose(yaml: text), parsed.mapping != nil else { return nil }
        let xray = ["inbounds", "outbounds"].contains { key in
            parsed[key]?.sequence?.contains { $0["protocol"] != nil } == true
        }
        guard let root = xray ? XrayConfiguration.normalize(parsed) : parsed else { return nil }
        var result = ProxyConfiguration()
        let requiresAuth = root.hasUsers("authentication")
        let host = root["allow-lan"]?.bool == false ? "127.0.0.1" : root["bind-address"]?.string ?? "127.0.0.1"
        let fields: [(String, [ProxyKind])] = [("mixed-port", [.socks5, .http]), ("socks-port", [.socks5]), ("port", [.http])]
        for (field, kinds) in fields {
            result.add(ProxyEntry(host: host, port: root[field]?.int, kinds: kinds,
                                  restriction: requiresAuth ? "需要认证" : nil))
        }
        for key in ["listeners", "inbounds"] {
            guard let listeners = root[key]?.sequence else { continue }
            for item in listeners {
                let kinds: [ProxyKind]
                switch item["type"]?.string?.lowercased() {
                case "mixed": kinds = [.socks5, .http]
                case "socks", "socks5": kinds = [.socks5]
                case "http": kinds = [.http]
                default: continue
                }
                let auth = item.hasUsers("users") || (key == "listeners" && item["users"] == nil && requiresAuth)
                let tls = item["tls"]?["enabled"]?.bool == true || item["certificate"] != nil
                let binding = displayName(item["proxy"]?.string)
                let label = displayName(item["name"]?.string ?? item["tag"]?.string)
                let port = item[key == "inbounds" ? "listen_port" : "port"]?.int
                result.add(ProxyEntry(host: item["listen"]?.string ?? "127.0.0.1", port: port, kinds: kinds,
                                      label: label, binding: binding,
                                      restriction: tls ? "需要 TLS" : (auth ? "需要认证" : nil)))
            }
        }
        for (key, field) in [("proxies", "name"), ("outbounds", "tag")] {
            guard let nodes = root[key]?.sequence else { continue }
            for node in nodes {
                if key == "outbounds", ["direct", "block", "dns", "selector", "urltest"].contains(node["type"]?.string ?? "") { continue }
                guard let name = displayName(node[field]?.string), let kind = node["type"]?.string,
                      !kind.isEmpty, name == node[field]?.string else { continue }
                result.lines.append(name)
                result.definitions[name, default: []].append(LineDefinition(node: node, kind: kind, native: key == "outbounds"))
            }
        }
        if let groups = root["proxy-groups"]?.sequence {
            for group in groups {
                guard let name = group["name"]?.string, let members = group["proxies"]?.sequence else { continue }
                result.groups[name] = members.compactMap(\.string)
            }
        }
        if let outbounds = root["outbounds"]?.sequence {
            for group in outbounds where group["type"]?.string == "selector" {
                guard let tag = group["tag"]?.string, let members = group["outbounds"]?.sequence else { continue }
                result.groups[tag] = members.compactMap(\.string)
            }
        }
        return result
    }
}

struct LineDefinition {
    let node: Node
    let kind: String
    let native: Bool
}

private extension Node {
    func hasUsers(_ field: String) -> Bool {
        guard let users = self[field] else { return false }
        if let list = users.sequence { return !list.isEmpty }
        return !["", "null", "~"].contains(users.string ?? "unknown")
    }
}

func displayName(_ value: String?) -> String? {
    guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
          !text.isEmpty, !text.contains("://"), !text.contains("@"),
          text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
    return String(text.prefix(120))
}
