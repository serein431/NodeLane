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
    let preferred: LineReference?
    @Binding var selection: EndpointSelection?
    @State private var groups: [EndpointGroup] = []
    @State private var query = ""
    @State private var refreshID = 0
    @State private var scanning = true
    @State private var addingSources = false
    @State private var profileID: String?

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
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("清除搜索")
                    }
                }
                .padding(.horizontal, 8).frame(height: 27)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                ConfigurationSources(adding: $addingSources, refreshID: $refreshID)
                    .disabled(scanning)
                Button { refreshID += 1 } label: {
                    Label("刷新", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }.disabled(scanning || addingSources).help("刷新线路和本地入口").keyboardShortcut("r")
            }
            content
                .frame(maxWidth: .infinity).frame(height: 304)
                .background(.background).clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.quaternary) }
        }
        .onChange(of: query) { validate(selection) }
        .task(id: refreshID) {
            let previous = selection
            selection = nil
            scanning = true
            let updated = await EndpointDiscovery.scan()
            guard !Task.isCancelled else { return }
            groups = updated.filter { linesOnly ? !$0.lineReferences.isEmpty : !$0.endpoints.isEmpty }
            if !groups.contains(where: { $0.id == profileID }) {
                profileID = groups.first { group in
                    guard let preferred else { return false }
                    return group.lineReferences.contains { $0.sourceID == preferred.sourceID }
                }?.id ?? groups.first?.id
            }
            scanning = false
            validate(previous)
        }
    }

    private func validate(_ previous: EndpointSelection?) {
        guard let previous else { return }
        guard let group = results.first(where: { $0.id == previous.groupID }),
              let target = group.refreshed(previous.target) else {
            selection = nil
            return
        }
        if selection == nil {
            selection = EndpointSelection(groupID: group.id, target: target)
        }
    }

    @ViewBuilder private var content: some View {
        if scanning {
            ProgressView("正在查找线路和本地入口…").controlSize(.small)
        } else if groups.isEmpty {
            ContentUnavailableView {
                Label(linesOnly ? "未发现配置节点" : "未发现代理入口", systemImage: "network.slash")
            } description: {
                if linesOnly { Text("可在“配置来源”中添加本地 YAML 或 JSON 文件。") }
            }
        } else {
            let sections = results
            if sections.isEmpty {
                ContentUnavailableView("没有匹配的结果", systemImage: "magnifyingglass")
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
        let profile = Binding<String?>(get: { current.id }, set: { id in
            guard let id, id != current.id else { return }
            selection = nil
            profileID = id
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
            List(current.lines) { line in
                LineRow(line: line, selected: selection?.line?.sourceID == line.sourceID, saved: saved.contains(line.sourceID)) {
                    profileID = current.id
                    selection = EndpointSelection(groupID: current.id, target: .line(line))
                }
            }
            .id(current.id).listStyle(.inset(alternatesRowBackgrounds: false)).accessibilityLabel("配置内的节点")
        }
    }

    private func profileSection(_ section: SearchGroup) -> some View {
        let current = selection?.groupID == section.id ? selection : nil
        return Section {
            ForEach(section.endpoints) { endpoint in
                EndpointRow(endpoint: endpoint, existing: existing, selectedKind: current?.selectedKind(for: endpoint)) { kind in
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
            guard let line = lines.first(where: { $0.id == original.id && $0.unavailableReason == nil }) else { return nil }
            return .line(line)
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
    let selected: Bool
    let saved: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(line.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                if saved { Text("已添加").font(.caption).foregroundStyle(.secondary).fixedSize() }
                if let reason = line.unavailableReason {
                    Text(reason).font(.caption).foregroundStyle(.orange).fixedSize()
                } else {
                    Text(line.kind.uppercased()).font(.caption).foregroundStyle(.secondary).frame(width: 88)
                }
            }.padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(line.unavailableReason != nil)
        .help(line.unavailableReason ?? "\(line.name) · \(line.sourceLabel)")
    }
}

private struct EndpointRow: View {
    let endpoint: DiscoveredEndpoint
    let existing: [LaneNode]
    let selectedKind: ProxyKind?
    let choose: (ProxyKind) -> Void

    private func saved(_ kind: ProxyKind) -> Bool {
        existing.contains { $0.kind == kind && endpoint.matches($0) }
    }

    var body: some View {
        let kind = selectedKind ?? endpoint.kinds.first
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
                    if let kind, saved(kind) {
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
