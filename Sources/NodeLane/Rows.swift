import SwiftUI
import LaneCore

struct AppRow: View {
    @ObservedObject var model: Dashboard
    @AppStorage("compact") private var compact = false
    @AppStorage("paths") private var paths = true
    let rule: LaneRule
    private var missing: Bool { !FileManager.default.fileExists(atPath: rule.path) }
    private var assigned: LaneNode? { model.plan.nodes.first { $0.id == rule.nodeID } }

    var body: some View {
        HStack(spacing: 13) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: rule.path))
                .resizable().interpolation(.high).scaledToFit().frame(width: compact ? 26 : 37, height: compact ? 26 : 37)
            VStack(alignment: .leading, spacing: 3) {
                Text(rule.name).font(.body.weight(.medium)).lineLimit(1).help(rule.path)
                if missing {
                    Button("找不到程序，重新选择") { model.chooseApplications(replacing: rule.id) }
                        .buttonStyle(.link).foregroundStyle(.orange).font(.caption)
                } else if paths {
                    Text((rule.path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).font(.caption).help(rule.path)
                }
            }
            Spacer(minLength: 8)
            Menu {
                Button { model.assign(rule, to: nil) } label: {
                    if assigned == nil { Label("跟随系统", systemImage: "checkmark") } else { Text("跟随系统") }
                }
                Divider()
                ForEach(model.plan.nodes) { node in
                    Button { model.assign(rule, to: node) } label: {
                        if node.id == rule.nodeID { Label(node.name, systemImage: "checkmark") } else { Text(node.name) }
                    }
                }
                Divider()
                Button("添加节点…", systemImage: "plus") { model.edit = NodeEdit(assignTo: rule.id) }
            } label: {
                Text(assigned?.name ?? "跟随系统").lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 226)
            .accessibilityLabel("\(rule.name) 的节点").help(assigned.map { "\($0.name) · \($0.endpoint)" } ?? "跟随系统")
            Menu { options } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22).help("更多操作")
        }
        .padding(.vertical, compact ? 4 : 10).padding(.horizontal, 10).contentShape(Rectangle()).contextMenu { options }
    }

    @ViewBuilder private var options: some View {
        Button("重新选择程序…") { model.chooseApplications(replacing: rule.id) }
        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rule.path)]) }.disabled(missing)
        Divider()
        Button("移除规则", role: .destructive) { model.update { $0.rules.removeAll { $0.id == rule.id } } }
    }
}

struct NodeRow: View {
    @ObservedObject var model: Dashboard
    @AppStorage("compact") private var compact = false
    @AppStorage("accent") private var accent = LaneAccent.teal
    let node: LaneNode
    let remove: () -> Void
    @State private var result: String?
    @State private var testing = false
    @State private var failed = false
    @State private var task: Task<Void, Never>?
    private var count: Int { model.plan.rules.filter { $0.nodeID == node.id }.count }

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: "server.rack").font(.title2).foregroundStyle(accent.color).frame(width: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(node.name).fontWeight(.medium).lineLimit(1).help(node.name)
                Text("\(node.kind.title) · \(node.endpoint)").monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer()
            if let result {
                Text(result).font(.caption).foregroundStyle(failed ? Color.orange : Color.lane).lineLimit(1).help(result)
            } else {
                Text("\(count) 个应用").foregroundStyle(.secondary).font(.caption)
            }
            Button { check() } label: {
                if testing { ProgressView().controlSize(.small) }
                else { Label("检查端口", systemImage: "waveform.path.ecg").labelStyle(.iconOnly) }
            }.frame(width: 28).disabled(testing).help("检查 TCP 端口")
            Button { model.edit = NodeEdit(original: node) } label: { Label("编辑", systemImage: "pencil").labelStyle(.iconOnly) }.help("编辑节点")
            Menu { Button("删除节点…", role: .destructive, action: remove) } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22).help("更多操作")
        }.padding(.vertical, compact ? 5 : 12).padding(.horizontal, 10)
        .onChange(of: node) { _, _ in task?.cancel(); result = nil; testing = false }
        .onDisappear { task?.cancel(); testing = false }
    }

    private func check() {
        testing = true
        task = Task {
            defer { if !Task.isCancelled { testing = false } }
            do {
                let ms = try await PortCheck.measure(node)
                guard !Task.isCancelled else { return }
                result = ms == 0 ? "端口可达 · <1 ms" : "端口可达 · \(ms) ms"
                failed = false
            } catch {
                guard !Task.isCancelled else { return }
                result = "端口不可达"
                failed = true
            }
        }
    }
}
