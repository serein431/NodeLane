import SwiftUI
import LaneCore

struct RouteChangeList: View {
    let changes: [LanePlan.RouteChange]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("待应用的变更").font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(changes) { change in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(change.rule.name).fontWeight(.medium).lineLimit(1).help(change.rule.path)
                            destination("当前", change.previous)
                            destination("更改后", change.next)
                        }
                        if change.id != changes.last?.id { Divider() }
                    }
                }
            }.frame(maxHeight: 320).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(width: 400, alignment: .leading)
    }

    private func destination(_ label: String, _ node: LaneNode?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
            Text(node.map { "\($0.name) · \($0.sourceLabel)" } ?? "跟随系统")
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.font(.callout)
    }
}

struct NodeRemoval: View {
    @ObservedObject var model: Dashboard
    let node: LaneNode
    @Environment(\.dismiss) private var dismiss
    @State private var replacement: UUID?
    @State private var error: String?

    private var affected: [LaneProfile] { model.library.profilesUsing(node.id) }
    private var canUnassign: Bool { affected.allSatisfy { $0.id == model.library.selected } }
    private var alternatives: [LaneNode] { model.library.nodes.filter { $0.id != node.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("移除“\(node.name)”").font(.title2.bold()).lineLimit(2).truncationMode(.middle)
            if affected.isEmpty {
                Text("此节点尚未分配给应用。").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(affected) { profile in
                            let apps = profile.rules.filter { $0.nodeID == node.id }.map(\.name)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(profile.name) · \(apps.count) 个应用").fontWeight(.medium)
                                Text(apps.joined(separator: "、")).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
                if !canUnassign && alternatives.isEmpty {
                    Text("该节点正在其他方案中使用。请先添加一个替代节点，或在相应方案中取消分配。")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Picker("移除后", selection: $replacement) {
                        Text(canUnassign ? "跟随系统" : "为以上所有方案选择替代节点").tag(UUID?.none)
                        ForEach(alternatives) { candidate in
                            Text(candidate.menuTitle).tag(Optional(candidate.id))
                        }
                    }.onChange(of: replacement) { error = nil }
                }
            }
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(replacement == nil ? "移除节点" : "替换并移除", role: .destructive, action: remove)
                    .disabled(model.locked || (!canUnassign && replacement == nil))
            }
        }.padding(24).frame(width: 440)
    }

    private func remove() {
        do {
            if let replacement {
                try model.changeLibrary { try $0.replaceNode(node.id, with: replacement) }
            } else {
                try model.removeNode(node.id)
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
