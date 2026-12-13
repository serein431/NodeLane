import SwiftUI
import LaneCore

enum Page: String, CaseIterable, Identifiable {
    case apps = "应用分流"
    case nodes = "代理节点"
    case events = "连接记录"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .apps: return "square.grid.2x2"
        case .nodes: return "server.rack"
        case .events: return "waveform.path.ecg"
        }
    }
}

struct Workspace: View {
    @ObservedObject var model: Dashboard
    @State private var query = ""
    @State private var dragging = false
    @State private var removingNode: LaneNode?

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 38, height: 38)
                    Text("NodeLane").font(.system(size: 18, weight: .semibold, design: .rounded))
                }.padding(.horizontal, 14).padding(.top, 10).accessibilityElement(children: .combine)
                ProfilePicker(model: model).padding(.horizontal, 16)
                List(Page.allCases, selection: $model.page) { item in
                    Label(item.rawValue, systemImage: item.symbol)
                        .font(.body.weight(.medium)).padding(.vertical, 5).tag(item)
                }.listStyle(.sidebar)
                ConnectionPanel(model: model).padding(.horizontal, 17).padding(.bottom, 18)
            }
            .navigationSplitViewColumnWidth(min: 182, ideal: 202, max: 228)
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                notices
                switch model.page {
                case .apps: apps
                case .nodes: nodes
                case .events: events
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .navigationTitle(model.page.rawValue)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if model.page != .events {
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField(model.page == .apps ? "搜索应用" : "搜索节点", text: $query)
                                .textFieldStyle(.plain).frame(width: 116)
                            if !query.isEmpty {
                                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(.secondary).help("清除搜索")
                            }
                        }.padding(.horizontal, 6)
                        Button {
                            query = ""
                            if model.page == .apps { model.addApps() } else { model.addNode() }
                        } label: {
                            Label(model.page == .apps ? "添加应用" : "添加节点", systemImage: "plus")
                        }.help(model.page == .apps ? "添加应用" : "添加节点").disabled(model.locked)
                    } else {
                        Button { model.clearEvents() } label: { Label("清空记录", systemImage: "trash") }
                            .disabled(model.events.isEmpty).help("清空记录")
                    }
                }
            }
        }
        .onChange(of: model.page) { _, _ in query = "" }
        .onChange(of: model.library.selected) { _, _ in query = "" }
        .sheet(item: $model.profileEdit) { edit in ProfileEditor(model: model, edit: edit) }
        .sheet(item: $model.edit) { edit in
            NodeEditor(edit: edit, existing: model.plan.nodes) { try model.saveNode($0, assignTo: edit.assignTo?.id) }
        }
        .confirmationDialog("删除节点？", isPresented: Binding(get: { removingNode != nil }, set: { if !$0 { removingNode = nil } }), presenting: removingNode) { node in
            Button("删除“\(node.name)”", role: .destructive) { model.removeNode(node.id) }
            Button("取消", role: .cancel) {}
        } message: { node in
            let count = model.plan.rules.filter { $0.nodeID == node.id }.count
            Text(count == 0 ? "这个节点未分配给应用。" : "使用此节点的 \(count) 个应用将恢复跟随系统。")
        }
    }

    @ViewBuilder private var notices: some View {
        if let error = model.loadError {
            Notice(text: error, symbol: "exclamationmark.triangle", color: .orange) {
                Button("重新读取") { model.load() }
            }
        } else if let notice = model.notice {
            Notice(text: notice, symbol: "exclamationmark.circle", color: .orange) {
                if model.needsApproval {
                    Button("系统设置") { model.openApproval() }
                }
                Button { model.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("关闭提示")
            }
        }
        if model.hasChanges {
            Notice(text: "配置已保存，当前连接仍使用上次的设置。", symbol: "arrow.triangle.2.circlepath", color: .lane) {
                Button("应用更改") { model.apply() }.disabled(model.busy).buttonStyle(.borderedProminent)
            }
        }
    }

    private func includes(_ value: String) -> Bool {
        query.isEmpty || value.localizedCaseInsensitiveContains(query)
    }

    private var apps: some View {
        let rules = model.plan.rules.filter { includes($0.name) || includes($0.path) }
        return Group {
            if rules.isEmpty {
                empty(symbol: "square.stack.3d.up", title: "添加要分流的应用", action: "添加应用", onClick: model.addApps)
            } else {
                List {
                    ruleSection("指定节点", rules.filter { $0.nodeID != nil })
                    ruleSection("跟随系统", rules.filter { $0.nodeID == nil })
                }.listStyle(.inset(alternatesRowBackgrounds: false))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { if dragging { RoundedRectangle(cornerRadius: 8).stroke(Color.lane, lineWidth: 2).padding(8).allowsHitTesting(false) } }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.locked, !urls.isEmpty else { return false }
            query = ""
            model.addApplications(urls)
            return true
        } isTargeted: { dragging = $0 }
    }

    @ViewBuilder private func ruleSection(_ title: String, _ rules: [LaneRule]) -> some View {
        if !rules.isEmpty {
            Section {
                ForEach(rules) { rule in
                    AppRow(model: model, rule: rule).disabled(model.locked)
                }
            } header: {
                GroupTitle(title: title, count: rules.count)
            }
        }
    }

    @ViewBuilder private var nodes: some View {
        let visible = model.plan.nodes.filter { includes($0.name) || includes($0.sourceLabel) }
        if visible.isEmpty {
            empty(symbol: "server.rack", title: "添加第一个节点", action: "添加节点", onClick: model.addNode)
        } else {
            List {
                Section {
                    ForEach(visible) { node in
                        NodeRow(model: model, node: node) { removingNode = node }.disabled(model.locked)
                    }
                } header: { GroupTitle(title: "已保存", count: visible.count) }
            }.listStyle(.inset(alternatesRowBackgrounds: false))
        }
    }

    @ViewBuilder private var events: some View {
        if model.events.isEmpty {
            ContentUnavailableView("暂无连接记录", systemImage: "waveform.path.ecg")
        } else {
            List(model.events) { event in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: event.failed ? "exclamationmark.triangle" : "circle.fill")
                        .font(.system(size: event.failed ? 12 : 7)).foregroundStyle(event.failed ? Color.orange : Color.lane).frame(width: 16)
                    Text(event.message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Text(event.date.formatted(.dateTime.month().day().hour().minute().second()))
                        .monospacedDigit().font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 8).padding(.horizontal, 10)
            }.listStyle(.inset(alternatesRowBackgrounds: false))
        }
    }

    @ViewBuilder private func empty(symbol: String, title: String, action: String, onClick: @escaping () -> Void) -> some View {
        if !query.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            ContentUnavailableView {
                Label(title, systemImage: symbol)
            } actions: {
                Button(action, action: onClick).buttonStyle(.borderedProminent).controlSize(.large).disabled(model.locked)
            }
        }
    }
}

