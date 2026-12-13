import Foundation
import CryptoKit
import SQLite3
import Yams

enum ProxyClient: String {
    case flClash = "FlClash", verge = "Clash Verge Rev", clashMac = "ClashMac"
    case mihomo = "Mihomo", clash = "Clash", singBox = "sing-box", system = "macOS"
    case v2ray = "V2Ray", xray = "Xray", custom = "本地配置"

    func owns(_ process: String) -> Bool {
        switch self {
        case .flClash: return process == "flclashcore"
        case .verge: return process.hasPrefix("verge-mihomo") || process == "clash-verge"
        case .clashMac: return process.hasPrefix("clashmac")
        case .mihomo: return process == "mihomo"
        case .clash: return ["clash", "clashx", "clashx pro", "clash-meta"].contains(process)
        case .singBox: return process == "sing-box"
        case .v2ray, .xray: return ["v2ray", "v2rayu", "v2rayn", "xray", "xray-core"].contains(process)
        case .custom: return [ProxyClient.clash, .mihomo, .singBox, .v2ray, .flClash, .verge, .clashMac].contains { $0.owns(process) }
        case .system: return true
        }
    }
}

struct ClientProfile {
    let client: ProxyClient
    let key: String
    let title: String
    let runtime: Bool
    let config: ProxyConfiguration
    var profileKey: String {
        // A generated profile without a registered source must not follow a client-wide switch.
        let source = key == "runtime" ? key + "\n" + config.lines.sorted().joined(separator: "\n") : key
        return SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    var selections: [String: String] = [:]
}

struct ClientProfiles {
    let home: URL
    private var support: URL { home.appendingPathComponent("Library/Application Support") }

    func read(custom: [URL] = CustomSources.files) -> [ClientProfile] {
        var result: [ClientProfile] = []
        let fl = support.appendingPathComponent("com.follow.clash")
        if exists(fl) { result += flClash(at: fl) }
        let verge = support.appendingPathComponent("io.github.clash-verge-rev.clash-verge-rev")
        if exists(verge) { result += clashVerge(at: verge) }
        let mac = support.appendingPathComponent("ClashMac")
        if exists(mac) { result += clashMac(at: mac) }
        let roots: [(ProxyClient, String)] = [
            (.clash, ".config/clash"), (.clash, ".config/clash.meta"), (.mihomo, ".config/mihomo"),
            (.singBox, ".config/sing-box"), (.singBox, "Library/Application Support/sing-box"),
            (.xray, ".config/xray"), (.v2ray, ".config/v2ray"), (.v2ray, ".V2rayU"),
            (.v2ray, "Library/Application Support/net.yanue.V2rayU"), (.v2ray, "Library/Application Support/v2rayN/binConfigs")
        ]
        var seen = Set<String>()
        for (client, directory) in roots {
            let folder = home.appendingPathComponent(directory)
            guard let filenames = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            for file in filenames.sorted() where !file.hasPrefix(".") {
                let url = folder.appendingPathComponent(file)
                guard ["yaml", "yml", "json"].contains(url.pathExtension.lowercased()),
                      seen.insert(url.standardizedFileURL.path).inserted, let config = readConfig(url) else { continue }
                let title = displayName(url.deletingPathExtension().lastPathComponent) ?? "本地配置"
                let runtime = ["config", "gui-config", "v2ray", "xray"].contains(title.lowercased())
                result.append(ClientProfile(client: client, key: directory + "/" + file, title: title, runtime: runtime, config: config))
            }
        }
        for file in custom where seen.insert(file.standardizedFileURL.path).inserted {
            guard let config = readConfig(file) else { continue }
            let title = displayName(file.deletingPathExtension().lastPathComponent) ?? "本地配置"
            result.append(ClientProfile(client: .custom, key: file.standardizedFileURL.path, title: title, runtime: true, config: config))
        }
        return result
    }

    private struct ProfileFile {
        let file: String
        let title: String?
        let selected: Bool
    }

    private func flClash(at root: URL) -> [ClientProfile] {
        let prefs = home.appendingPathComponent("Library/Preferences/com.follow.clash.plist")
        let selected = flClashSelection(prefs)
        let database = root.appendingPathComponent("database.sqlite")
        let records = flClashRecords(database)
        let profiles = records?.map { record in
            ProfileFile(file: "\(record.id).yaml", title: displayName(record.name), selected: record.id == selected)
        }
        var result = collect(.flClash, root: root, runtimeFile: "config.yaml", files: profiles)
        let choices = Dictionary((records ?? []).map { ("\($0.id).yaml", $0.selections) }, uniquingKeysWith: { first, _ in first })
        for i in result.indices { result[i].selections = choices[result[i].key] ?? [:] }
        return result
    }

