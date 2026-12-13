import SwiftUI
import LaneCore
import LaneDiscovery

struct NodeEdit: Identifiable {
    let id = UUID()
    var original: LaneNode?
    var assignTo: LaneRule?
    var localEntry = false
}

struct NodeEditor: View {
    private enum Source { case current, lines, ports, manual }

    let edit: NodeEdit
    let existing: [LaneNode]
    let save: (LaneNode) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var source: Source
    @State private var selection: EndpointSelection?
    @State private var name: String
    @State private var suggestedName = ""
    @State private var address: String
    @State private var kind: ProxyKind
    @State private var error: String?
    @FocusState private var focused: Bool

    init(edit: NodeEdit, existing: [LaneNode] = [], save: @escaping (LaneNode) throws -> Void) {
        self.edit = edit
        self.existing = existing
        self.save = save
        let original = edit.original
        let mode: Source
        if let original { mode = original.line == nil ? .manual : .current }
        else { mode = edit.localEntry ? .ports : .lines }
        _source = State(initialValue: mode)
        _name = State(initialValue: edit.original?.name ?? "")
        _address = State(initialValue: mode == .manual ? original?.endpoint ?? "" : "")
        _kind = State(initialValue: mode == .manual ? original?.kind ?? .socks5 : .socks5)
    }

    private var assigned: LaneNode? {
        edit.original ?? existing.first { $0.id == edit.assignTo?.nodeID }
    }

    private var line: LineReference? {
        switch source {
        case .current: return edit.original?.line
        case .lines: return selection?.line
        case .ports, .manual: return nil
        }
    }

    private var chosenLine: LineReference? {
        guard source == .lines, let reference = line else { return line }
        guard reference.unavailableReason == nil else { return nil }
        guard !reference.viaOptions.isEmpty else { return reference }
        guard let via = reference.via, reference.viaOptions.contains(via) else { return nil }
        return reference
    }

    private var savedNode: LaneNode? {
        guard source != .current, !existing.isEmpty else { return nil }
        let candidate: LaneNode
        if line != nil {
            guard let line = chosenLine else { return nil }
            candidate = LaneNode(id: edit.id, name: line.name, line: line)
        } else {
            guard source == .manual || (source == .ports && selection != nil),
                  let input = try? LaneNode.parse(address, defaultKind: kind, name: kind.title, id: edit.id) else { return nil }
            candidate = input
        }
        return existing.first { $0.id != edit.original?.id && $0.hasSameEndpoint(as: candidate) }
    }

