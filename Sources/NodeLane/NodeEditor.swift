import SwiftUI
import LaneCore
import LaneDiscovery

struct NodeEdit: Identifiable {
    let id = UUID()
    var original: LaneNode?
    var assignTo: UUID?
}

struct NodeEditor: View {
    let edit: NodeEdit
    let existing: [LaneNode]
    let save: (LaneNode) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var automatic: Bool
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
        _automatic = State(initialValue: edit.original == nil)
        _name = State(initialValue: edit.original?.name ?? "")
        _address = State(initialValue: edit.original?.endpoint ?? "")
        _kind = State(initialValue: edit.original?.kind ?? .socks5)
    }

    private var savedNode: LaneNode? {
        guard edit.original == nil, !existing.isEmpty else { return nil }
        if automatic {
            guard let selection else { return nil }
            return existing.first { $0.kind == selection.kind && selection.endpoint.matches($0) }
        }
        guard let input = try? LaneNode.parse(address, defaultKind: kind, name: kind.title, id: edit.id) else { return nil }
        return existing.first { $0.hasSameEndpoint(as: input) }
    }

    private var canSave: Bool {
        if savedNode != nil { return edit.assignTo != nil }
        return automatic ? selection != nil : !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var submitTitle: String {
        guard edit.assignTo != nil else { return "保存" }
        return savedNode == nil ? "保存并选用" : "选用"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(edit.original == nil ? "添加节点" : "编辑节点").font(.title2.bold())
                Spacer()
                Picker("添加方式", selection: $automatic) {
                    Text("自动发现").tag(true)
                    Text("手动填写").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 200)
            }
            if automatic {
                EndpointPicker(existing: existing, selection: Binding(get: { selection }, set: select))
            } else {
                manualFields
            }
            HStack(spacing: 14) {
                Text("名称").foregroundStyle(.secondary)
                if let savedNode {
                    Text(savedNode.name).lineLimit(1).help(savedNode.name)
                    Spacer()
                    Text("已添加").font(.caption).foregroundStyle(.secondary)
                } else {
                    TextField("可选，默认使用协议和地址", text: $name)
                        .onChange(of: name) { error = nil }
                }
            }.controlSize(.large).frame(minHeight: 28)
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(submitTitle, action: submit)
                    .keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .padding(22).frame(width: 584)
        .onChange(of: automatic) {
            selection = nil
            error = nil
        }
    }

    private func select(_ value: EndpointSelection?) {
        selection = value
        error = nil
        guard let value else { return }
        address = value.endpoint.address
        kind = value.kind
        guard name.isEmpty || name == suggestedName else { return }
        let title = value.endpoint.name
        let taken = existing.contains { $0.id != edit.original?.id && $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame }
        let suffix = taken ? " · \(kind.title) \(value.endpoint.port)" : ""
        suggestedName = String(title.prefix(60 - suffix.count)) + suffix
        name = suggestedName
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
            let node = try LaneNode.parse(address, defaultKind: kind, name: savedNode?.name ?? name,
                                          id: edit.original?.id ?? edit.id)
            try save(node)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