    private func flClashSelection(_ url: URL) -> String? {
        guard let data = data(at: url),
              let prefs = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let raw = prefs["flutter.config"] as? String,
              let settings = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { return nil }
        return (settings["currentProfileId"] as? NSNumber)?.stringValue ?? settings["currentProfileId"] as? String
    }

    private typealias FlRecord = (id: String, name: String, selections: [String: String])

    private func flClashRecords(_ url: URL) -> [FlRecord]? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else { return nil }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        let sql = "SELECT id, label, selected_map FROM profiles ORDER BY \"order\", id"
        if sqlite3_prepare_v2(db, sql, -1, &query, nil) != SQLITE_OK {
            guard sqlite3_prepare_v2(db, "SELECT id, label, NULL FROM profiles ORDER BY id", -1, &query, nil) == SQLITE_OK else { return nil }
        }
        var rows: [FlRecord] = []
        while sqlite3_step(query) == SQLITE_ROW {
            if let label = sqlite3_column_text(query, 1) {
                var choices: [String: String] = [:]
                if let raw = sqlite3_column_text(query, 2) {
                    let data = Data(bytes: raw, count: Int(sqlite3_column_bytes(query, 2)))
                    choices = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
                }
                rows.append((String(sqlite3_column_int64(query, 0)), String(cString: label), choices))
            }
        }
        return rows
    }

    private func clashVerge(at root: URL) -> [ClientProfile] {
        var files: [ProfileFile]?
        if let raw = text(root.appendingPathComponent("profiles.yaml")), let index = try? Yams.compose(yaml: raw),
           let items = index["items"]?.sequence {
            let selected = index["current"]?.string
            files = items.compactMap { item in
                guard ["remote", "local"].contains(item["type"]?.string ?? ""), let file = item["file"]?.string else { return nil }
                return ProfileFile(file: file, title: displayName(item["name"]?.string),
                                   selected: selected != nil && item["uid"]?.string == selected)
            }
        }
        let runtime = exists(root.appendingPathComponent("clash-verge.yaml")) ? "clash-verge.yaml" : "config.yaml"
        return collect(.verge, root: root, runtimeFile: runtime, files: files)
    }

    private func clashMac(at root: URL) -> [ClientProfile] {
        struct Record: Decodable { let fileName: String; let name: String? }
        var files: [ProfileFile]?
        if let raw = data(at: root.appendingPathComponent("profiles/manifest.json")),
           let records = try? JSONDecoder().decode([Record].self, from: raw) {
            files = records.map { ProfileFile(file: $0.fileName, title: displayName($0.name), selected: false) }
        }
        return collect(.clashMac, root: root, runtimeFile: "work/config.json", files: files)
    }

    private func collect(_ client: ProxyClient, root: URL, runtimeFile: String, files: [ProfileFile]?) -> [ClientProfile] {
        let dir = root.appendingPathComponent("profiles")
        let index = files ?? ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted().map {
            ProfileFile(file: $0, title: nil, selected: false)
        }
        var seen = Set<String>()
        var saved: [ClientProfile] = []
        let live = readConfig(root.appendingPathComponent(runtimeFile))
        var current: ClientProfile?
        let liveNames = Set(live?.lines ?? [])
        for (offset, item) in index.enumerated() {
            guard !item.file.contains("/"), !item.file.contains("\0"), seen.insert(item.file).inserted else { continue }
            let url = dir.appendingPathComponent(item.file)
            guard ["yaml", "yml", "json"].contains(url.pathExtension.lowercased()), let config = readConfig(url) else { continue }
            let name = item.title ?? "配置 \(offset + 1)"
            // A client can still be serving the previous profile when two profiles share line names.
            // Only the listeners belong to the running client. Pinned lines use the saved profile.
            let selected = item.selected || (client == .clashMac && index.count == 1)
            if selected, let live, Set(config.lines) == liveNames, !liveNames.isEmpty {
                var combined = config
                combined.entries = live.entries
                current = ClientProfile(client: client, key: item.file, title: name, runtime: true, config: combined)
            } else {
                saved.append(ClientProfile(client: client, key: item.file, title: name, runtime: false, config: config))
            }
        }
        if let current {
            saved.insert(current, at: 0)
        } else if let live {
            saved.insert(ClientProfile(client: client, key: "runtime", title: "客户端配置", runtime: true, config: live), at: 0)
        }
        return saved
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func data(at url: URL) -> Data? {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size <= 16 * 1024 * 1024 else { return nil }
        return try? Data(contentsOf: url)
    }

    private func text(_ url: URL) -> String? {
        data(at: url).flatMap { String(data: $0, encoding: .utf8) }
    }

    func readConfig(_ url: URL) -> ProxyConfiguration? {
        guard let raw = text(url), let config = ProxyConfiguration.parse(raw),
              !config.entries.isEmpty || !config.lines.isEmpty else { return nil }
        return config
    }
}
