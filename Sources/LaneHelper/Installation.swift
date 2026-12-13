import CryptoKit
import Darwin
import Foundation
import LaneCore
import Security

struct Installation {
    let app: URL
    let clientRequirement: String
    let owner: uid_t

    init() throws {
        let binary = try Self.executable(getpid())
        let root = binary.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let expected = root.appendingPathComponent("Contents/MacOS/LaneHelper")
        guard geteuid() == 0, root.pathExtension == "app", binary.path == expected.path,
              root.path.hasPrefix("/Applications/"), root.resolvingSymlinksInPath().path == root.path,
              let uid = (try FileManager.default.attributesOfItem(atPath: root.path)[.ownerAccountID] as? NSNumber)?.uint32Value else {
            throw PlanError("请将 NodeLane 安装到“应用程序”后再使用后台助手。")
        }
        let ownRequirement = try LaneIdentity.requirement(at: expected, identifier: LaneService.label)
        var requirement: SecRequirement?
        var current: SecCode?
        guard SecRequirementCreateWithString(ownRequirement as CFString, [], &requirement) == errSecSuccess,
              SecCodeCopySelf([], &current) == errSecSuccess, let current, let requirement,
              SecCodeCheckValidity(current, [], requirement) == errSecSuccess else {
            throw PlanError("后台助手已更新，请重新启动 NodeLane。")
        }
        app = root
        owner = uid
        clientRequirement = try LaneIdentity.requirement(at: root, identifier: LaneIdentity.appID)
    }

    func accepts(_ connection: NSXPCConnection) -> Bool {
        let uid = connection.effectiveUserIdentifier
        guard uid >= 501, uid == owner || owner == 0,
              let client = try? Self.executable(connection.processIdentifier),
              client.path == app.appendingPathComponent("Contents/MacOS/NodeLane").path else { return false }
        var console = stat()
        return stat("/dev/console", &console) == 0 && console.st_uid == uid
    }

    private static func executable(_ pid: pid_t) throws -> URL {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let size = UInt32(buffer.count)
        guard proc_pidpath(pid, &buffer, size) > 0 else { throw PlanError("无法确认 NodeLane 安装路径。") }
        return URL(fileURLWithPath: String(cString: buffer))
    }

    // A user-owned .app may move while starting. Only execute the checked,
    // root-private snapshot, never a second lookup in the original bundle.
    func stageCore() throws -> URL {
        let source = app.appendingPathComponent("Contents/Resources/sing-box")
        guard source.resolvingSymlinksInPath().path == source.path else { throw PlanError("内核路径无效。") }
        let file = open(source.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw PlanError("未找到 NodeLane 分流内核。") }
        defer { close(file) }
        var meta = stat()
        guard fstat(file, &meta) == 0, meta.st_mode & S_IFMT == S_IFREG, meta.st_size > 0,
              meta.st_size < 128 * 1024 * 1024 else { throw PlanError("分流内核文件无效。") }
        let bytes = try FileHandle(fileDescriptor: file, closeOnDealloc: false).read(upToCount: Int(meta.st_size))
        guard let bytes, bytes.count == meta.st_size else { throw PlanError("无法完整读取分流内核。") }
        let directory = URL(fileURLWithPath: "/private/var/run", isDirectory: true)
            .appendingPathComponent("nodelane-\(UUID().uuidString)", isDirectory: true)
        guard mkdir(directory.path, 0o700) == 0 else { throw PlanError("无法建立分流临时目录。") }
        let executable = directory.appendingPathComponent("sing-box")
        do {
            try bytes.write(to: executable, options: .withoutOverwriting)
            guard chmod(executable.path, 0o500) == 0 else { throw PlanError("无法保护分流内核。") }
            _ = try LaneIdentity.requirement(at: executable, identifier: "com.serein431.nodelane.core")
            try verifyCore(bytes, file: executable)
            return executable
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private func verifyCore(_ bytes: Data, file: URL) throws {
        // The arm64 local build uses the pinned 1.14.4 release with an ad-hoc
        // com.serein431.nodelane.core signature. A signing identifier alone is forgeable.
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        if digest == "e29854c83b5540e9c77c48507fe7d4a0ab1457edbd69208de392df5ab4fe2631" { return }
        func team(_ url: URL) -> String? {
            var code: SecStaticCode?
            var info: CFDictionary?
            var anchor: SecRequirement?
            guard SecRequirementCreateWithString("anchor apple generic" as CFString, [], &anchor) == errSecSuccess, let anchor,
                  SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
                  SecStaticCodeCheckValidity(code, [], anchor) == errSecSuccess,
                  SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
                  let dictionary = info as? [String: Any] else { return nil }
            return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
        }
        guard let appTeam = team(app), team(file) == appTeam,
              team(app.appendingPathComponent("Contents/MacOS/LaneHelper")) == appTeam else {
            throw PlanError("分流内核与此版本不匹配，请重新安装 NodeLane。")
        }
    }
}
