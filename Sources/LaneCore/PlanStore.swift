import Darwin
import Foundation

public struct PlanStore: Sendable {
    private let directory: URL
    private let legacyFile: URL
    private let applications: URL

    public init() {
        self.init(support: URL.applicationSupportDirectory, applications: URL(filePath: "/Applications"))
    }

    init(support: URL, applications: URL) {
        directory = support.appendingPathComponent("com.serein431.nodelane", isDirectory: true)
        legacyFile = support.appendingPathComponent("com.nodecloak/application-proxy.json")
        self.applications = applications
    }

    public func load() throws -> LanePlan {
        try loadLibrary().plan
    }

    public func loadLibrary() throws -> LaneLibrary {
        let folder = try openDirectory()
        defer { close(folder) }
        if let saved = try readPlan(in: folder) { return saved }

        let plan: LanePlan
        if let data = try readFile(legacyFile.path, in: AT_FDCWD) {
            let legacy = try JSONDecoder().decode(LegacyPlan.self, from: data)
            plan = try legacy.convert(applications: applications)
        } else {
            plan = LanePlan()
        }
        // Another window may have saved its own plan while migration was in progress.
        let library = LaneLibrary(plan: plan)
        if try write(library, in: folder, replace: false) { return library }
        guard let saved = try readPlan(in: folder) else { throw PlanError("配置已变化，请重新载入。") }
        return saved
    }

    public func save(_ plan: LanePlan) throws {
        var library = try loadLibrary()
        try library.replaceCurrent(with: plan)
        try save(library)
    }

    public func save(_ library: LaneLibrary) throws {
        let folder = try openDirectory()
        defer { close(folder) }
        _ = try write(library, in: folder, replace: true)
    }

    private func openDirectory() throws -> Int32 {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let folder = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard folder >= 0 else { throw PlanError("无法打开本机配置目录。") }
        var info = stat()
        guard fstat(folder, &info) == 0, info.st_uid == geteuid(), fchmod(folder, 0o700) == 0 else {
            close(folder)
            throw PlanError("无法设置本机配置目录权限。")
        }
        return folder
    }

    private func readPlan(in folder: Int32) throws -> LaneLibrary? {
        guard let data = try readFile("plan.json", in: folder) else { return nil }
        let decoder = JSONDecoder()
        let library: LaneLibrary
        if let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], object["profiles"] != nil {
            library = try decoder.decode(LaneLibrary.self, from: data)
        } else {
            library = LaneLibrary(plan: try decoder.decode(LanePlan.self, from: data))
        }
        try library.check()
        return library
    }

    private func readFile(_ path: String, in folder: Int32) throws -> Data? {
        let descriptor = openat(folder, path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw PlanError("无法读取本机配置，请检查文件权限。")
        }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_size <= 4 * 1024 * 1024 else {
            throw PlanError("本机配置文件无效。")
        }
        return try file.readToEnd() ?? Data()
    }

    private func write(_ library: LaneLibrary, in folder: Int32, replace: Bool) throws -> Bool {
        try library.check()
        let data = try JSONEncoder().encode(library)
        guard data.count <= 4 * 1024 * 1024 else { throw PlanError("本机配置过大，请精简方案。") }
        let temporary = ".\(UUID().uuidString).tmp"
        let fd = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw PlanError("无法创建本机配置文件。") }
        defer { unlinkat(folder, temporary, 0) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fchmod(fd, 0o600) == 0 else { throw PlanError("无法设置本机配置文件权限。") }
        try file.write(contentsOf: data)
        try file.synchronize()
        try file.close()
        let flags = replace ? UInt32(0) : UInt32(RENAME_EXCL)
        if renameatx_np(folder, temporary, folder, "plan.json", flags) == 0 { return true }
        if !replace && errno == EEXIST { return false }
        throw PlanError("无法保存本机配置。")
    }
}

private struct LegacyPlan: Decodable {
    let version: Int
    let proxies: [Destination]
    let rules: [Rule]

    // Only the presence of these fields matters. Their values never enter the new plan.
    struct Present: Decodable {
        init(from decoder: Decoder) throws {}
    }

    struct Destination: Decodable {
        let id: String
        let name: String
        let proxy: Endpoint
        let hasPassword: Bool
        let preProxyEnabled: Bool?
        let password: Present?

        var node: LaneNode? {
            guard !id.isEmpty, !hasPassword, password == nil, preProxyEnabled != true,
                  proxy.preProxy == nil, proxy.credentialRef == nil, proxy.password == nil,
                  proxy.username?.isEmpty != false, let kind = ProxyKind(rawValue: proxy.mode),
                  let host = proxy.host, let port = proxy.port else { return nil }
            let node = LaneNode(name: name, host: host, port: port, kind: kind)
            guard (try? node.check()) != nil else { return nil }
            return node
        }
    }

    struct Endpoint: Decodable {
        let mode: String
        let host: String?
        let port: Int?
        let username: String?
        let credentialRef: Present?
        let preProxy: Present?
        let password: Present?
    }

    struct Rule: Decodable {
        let app: String
        let executable: String
        let proxyId: String?
        let enabled: Bool

        func path(in applications: URL) -> String? {
            if !executable.isEmpty { return executable.hasPrefix("/") ? executable : nil }
            guard !enabled else { return nil }
            let bundle: String
            switch app {
            case "codex": bundle = "Codex.app"
            case "chatgpt": bundle = "ChatGPT.app"
            case "claude": bundle = "Claude.app"
            default: return nil
            }
            let path = applications.appendingPathComponent(bundle).path
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { return nil }
            return path
        }
    }

    func convert(applications: URL) throws -> LanePlan {
        guard version == 1 else { throw PlanError("旧版配置格式不受支持。") }
        var plan = LanePlan()
        var ids: [String: UUID] = [:]
        let groups = Dictionary(grouping: proxies, by: \.id)
        for destination in proxies {
            guard groups[destination.id]?.count == 1, let node = destination.node else { continue }
            ids[destination.id] = node.id
            plan.nodes.append(node)
        }
        for rule in rules {
            guard let path = rule.path(in: applications) else { continue }
            let id = rule.proxyId.flatMap { ids[$0] }
            if rule.enabled && id == nil { continue }
            let url = URL(fileURLWithPath: path)
            let name = url.pathExtension == "app" ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
            plan.rules.append(LaneRule(name: String(name.prefix(60)), path: path, nodeID: rule.enabled ? id : nil))
        }
        try plan.check()
        return plan
    }
}
