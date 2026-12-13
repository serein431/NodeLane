import AppKit
import LaneDiscovery
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ConfigurationSources: View {
    @Binding var adding: Bool
    @Binding var refreshID: Int
    @State private var unavailable: Set<URL> = []
    @State private var issue = ""
    @State private var showingIssue = false

    var body: some View {
        let files = CustomSources.files
        Menu {
            Button("添加本地配置…", systemImage: "doc.badge.plus", action: chooseFiles)
            if !files.isEmpty {
                Section("取消关联（保留原文件）") {
                    ForEach(files, id: \.self) { url in
                        let missing = unavailable.contains(url)
                        let path = (url.path as NSString).abbreviatingWithTildeInPath
                        Button {
                            CustomSources.remove(url)
                            refreshID += 1
                        } label: {
                            Label(missing ? "无法读取 · \(path)" : path,
                                  systemImage: missing ? "exclamationmark.triangle" : "minus.circle")
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .help("取消关联 \(url.path)")
                    }
                }
            }
        } label: {
            Label(adding ? "正在读取" : "配置来源", systemImage: "folder")
        }
        .fixedSize().disabled(adding).help("关联或移除本地配置文件")
        .task(id: refreshID) {
            let unreadable = await Task.detached(priority: .utility) {
                Set(files.filter { !FileManager.default.isReadableFile(atPath: $0.path) })
            }.value
            guard !Task.isCancelled else { return }
            unavailable = unreadable
        }
        .alert("部分配置无法读取", isPresented: $showingIssue) {
            Button("好", role: .cancel) {}
        } message: {
            Text(issue)
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = "添加本地配置"
        panel.prompt = "关联"
        panel.allowedContentTypes = ["yaml", "yml", "json"].compactMap { UTType(filenameExtension: $0) }
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        adding = true
        Task {
            do {
                try await CustomSources.add(urls)
            } catch {
                let linked = Set(CustomSources.files.map(\.path))
                let failed = urls.map { $0.standardizedFileURL.path }.filter { !linked.contains($0) }
                issue = ([error.localizedDescription] + failed.prefix(3)).joined(separator: "\n")
                showingIssue = true
            }
            // A batch may have saved valid files before reporting an unreadable file.
            adding = false
            refreshID += 1
        }
    }
}