    private var canSave: Bool {
        if line != nil && chosenLine == nil { return false }
        if let savedNode { return edit.assignTo != nil && savedNode.id != edit.assignTo?.nodeID }
        switch source {
        case .current: return line != nil
        case .lines: return chosenLine != nil
        case .ports: return selection != nil && selection?.line == nil
        case .manual: return !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var submitTitle: String {
        guard edit.assignTo != nil else { return "保存" }
        return "分配节点"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                if let rule = edit.assignTo {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: rule.path)).resizable().frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.name).font(.title2.bold()).help(rule.path)
                        let current = assigned.map { node in
                            node.line.map { "\($0.profile) · \(node.name)" } ?? node.name
                        } ?? "跟随系统"
                        Text("当前分配 · \(current)").font(.caption).foregroundStyle(.secondary).help(current)
                    }.lineLimit(1).truncationMode(.middle)
                } else {
                    Text(edit.original == nil ? "添加节点" : "编辑节点").font(.title2.bold())
                }
                Spacer()
                Picker("节点来源", selection: $source) {
                    if edit.original?.line != nil { Text("当前线路").tag(Source.current) }
                    Text("配置节点").tag(Source.lines)
                    Text("代理入口").tag(Source.ports)
                    Text("手动填写").tag(Source.manual)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            switch source {
            case .current:
                if let line {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(line.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(line.name)
                        Text(line.sourceLabel).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(line.sourceLabel)
                    }
                }
            case .lines, .ports:
                EndpointPicker(existing: existing, linesOnly: source == .lines, preferred: assigned,
                               selection: Binding(get: { selection }, set: select))
                    .id(source)
            case .manual:
                manualFields
            }
            if let line { viaField(line) }
            if edit.assignTo == nil || source != .lines {
                HStack(spacing: 14) {
                    Text("名称").foregroundStyle(.secondary)
                    if let savedNode {
                        Text(savedNode.name).lineLimit(1).help(savedNode.name)
                        Spacer()
                        Text("已添加").font(.caption).foregroundStyle(.secondary).fixedSize()
                    } else {
                        TextField(source == .manual ? "可选，默认使用协议和地址" : "节点名称", text: $name)
                            .onChange(of: name) { error = nil }
                    }
                }.controlSize(.large).frame(minHeight: 28)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if source == .lines, let line {
                    Label("\(line.profile) · \(line.name)", systemImage: "arrow.turn.down.right")
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help("\(line.name) · \(line.sourceLabel)")
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(submitTitle, action: submit)
                    .keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .padding(22).frame(width: 700)
        .onChange(of: source) {
            selection = nil
            if name == suggestedName || edit.assignTo != nil { name = edit.original?.name ?? "" }
            suggestedName = ""
            error = nil
        }
    }

    @ViewBuilder private func viaField(_ reference: LineReference) -> some View {
        if source == .lines, let reason = reference.unavailableReason {
            Label(reason, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
        } else if source == .lines, !reference.viaOptions.isEmpty {
            let choice = Binding<String?>(get: { chosenLine?.via }, set: { value in
                guard let value, let groupID = selection?.groupID, reference.viaOptions.contains(value) else { return }
                selection = EndpointSelection(groupID: groupID, target: .line(reference.choosingVia(value)))
                error = nil
            })
            Picker("前置线路", selection: choice) {
                if chosenLine == nil { Text("请选择前置线路").tag(String?.none) }
                ForEach(reference.viaOptions, id: \.self) { option in
                    Text(option).tag(Optional(option))
                }
            }
            .pickerStyle(.menu).lineLimit(1).truncationMode(.middle)
            .help(chosenLine?.via ?? "请选择前置线路")
        } else if let via = reference.via {
            HStack(spacing: 14) {
                Text("前置线路").foregroundStyle(.secondary)
                Text(via).lineLimit(1).truncationMode(.middle).help(via)
            }
        }
    }

    private func select(_ value: EndpointSelection?) {
        selection = value
        error = nil
        guard let value else {
            if name == suggestedName { name = edit.original?.name ?? "" }
            suggestedName = ""
            return
        }
        let title: String
        let detail: String
        switch value.target {
        case .line(let line):
            title = line.name
            detail = line.profile
        case .local(let endpoint, let selectedKind):
            address = endpoint.address
            kind = selectedKind
            title = endpoint.name
            detail = "\(kind.title) \(endpoint.port)"
        }
        guard name.isEmpty || name == suggestedName else { return }
        suggestedName = availableName(title, detail: detail)
        name = suggestedName
    }

    private func availableName(_ title: String, detail: String) -> String {
        let base = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = String(base.prefix(60))
        var index = 1
        while existing.contains(where: { $0.id != edit.original?.id && $0.name.localizedCaseInsensitiveCompare(candidate) == .orderedSame }) {
            let suffix = " · \(detail.prefix(24))" + (index == 1 ? "" : " \(index)")
            candidate = String(base.prefix(60 - suffix.count)) + suffix
            index += 1
        }
        return candidate
    }

    private var manualFields: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 16) {
            GridRow {
                Text("协议").foregroundStyle(.secondary)
                Picker("协议", selection: $kind) {
                    ForEach(ProxyKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                    .onChange(of: kind) { error = nil }
            }
            GridRow {
                Text("地址").foregroundStyle(.secondary)
                TextField("主机:端口 或代理链接", text: $address)
                    .focused($focused).textContentType(.URL)
                    .onAppear { focused = true }
                    .onChange(of: address) { _, value in
                        if value.contains("://"), let parsed = try? LaneNode.parse(value, defaultKind: kind) {
                            kind = parsed.kind
                            address = parsed.endpoint
                        }
                        error = nil
                    }
            }
        }.controlSize(.large)
    }

    private func submit() {
        guard canSave else { return }
        do {
            let id = edit.original?.id ?? edit.id
            let label = (savedNode?.name ?? name).trimmingCharacters(in: .whitespacesAndNewlines)
            let node: LaneNode
            if let line = chosenLine {
                let title = label.isEmpty ? availableName(line.name, detail: line.profile) : label
                node = LaneNode(id: id, name: title, line: line)
                try node.check()
            } else {
                node = try LaneNode.parse(address, defaultKind: kind, name: label, id: id)
            }
            try save(node)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
