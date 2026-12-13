import SwiftUI
import LaneCore

private enum Project {
    static let guide = URL(string: "https://github.com/serein431/NodeLane#readme")!
    static let feedback = URL(string: "https://github.com/serein431/NodeLane/issues/new/choose")!
    static let releases = URL(string: "https://github.com/serein431/NodeLane/releases/latest")!
    static let api = URL(string: "https://api.github.com/repos/serein431/NodeLane/releases/latest")!
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"

    static var environment: String {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "NodeLane \(version) (\(build)) · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion) · \(architecture)"
    }
}

@MainActor
final class SupportCenter: ObservableObject {
    enum Tab { case general, about }
    enum Status: Equatable {
        case idle, checking, current, available(ReleaseVersion), failed(String)
    }

    static let shared = SupportCenter()
    @Published var tab = Tab.general
    @Published private(set) var status = Status.idle

    func checkForUpdates() {
        guard status != .checking else { return }
        guard let installed = ReleaseVersion(Project.version) else {
            status = .failed("当前构建缺少正式版本号，请查看发布页。")
            return
        }
        status = .checking
        Task {
            do {
                let latest = try await latestRelease()
                status = installed < latest ? .available(latest) : .current
            } catch {
                status = .failed("暂时无法检查更新，请重试或查看发布页。")
            }
        }
    }

    private func latestRelease() async throws -> ReleaseVersion {
        struct Release: Decodable {
            let tagName: String
            let draft: Bool
            let prerelease: Bool
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: Project.api)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(Release.self, from: data)
        guard !release.draft, !release.prerelease, let version = ReleaseVersion(release.tagName) else {
            throw URLError(.cannotParseResponse)
        }
        return version
    }
}

struct SupportCommands: Commands {
    @Environment(\.openSettings) private var openSettings
    @ObservedObject private var support = SupportCenter.shared

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于 NodeLane") { showAbout() }
            Button("检查更新…") {
                showAbout()
                support.checkForUpdates()
            }.disabled(support.status == .checking)
        }
        CommandGroup(replacing: .help) {
            Button("NodeLane 使用指南") { NSWorkspace.shared.open(Project.guide) }
                .keyboardShortcut("/", modifiers: [.command, .shift])
            Button("查看最新版本") { NSWorkspace.shared.open(Project.releases) }
            Button("反馈问题…") { NSWorkspace.shared.open(Project.feedback) }
        }
    }

    private func showAbout() {
        support.tab = .about
        openSettings()
    }
}

struct AboutView: View {
    @ObservedObject var support: SupportCenter
    @State private var copyResult: String?

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 76, height: 76).accessibilityHidden(true)
            Text("NodeLane").font(.system(size: 22, weight: .semibold, design: .rounded))
            Text("版本 \(Project.version) (\(Project.build))").foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Button("检查更新", action: support.checkForUpdates).disabled(support.status == .checking)
                Link("发布页", destination: Project.releases)
            }
            updateStatus.font(.callout).frame(minHeight: 20)
            Divider()
            Text(Project.environment).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            HStack(spacing: 18) {
                Button(copyResult ?? "复制环境摘要") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    copyResult = pasteboard.setString(Project.environment, forType: .string) ? "已复制" : "复制失败"
                }
                .frame(width: 106)
                .task(id: copyResult) {
                    guard copyResult != nil else { return }
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { copyResult = nil }
                }
                Link("使用指南", destination: Project.guide)
                Link("反馈问题", destination: Project.feedback)
            }
        }.padding(.horizontal, 30)
    }

    @ViewBuilder private var updateStatus: some View {
        switch support.status {
        case .idle: Text("手动从 GitHub 检查正式版").foregroundStyle(.secondary)
        case .checking: ProgressView("正在检查更新…").controlSize(.small)
        case .current: Label("已是最新版本", systemImage: "checkmark.circle").foregroundStyle(.secondary)
        case .available(let latest): Link("查看新版本 \(latest.description)", destination: Project.releases)
        case .failed(let reason): Text(reason).foregroundStyle(.orange)
        }
    }
}
