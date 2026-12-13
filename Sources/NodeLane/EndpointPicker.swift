import SwiftUI
import LaneCore
import LaneDiscovery

struct EndpointSelection {
    let groupID: String
    let endpoint: DiscoveredEndpoint
    let kind: ProxyKind
}

struct EndpointPicker: View {
    let existing: [LaneNode]
    @Binding var selection: EndpointSelection?
    @State private var groups: [EndpointGroup] = []
    @State private var query = ""
    @State private var refreshID = 0
    @State private var scanning = true

    private var results: [SearchGroup] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return groups.compactMap { SearchGroup($0, query: text) }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索客户端、配置、地址或线路", text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("清除搜索")
                    }
                }
                .padding(.horizontal, 8).frame(height: 27)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                Button { refreshID += 1 } label: {
                    Label("刷新", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }.disabled(scanning).help("重新查找代理入口").keyboardShortcut("r")
            }
            content
                .frame(maxWidth: .infinity).frame(height: 268)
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
            groups = updated
            scanning = false
            validate(previous)
        }
    }

    private func validate(_ previous: EndpointSelection?) {
        guard let previous else { return }
        guard let group = results.first(where: { $0.id == previous.groupID }),
              let endpoint = group.endpoints.first(where: { $0.id == previous.endpoint.id }),
              endpoint.selectable, endpoint.address == previous.endpoint.address,
              endpoint.binding == previous.endpoint.binding, endpoint.kinds.contains(previous.kind) else {
            selection = nil
            return
        }
        if selection == nil {
            selection = EndpointSelection(groupID: group.id, endpoint: endpoint, kind: previous.kind)
        }
    }

    @ViewBuilder private var content: some View {
        if scanning {
            ProgressView("正在查找代理入口…").controlSize(.small)
        } else if groups.isEmpty {
            ContentUnavailableView("未发现代理入口", systemImage: "network.slash")
        } else {
            let sections = results
            if sections.isEmpty {
                ContentUnavailableView("没有匹配的入口或线路", systemImage: "magnifyingglass")
            } else {
                List(sections) { section in
                    Section {
                        ForEach(section.endpoints) { endpoint in
                            let selected = selection?.groupID == section.id && selection?.endpoint.id == endpoint.id
                            EndpointRow(endpoint: endpoint, existing: existing, selectedKind: selected ? selection?.kind : nil) { kind in
                                selection = EndpointSelection(groupID: section.id, endpoint: endpoint, kind: kind)
                            }
                        }
                        if let note = section.group.note, !note.isEmpty {
                            Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if !section.matchingLines.isEmpty {
                            Text("匹配的线路 · 无独立端口").foregroundStyle(.secondary).font(.caption)
                            lineNames(section.matchingLines)
                        } else if !section.group.lines.isEmpty {
                            DisclosureGroup("无独立端口的线路（\(section.group.lines.count)）") {
                                lineNames(section.group.lines)
                            }.font(.subheadline).foregroundStyle(.secondary)
                        }
                    } header: {
                        HStack(spacing: 8) {
                            Text(section.group.client).fontWeight(.semibold)
                            Text(section.group.profile).foregroundStyle(.secondary).truncationMode(.middle)
                        }.lineLimit(1).help(section.group.profile)
                    }
                }.listStyle(.inset(alternatesRowBackgrounds: false))
            }
        }
    }

    private func lineNames(_ names: [String]) -> some View {
        ForEach(names.indices, id: \.self) { index in
            Text(names[index]).font(.subheadline).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).help(names[index]).padding(.leading, 12)
        }
    }
}

private struct SearchGroup: Identifiable {
    let group: EndpointGroup
    let endpoints: [DiscoveredEndpoint]
    let matchingLines: [String]
    var id: String { group.id }

    init?(_ group: EndpointGroup, query: String) {
        self.group = group
        let all = query.isEmpty || group.client.localizedStandardContains(query) || group.profile.localizedStandardContains(query)
        endpoints = all ? group.endpoints : group.endpoints.filter { endpoint in
            endpoint.name.localizedStandardContains(query) || endpoint.address.localizedStandardContains(query)
                || endpoint.binding?.localizedStandardContains(query) == true
        }
        matchingLines = query.isEmpty ? [] : group.lines.filter { $0.localizedStandardContains(query) }
        guard all || !endpoints.isEmpty || !matchingLines.isEmpty else { return nil }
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
