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
    @State private var showingChanges = false
    @State private var errorsOnly = false
    @State private var confirmingClear = false
    @FocusState private var searching: Bool
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("accent") private var accent = LaneAccent.teal

    private var searchPrompt: String {
        switch model.page {
        case .apps: return "搜索应用或节点"
        case .nodes: return "搜索节点或配置"
        case .events: return "搜索连接记录"
        }
    }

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
                    HStack(spacing: 5) {
                        Button { searching = true } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut("f").help("搜索")
                        TextField(searchPrompt, text: $query)
                            .textFieldStyle(.plain).frame(width: 124).focused($searching)
                            .onExitCommand { query = ""; searching = false }
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).help("清除搜索")
                        }
                    }.padding(.horizontal, 6)
                    if model.page != .events {
                        Button {
                            query = ""
                            if model.page == .apps { model.addApps() } else { model.addNode() }
                        } label: {
                            Label(model.page == .apps ? "添加应用" : "添加节点", systemImage: "plus")
                        }.help(model.page == .apps ? "添加应用" : "添加节点").disabled(model.locked)
                    } else {
                        Toggle(isOn: $errorsOnly) { Label("仅看异常", systemImage: errorsOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") }
                            .toggleStyle(.button).help(errorsOnly ? "显示全部记录" : "仅看异常")
                        Button { confirmingClear = true } label: { Label("清空记录", systemImage: "trash") }
                            .disabled(model.events.isEmpty).help("清空全部记录")
                            .confirmationDialog("清空全部连接记录？", isPresented: $confirmingClear) {
                                Button("清空全部记录", role: .destructive) { model.clearEvents(); query = ""; errorsOnly = false }
                            } message: { Text("共 \(model.events.count) 条，包含被筛选隐藏的记录。") }
                    }
                }
            }
        }
        .onChange(of: model.page) { _, _ in query = "" }
        .onChange(of: model.library.selected) { _, _ in query = "" }
        .onChange(of: scenePhase) { _, next in if next == .active && model.needsAttention { model.refreshStatus() } }
        .sheet(item: $model.profileEdit) { edit in ProfileEditor(model: model, edit: edit) }
        .sheet(item: $model.edit) { edit in
            NodeEditor(edit: edit, existing: model.plan.nodes) { try model.saveNode($0, assignTo: edit.assignTo?.id) }
        }
        .sheet(item: $removingNode) { node in NodeRemoval(model: model, node: node) }
    }

    @ViewBuilder private var notices: some View {
        if let error = model.loadError {
            Notice(text: error, symbol: "exclamationmark.triangle", color: .orange) {
                Button("重新读取") { model.load() }
            }
        } else if let notice = model.notice {
            Notice(text: notice, symbol: "exclamationmark.circle", color: .orange) {
                if model.needsAttention && !model.needsApproval && model.page != .events {
                    Button("查看记录") { model.page = .events }
                }
                Button { model.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("关闭提示")
            }
        }
        let changes = model.pendingChanges
        if !changes.isEmpty {
            let text = model.plan.activeRules.isEmpty ? "当前方案没有指定节点，应用后将停止分流。" : "\(changes.count) 个应用的线路待更新。当前连接仍使用原设置。"
            Notice(text: text, symbol: "arrow.triangle.2.circlepath", color: accent.color) {
                Button("查看变更") { showingChanges = true }
                    .popover(isPresented: $showingChanges) { RouteChangeList(changes: changes) }
                Button(model.applyTitle) { model.apply() }.disabled(model.locked).buttonStyle(.borderedProminent)
            }
        }
    }

    private func includes(_ value: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || value.localizedStandardContains(text)
    }

    private var apps: some View {
        let matchingNodes = Set(model.plan.nodes.filter { includes($0.name) || includes($0.sourceLabel) }.map(\.id))
        let rules = model.plan.rules.filter { includes($0.name) || includes($0.path) || $0.nodeID.map(matchingNodes.contains) == true }
        return Group {
            if rules.isEmpty {
                empty(symbol: "square.and.arrow.down", title: "拖入应用或可执行文件", action: "添加应用…", onClick: model.addApps)
            } else {
                List {
                    ruleSection("指定节点", rules.filter { $0.nodeID != nil })
                    ruleSection("跟随系统", rules.filter { $0.nodeID == nil })
                }.listStyle(.inset(alternatesRowBackgrounds: false))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { if dragging { RoundedRectangle(cornerRadius: 8).stroke(accent.color, style: StrokeStyle(lineWidth: 2, dash: [7, 5])).padding(8).allowsHitTesting(false) } }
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
        let visible = model.events.filter { (!errorsOnly || $0.failed) && includes($0.message) }
        if model.events.isEmpty {
            ContentUnavailableView("暂无连接记录", systemImage: "waveform.path.ecg")
        } else if visible.isEmpty {
            ContentUnavailableView {
                Label(errorsOnly && query.isEmpty ? "暂无异常记录" : "没有匹配的记录", systemImage: "line.3.horizontal.decrease.circle")
            } actions: {
                Button("显示全部记录") { query = ""; errorsOnly = false }
            }
        } else {
            List(visible) { event in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: event.failed ? "exclamationmark.triangle" : "circle.fill")
                        .font(.system(size: event.failed ? 12 : 7)).foregroundStyle(event.failed ? Color.orange : accent.color).frame(width: 16)
                        .accessibilityLabel(event.failed ? "异常" : "状态")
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
            ContentUnavailableView {
                Label("没有匹配的结果", systemImage: "magnifyingglass")
            } actions: { Button("清除搜索") { query = "" } }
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
                else if model.needsAttention { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                else { Circle().fill(model.connected ? accent.color : Color.secondary.opacity(0.55)).frame(width: 8, height: 8) }
                Text(model.statusTitle).font(.headline).lineLimit(1)
                Spacer()
                SettingsLink { Image(systemName: "gearshape") }.buttonStyle(.plain).foregroundStyle(.secondary).help("设置")
            }
            Text(model.statusDetail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Button {
                if model.needsApproval { model.openApproval() } else { model.toggle() }
            } label: {
                Label(model.needsApproval ? "打开系统设置" : model.connected ? "停止分流" : "开启分流", systemImage: model.needsApproval ? "gearshape" : "power")
                    .fontWeight(.medium).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).disabled(model.needsApproval ? model.busy : !model.canToggle)
            .tint(model.connected ? .secondary : accent.color)
        }
    }
}
