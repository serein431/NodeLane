import SwiftUI
import LaneCore
import LaneDiscovery

extension LineReference {
    var sourceLabel: String { "\(client) · \(profile) · \(kind.uppercased())" }
}

extension LaneNode {
    var sourceLabel: String {
        guard let line else { return "\(kind.title) · \(endpoint)" }
        let source = name == line.name ? line.sourceLabel : "\(line.name) · \(line.sourceLabel)"
        return source + (line.via.map { " · 经 \($0)" } ?? "")
    }

    var menuTitle: String { line.map { "\(name) · \($0.profile)" } ?? name }
}

struct AppRow: View {
    @ObservedObject var model: Dashboard
    @AppStorage("compact") private var compact = false
    @AppStorage("paths") private var paths = true
    @AppStorage("accent") private var accent = LaneAccent.teal
    @State private var hovering = false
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
            assignmentControl
            Menu { options } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22)
                .accessibilityLabel("\(rule.name) 的更多操作").help("更多操作")
        }
        .padding(.vertical, compact ? 4 : 10).padding(.horizontal, 10).contentShape(Rectangle()).contextMenu { options }
    }

    private func chooseLine() { model.edit = NodeEdit(assignTo: rule) }

    private var assignmentControl: some View {
        HStack(spacing: 0) {
            Button(action: chooseLine) {
                HStack(spacing: 9) {
                    Image(systemName: assigned == nil ? "plus" : (assigned?.line == nil ? "server.rack" : "arrow.triangle.branch"))
                        .font(.body.weight(.medium)).foregroundStyle(accent.color).frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        if let node = assigned {
                            Text(node.name).fontWeight(.medium)
                            Text(node.line.map { "\($0.client) · \($0.profile)" } ?? node.sourceLabel)
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("选择节点…").foregroundStyle(accent.color).fontWeight(.medium)
                        }
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 2)
                }.padding(.horizontal, 10).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("为\(rule.name)选择节点")
            .accessibilityValue(assigned?.menuTitle ?? "跟随系统")
            .help(assigned.map { "\($0.name) · \($0.sourceLabel)\n点按更换节点" } ?? "从配置或代理入口选择节点")
            Divider().frame(height: 18)
            Menu {
                Button { model.assign(rule, to: nil) } label: {
                    if assigned == nil { Label("跟随系统", systemImage: "checkmark") } else { Text("跟随系统") }
                }
                if !model.plan.nodes.isEmpty {
                    Section("已保存的节点") {
                        ForEach(model.plan.nodes) { node in
                            Button { model.assign(rule, to: node) } label: {
                                if node.id == rule.nodeID { Label(node.menuTitle, systemImage: "checkmark") }
                                else { Text(node.menuTitle) }
                            }
                        }
                    }
                }
                Divider()
                Button("从配置选择…", systemImage: "list.bullet.rectangle", action: chooseLine)
                Button("添加代理入口…", systemImage: "plus") { model.edit = NodeEdit(assignTo: rule, localEntry: true) }
            } label: {
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).frame(width: 30, height: 30)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 32)
            .accessibilityLabel("\(rule.name) 的快捷切换菜单").help("切换已保存的节点或跟随系统")
        }
        .frame(width: 234, height: compact ? 38 : 44)
        .background(hovering ? accent.color.opacity(0.10) : Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        .onHover { hovering = $0 }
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
    private var usage: String {
        let profiles = model.library.profilesUsing(node.id)
        let count = profiles.flatMap(\.rules).filter { $0.nodeID == node.id }.count
        if count == 0 { return "未分配" }
        if model.library.profiles.count == 1 { return "\(count) 个应用" }
        return "\(profiles.count) 个方案 · \(count) 条规则"
    }
    private var checkTitle: String { node.line == nil ? "检查 TCP 端口" : "检查线路配置" }

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: node.line == nil ? "server.rack" : "network")
                .font(.title2).foregroundStyle(accent.color).frame(width: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(node.name).fontWeight(.medium).lineLimit(1).help(node.name)
                Text(node.sourceLabel).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(node.sourceLabel)
            }
            Spacer()
            if let result {
                Text(result).font(.caption).foregroundStyle(failed ? Color.orange : accent.color)
                    .lineLimit(2).frame(maxWidth: 160, alignment: .trailing).textSelection(.enabled).help(result)
            } else {
                Text(usage).foregroundStyle(.secondary).font(.caption).fixedSize()
            }
            Button { check() } label: {
                if testing { ProgressView().controlSize(.small) }
                else {
                    Label(checkTitle, systemImage: node.line == nil ? "waveform.path.ecg" : "doc.text.magnifyingglass")
                        .labelStyle(.iconOnly)
                }
            }.frame(width: 28).disabled(testing).help(checkTitle)
            Button { model.edit = NodeEdit(original: node) } label: { Label("编辑", systemImage: "pencil").labelStyle(.iconOnly) }.help("编辑节点")
            Menu { Button("移除或替换节点…", action: remove) } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22).help("更多操作")
        }.padding(.vertical, compact ? 5 : 12).padding(.horizontal, 10)
        .onChange(of: node) { _, _ in task?.cancel(); result = nil; testing = false }
        .onDisappear { task?.cancel(); testing = false }
    }

    private func check() {
        result = nil
        testing = true
        task = Task {
            defer { if !Task.isCancelled { testing = false } }
            do {
                let message: String
                if let line = node.line {
                    try await EndpointDiscovery.validate(line)
                    message = "配置有效"
                } else {
                    let ms = try await PortCheck.measure(node)
                    message = ms == 0 ? "端口可达 · <1 ms" : "端口可达 · \(ms) ms"
                }
                guard !Task.isCancelled else { return }
                result = message
                failed = false
            } catch {
                guard !Task.isCancelled else { return }
                result = error.localizedDescription
                failed = true
            }
        }
    }
}
