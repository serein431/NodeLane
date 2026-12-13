import Foundation
import LaneCore
import SystemConfiguration

public enum EndpointDiscovery {
    public static func scan() async -> [EndpointGroup] {
        let reader = ClientProfiles(home: FileManager.default.homeDirectoryForCurrentUser)
        let profiles = reader.read()
        guard !Task.isCancelled else { return [] }
        let system = systemConfiguration(SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:])
        return groups(profiles, system: system, ports: ListeningPorts.current())
    }

    static func systemConfiguration(_ settings: [String: Any]) -> ProxyConfiguration {
        var config = ProxyConfiguration()
        // HTTPS in System Settings means an HTTP CONNECT proxy.
        let fields: [(String, ProxyKind)] = [("SOCKS", .socks5), ("HTTP", .http), ("HTTPS", .http)]
        for (field, kind) in fields {
            guard (settings[field + "Enable"] as? NSNumber)?.boolValue == true,
                  let host = settings[field + "Proxy"] as? String, !host.isEmpty else { continue }
            config.add(ProxyEntry(host: host, port: settings[field + "Port"] as? Int, kinds: [kind]))
        }
        return config
    }

    static func groups(_ profiles: [ClientProfile], system: ProxyConfiguration, ports: ListeningPorts?) -> [EndpointGroup] {
        var result: [EndpointGroup] = []
        let macOS = ClientProfile(client: .system, key: "system", title: "系统代理", runtime: true, config: system)
        var matchedListeners = Set<String>()
        for profile in profiles + [macOS] {
            let groupID = "\(profile.client.rawValue)/\(profile.key)"
            var rows: [DiscoveredEndpoint] = []
            var bound = Set<String>()
            for entry in profile.config.entries {
                let isSystem = profile.client == .system
                if isSystem && matchedListeners.contains(entry.key) { continue }
                let owners = ports?.owners(of: entry) ?? []
                let owned = !owners.isEmpty && owners.allSatisfy(profile.client.owns)
                // A system alias must also inherit any authentication or TLS requirement.
                if !isSystem && profile.runtime && owned { matchedListeners.insert(entry.key) }
                let status: String
                var selectable = false
                if let reason = entry.restriction { status = reason }
                else if !profile.runtime { status = "未启用" }
                else if isSystem && !entry.host.hasPrefix("127.") && entry.host != "::1" {
                    status = "系统已配置"
                    selectable = true
                } else if ports == nil { status = "状态未知" }
                else if owners.isEmpty { status = "未监听" }
                else if !owned { status = owners.contains("") ? "归属未知" : "其他进程占用" }
                else {
                    status = "监听中"
                    selectable = true
                }
                if let binding = entry.binding { bound.insert(binding) }
                let label = entry.binding ?? entry.label ?? "共享入口"
                let name = isSystem ? "系统代理 · \(entry.port)" : String("\(profile.client.rawValue) · \(label)".prefix(60))
                rows.append(DiscoveredEndpoint(id: "\(groupID)/\(entry.key)", name: name, host: entry.host, port: entry.port,
                                               kinds: entry.kinds, binding: entry.binding, status: status, selectable: selectable))
            }
            let lines = profile.config.lines.filter { bound.insert($0).inserted }
            guard !rows.isEmpty || !lines.isEmpty else { continue }
            let note = rows.isEmpty ? "此配置没有独立监听入口" : nil
            result.append(EndpointGroup(id: groupID, client: profile.client.rawValue, profile: profile.title,
                                        endpoints: rows, lines: lines, note: note))
        }
        return result.sorted { lhs, rhs in
            lhs.endpoints.contains(where: \.selectable) && !rhs.endpoints.contains(where: \.selectable)
        }
    }
}
