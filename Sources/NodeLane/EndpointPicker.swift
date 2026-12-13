import SwiftUI
import LaneCore
import LaneDiscovery

struct EndpointSelection {
    enum Target {
        case local(DiscoveredEndpoint, ProxyKind)
        case line(LineReference)
    }

    let groupID: String
    let target: Target

    var line: LineReference? {
        guard case .line(let reference) = target else { return nil }
        return reference
    }

    func selectedKind(for endpoint: DiscoveredEndpoint) -> ProxyKind? {
        guard case .local(let selected, let kind) = target, selected.id == endpoint.id else { return nil }
        return kind
    }
}

struct EndpointPicker: View {
    let existing: [LaneNode]
    let linesOnly: Bool
    let preferred: LaneNode?
    @Binding var selection: EndpointSelection?
    @State private var groups: [EndpointGroup] = []
    @State private var query = ""
    @State private var refreshID = 0
    @State private var scanning = true
    @State private var addingSources = false
    @State private var choosingFiles = false
    @State private var profileID: String?
    @State private var changedSelection = false
    @FocusState private var searching: Bool

    private var searchText: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var results: [SearchGroup] {
        let text = searchText
        return groups.compactMap { SearchGroup($0, query: text, linesOnly: linesOnly) }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(linesOnly ? "搜索节点、配置或客户端" : "搜索入口、协议或地址", text: $query)
                        .textFieldStyle(.plain).focused($searching)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("清除搜索")
                    }
                }
                .padding(.horizontal, 8).frame(height: 27)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                ConfigurationSources(adding: $addingSources, refreshID: $refreshID, choosingFiles: $choosingFiles)
                    .disabled(scanning)
                Button { refreshID += 1 } label: {
                    Label("刷新", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }.disabled(scanning || addingSources).help("刷新线路和本地入口").keyboardShortcut("r")
            }
            content
                .frame(maxWidth: .infinity).frame(height: 304)
                .background(.background).clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.quaternary) }
            if changedSelection, selection == nil, !scanning {
                Label("原先的选择已失效，请重新选择。", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onKeyPress("f", phases: .down) { press in
            guard press.modifiers == .command else { return .ignored }
            searching = true
            return .handled
        }
        .onChange(of: query) {
            if let selection, !results.contains(where: { $0.id == selection.groupID && $0.refreshed(selection.target) != nil }) {
                self.selection = nil
            }
        }
        .onChange(of: selection != nil) { if selection != nil { changedSelection = false } }
        .task(id: refreshID) {
            let previous = selection
            selection = nil
            scanning = true
            let updated = await EndpointDiscovery.scan()
            guard !Task.isCancelled else { return }
            groups = updated.filter { linesOnly ? !$0.lineReferences.isEmpty : !$0.endpoints.isEmpty }
            scanning = false
            validate(previous)
        }
    }

    private func validate(_ previous: EndpointSelection?) {
        let visible = results
        if let previous {
            guard let group = visible.first(where: { $0.id == previous.groupID }),
                  let target = group.refreshed(previous.target) else {
                changedSelection = true
                return
            }
            profileID = group.id
            selection = EndpointSelection(groupID: group.id, target: target)
            return
        }
        guard refreshID == 0, let preferred else { return }
        if linesOnly, let line = preferred.line {
            guard let group = visible.first(where: { $0.lines.contains { $0.sourceID == line.sourceID } }) else {
                changedSelection = searchText.isEmpty
                return
            }
            profileID = group.id
            if let target = group.refreshed(.line(line)) {
                selection = EndpointSelection(groupID: group.id, target: target)
            } else {
                changedSelection = true
            }
        } else if !linesOnly, preferred.line == nil {
            for group in visible {
                if let endpoint = group.endpoints.first(where: { $0.selectable && $0.matches(preferred) }) {
                    selection = EndpointSelection(groupID: group.id, target: .local(endpoint, preferred.kind))
                    return
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if scanning {
            ProgressView("正在查找线路和本地入口…").controlSize(.small)
        } else if groups.isEmpty {
            ContentUnavailableView {
                Label(linesOnly ? "未发现配置节点" : "未发现代理入口", systemImage: "network.slash")
            } description: {
                Text(linesOnly ? "支持本地 YAML 和 JSON 配置文件。" : "请先在代理客户端开启 HTTP 或 SOCKS5 入口。")
            } actions: {
                if linesOnly {
                    Button("添加本地配置…") { choosingFiles = true }.disabled(addingSources)
                }
            }
        } else {
            let sections = results
            if sections.isEmpty {
                ContentUnavailableView {
                    Label("没有匹配的结果", systemImage: "magnifyingglass")
                } actions: {
                    Button("清除搜索") { query = "" }
                }
            } else if linesOnly, let current = sections.first(where: { $0.id == profileID }) ?? sections.first {
                lineBrowser(sections, current: current)
            } else {
                List {
                    ForEach(sections) { section in profileSection(section) }
                }.listStyle(.inset(alternatesRowBackgrounds: false))
            }
        }
    }

    private func lineBrowser(_ sections: [SearchGroup], current: SearchGroup) -> some View {
        let saved = Set(existing.compactMap { $0.line?.sourceID })
        let preferredID = preferred?.line?.sourceID
        let profile = Binding<String?>(get: { current.id }, set: { id in
            guard let id, id != current.id else { return }
            selection = nil
            profileID = id
        })
        let selected = Binding<String?>(get: {
            selection?.groupID == current.id ? selection?.line?.sourceID : nil
        }, set: { id in
            guard let id, let line = current.lines.first(where: { $0.sourceID == id }), line.unavailableReason == nil else { return }
            if id == selection?.line?.sourceID { return }
            profileID = current.id
            var target = EndpointSelection.Target.line(line)
            if let original = preferred?.line, id == original.sourceID {
                target = current.refreshed(.line(original)) ?? target
            }
            selection = EndpointSelection(groupID: current.id, target: target)
        })
        return HStack(spacing: 0) {
            List(sections, selection: profile) { section in
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(section.group.profile).fontWeight(.medium).truncationMode(.middle)
                        Text(section.group.client).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 2)
                    Text("\(section.lines.count)").monospacedDigit().font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1).padding(.vertical, 5).tag(section.id).help(section.group.profile)
            }
            .listStyle(.sidebar).frame(width: 200).accessibilityLabel("代理配置")
            Divider()
            ScrollViewReader { proxy in
                List(current.lines, selection: selected) { line in
                    LineRow(line: line, current: line.sourceID == preferredID, saved: saved.contains(line.sourceID))
                        .tag(line.sourceID).id(line.sourceID)
                        .selectionDisabled(line.unavailableReason != nil)
                }
                .listStyle(.inset(alternatesRowBackgrounds: false)).accessibilityLabel("配置内的节点")
                .onAppear {
                    if let id = selected.wrappedValue ?? preferredID { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .id(current.id)
        }
    }

    private func profileSection(_ section: SearchGroup) -> some View {
        let current = selection?.groupID == section.id ? selection : nil
        return Section {
            ForEach(section.endpoints) { endpoint in
                EndpointRow(endpoint: endpoint, existing: existing, preferred: preferred, selectedKind: current?.selectedKind(for: endpoint)) { kind in
                    selection = EndpointSelection(groupID: section.id, target: .local(endpoint, kind))
                }
            }
            if section.group.lineReferences.isEmpty, let note = section.group.note, !note.isEmpty {
                Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            HStack(spacing: 8) {
                Text(section.group.client).fontWeight(.semibold)
                Text(section.group.profile).foregroundStyle(.secondary).truncationMode(.middle).help(section.group.profile)
                Spacer(minLength: 4)
            }.lineLimit(1)
        }
    }
}

private struct SearchGroup: Identifiable {
    let group: EndpointGroup
    let endpoints: [DiscoveredEndpoint]
    let lines: [LineReference]
    var id: String { group.id }

    init?(_ group: EndpointGroup, query: String, linesOnly: Bool) {
        self.group = group
        let all = query.isEmpty || group.client.localizedStandardContains(query) || group.profile.localizedStandardContains(query)
        endpoints = all ? group.endpoints : group.endpoints.filter { endpoint in
            endpoint.name.localizedStandardContains(query) || endpoint.address.localizedStandardContains(query)
                || endpoint.binding?.localizedStandardContains(query) == true
                || endpoint.kinds.contains { $0.title.localizedStandardContains(query) }
        }
        lines = all ? group.lineReferences : group.lineReferences.filter {
            $0.name.localizedStandardContains(query) || $0.kind.localizedStandardContains(query)
        }
        guard linesOnly ? !lines.isEmpty : !endpoints.isEmpty else { return nil }
    }

    func refreshed(_ previous: EndpointSelection.Target) -> EndpointSelection.Target? {
        switch previous {
        case .line(let original):
            guard let line = lines.first(where: { $0.sourceID == original.sourceID && $0.unavailableReason == nil }) else { return nil }
            if line.via == original.via { return .line(line) }
            guard let via = original.via, line.viaOptions.contains(via) else { return nil }
            return .line(line.choosingVia(via))
        case .local(let original, let kind):
            guard let endpoint = endpoints.first(where: { $0.id == original.id }),
                  endpoint.selectable, endpoint.address == original.address,
                  endpoint.binding == original.binding, endpoint.kinds.contains(kind) else { return nil }
            return .local(endpoint, kind)
        }
    }
}

private struct LineRow: View {
    let line: LineReference
    let current: Bool
    let saved: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(line.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                if let reason = line.unavailableReason {
                    Label(reason, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 2)
            if current || saved {
                Text(current ? "当前分配" : "已添加").font(.caption).foregroundStyle(.secondary).fixedSize()
            }
            Text(line.kind.uppercased()).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).frame(width: 84, alignment: .trailing)
        }
        .padding(.vertical, 6).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .help([line.name, line.sourceLabel, line.unavailableReason].compactMap { $0 }.joined(separator: " · "))
    }
}

private struct EndpointRow: View {
    let endpoint: DiscoveredEndpoint
    let existing: [LaneNode]
    let preferred: LaneNode?
    let selectedKind: ProxyKind?
    let choose: (ProxyKind) -> Void

    private func saved(_ kind: ProxyKind) -> Bool {
        existing.contains { $0.kind == kind && endpoint.matches($0) }
    }

    var body: some View {
        let current = preferred.flatMap { endpoint.matches($0) ? $0.kind : nil }
        let kind = selectedKind ?? current ?? endpoint.kinds.first
        let selected = selectedKind != nil
        HStack(spacing: 10) {
            Button {
                if let kind { choose(kind) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(endpoint.binding ?? endpoint.name).fontWeight(.medium).help(endpoint.name)
                            if endpoint.binding != nil { Text("独立入口").font(.caption).foregroundStyle(.secondary) }
                        }.truncationMode(.middle)
                        HStack(spacing: 8) {
                            Text(endpoint.address).monospacedDigit().foregroundStyle(.secondary)
                                .truncationMode(.middle).help(endpoint.address)
                            Text(endpoint.status).foregroundStyle(endpoint.selectable ? Color.secondary : Color.orange)
                                .help(endpoint.status)
                        }.font(.caption)
                    }.lineLimit(1)
                    Spacer(minLength: 2)
                    if let current, current == kind {
                        Text("当前分配").font(.caption).foregroundStyle(.secondary).fixedSize()
                    } else if let kind, saved(kind) {
                        Text("已添加").font(.caption).foregroundStyle(.secondary).fixedSize()
                    } else if let other = endpoint.kinds.first(where: saved) {
                        Text("\(other.title) 已添加").font(.caption).foregroundStyle(.secondary).fixedSize()
                    }
                }.padding(.vertical, 5).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            if let kind, endpoint.kinds.count > 1 {
                Menu(kind.title) {
                    ForEach(endpoint.kinds, id: \.self) { option in
                        Button(saved(option) ? "\(option.title) · 已添加" : option.title) { choose(option) }
                    }
                }.frame(width: 88).help("选择协议")
            } else if let kind {
                Text(kind.title).font(.caption).foregroundStyle(.secondary).frame(width: 88)
            }
        }.disabled(!endpoint.selectable || kind == nil)
    }
}