private struct GroupTitle: View {
    let title: String
    let count: Int
    var body: some View {
        HStack(spacing: 6) {
            Text(title).fontWeight(.semibold)
            Text("\(count)").monospacedDigit().foregroundStyle(.tertiary)
        }.font(.subheadline).padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
    }
}

private struct Notice<Actions: View>: View {
    let text: String
    let symbol: String
    let color: Color
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 4)
            actions()
        }.padding(.horizontal, 20).padding(.vertical, 11).background(color.opacity(0.085))
    }
}

private struct ConnectionPanel: View {
    @ObservedObject var model: Dashboard
    @AppStorage("accent") private var accent = LaneAccent.teal
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Divider().padding(.bottom, 4)
            HStack(spacing: 7) {
                if model.busy { ProgressView().controlSize(.small) }
                else { Circle().fill(model.connected ? accent.color : Color.secondary.opacity(0.55)).frame(width: 8, height: 8) }
                Text(model.statusTitle).font(.headline).lineLimit(1)
                Spacer()
                SettingsLink { Image(systemName: "gearshape") }.buttonStyle(.plain).foregroundStyle(.secondary).help("外观和菜单栏设置")
            }
            Text(model.statusDetail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Button { model.toggle() } label: {
                Label(model.connected ? "停止分流" : "开启分流", systemImage: "power")
                    .fontWeight(.medium).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(!model.canToggle)
            .tint(model.connected ? .secondary : accent.color)
        }
    }
}
