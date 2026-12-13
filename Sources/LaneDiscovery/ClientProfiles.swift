import Foundation
import SQLite3
import Yams

enum ProxyClient: String {
    case flClash = "FlClash", verge = "Clash Verge Rev", clashMac = "ClashMac"
    case mihomo = "Mihomo", clash = "Clash", singBox = "sing-box", system = "macOS"

    func owns(_ process: String) -> Bool {
        switch self {
        case .flClash: return process == "flclashcore"
        case .verge: return process.hasPrefix("verge-mihomo") || process == "clash-verge"
        case .clashMac: return process.hasPrefix("clashmac")
        case .mihomo: return process == "mihomo"
        case .clash: return ["clash", "clashx", "clash-meta"].contains(process)
        case .singBox: return process == "sing-box"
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
}

struct ClientProfiles {
    let home: URL
    private var support: URL { home.appendingPathComponent("Library/Application Support") }

    func read() -> [ClientProfile] {
        var result: [ClientProfile] = []
        let fl = support.appendingPathComponent("com.follow.clash")
        if exists(fl) { result += flClash(at: fl) }
        let verge = support.appendingPathComponent("io.github.clash-verge-rev.clash-verge-rev")
        if exists(verge) { result += clashVerge(at: verge) }
        let mac = support.appendingPathComponent("ClashMac")
        if exists(mac) { result += clashMac(at: mac) }
        let paths: [(ProxyClient, String)] = [(.clash, ".config/clash/config.yaml"), (.mihomo, ".config/mihomo/config.yaml"),
                                              (.singBox, ".config/sing-box/config.json"), (.singBox, "Library/Application Support/sing-box/config.json")]
        for (client, path) in paths {
            guard let config = readConfig(home.appendingPathComponent(path)) else { continue }
            result.append(ClientProfile(client: client, key: path, title: "默认配置", runtime: true, config: config))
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
        let profiles = flClashNames(database)?.map { id, name in
            ProfileFile(file: "\(id).yaml", title: displayName(name), selected: id == selected)
        }
        return collect(.flClash, root: root, runtimeFile: "config.yaml", files: profiles)
    }

    private func flClashSelection(_ url: URL) -> String? {
        guard let data = data(at: url),
              let prefs = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let raw = prefs["flutter.config"] as? String,
              let settings = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { return nil }
        return (settings["currentProfileId"] as? NSNumber)?.stringValue ?? settings["currentProfileId"] as? String
    }

    private func flClashNames(_ url: URL) -> [(String, String)]? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK else { return nil }
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        let sql = "SELECT id, label FROM profiles ORDER BY \"order\", id"
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return nil }
        var rows: [(String, String)] = []
        while sqlite3_step(query) == SQLITE_ROW {
            if let label = sqlite3_column_text(query, 1) {
                rows.append((String(sqlite3_column_int64(query, 0)), String(cString: label)))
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
        var title: String?
        let liveNames = Set(live?.lines ?? [])
        for (offset, item) in index.enumerated() {
            guard !item.file.contains("/"), !item.file.contains("\0"), seen.insert(item.file).inserted else { continue }
            let url = dir.appendingPathComponent(item.file)
            guard ["yaml", "yml", "json"].contains(url.pathExtension.lowercased()), let config = readConfig(url) else { continue }
            let name = item.title ?? "配置 \(offset + 1)"
            // The generated file includes script-added listeners. During a profile change its
            // contents may still describe the previous selection, so keep it separate on mismatch.
            if item.selected, live != nil, Set(config.lines) == liveNames, !liveNames.isEmpty {
                title = name
            } else {
                saved.append(ClientProfile(client: client, key: item.file, title: name, runtime: false, config: config))
            }
        }
        if let live {
            saved.insert(ClientProfile(client: client, key: "runtime", title: title ?? "客户端配置", runtime: true, config: live), at: 0)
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

    private func readConfig(_ url: URL) -> ProxyConfiguration? {
        guard let raw = text(url), let config = ProxyConfiguration.parse(raw),
              !config.entries.isEmpty || !config.lines.isEmpty else { return nil }
        return config
    }
}
