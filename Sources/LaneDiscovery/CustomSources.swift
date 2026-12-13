import Foundation
import LaneCore

/// A file association follows updates made by the owning client. Its contents stay in the original file.
public enum CustomSources {
    private static let key = "localConfigurationSources"
    public static var files: [URL] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).map { URL(fileURLWithPath: $0) }
    }

    @MainActor public static func add(_ urls: [URL]) async throws {
        let accepted = await Task.detached(priority: .userInitiated) {
            let reader = ClientProfiles(home: FileManager.default.homeDirectoryForCurrentUser)
            return urls.filter { url in
                url.isFileURL && ["yml", "yaml", "json"].contains(url.pathExtension.lowercased()) && reader.readConfig(url) != nil
            }
        }.value
        var paths = files.map(\.path)
        for url in accepted {
            let path = url.standardizedFileURL.path
            if !paths.contains(path) { paths.append(path) }
        }
        UserDefaults.standard.set(paths, forKey: key)
        if accepted.count < urls.count {
            throw PlanError("已读取 \(accepted.count) 个文件，另有 \(urls.count - accepted.count) 个文件无法读取或缺少可识别的线路。")
        }
    }

    @MainActor public static func remove(_ url: URL) {
        UserDefaults.standard.set(files.filter { $0 != url }.map(\.path), forKey: key)
    }
}
