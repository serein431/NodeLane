import SwiftUI
import LaneCore

struct NodeEdit: Identifiable {
    let id = UUID()
    var original: LaneNode?
    var assignTo: UUID?
}

struct NodeEditor: View {
    let edit: NodeEdit
    let save: (LaneNode) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var address: String
    @State private var kind: ProxyKind
    @State private var detected = SystemProxy.current()
    @State private var error: String?
    @FocusState private var focused: Bool

    init(edit: NodeEdit, save: @escaping (LaneNode) throws -> Void) {
        self.edit = edit
        self.save = save
        _name = State(initialValue: edit.original?.name ?? "")
        _address = State(initialValue: edit.original?.endpoint ?? "")
        _kind = State(initialValue: edit.original?.kind ?? .socks5)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(edit.original == nil ? "添加节点" : "编辑节点").font(.title2.bold())
                Spacer()
                if !detected.isEmpty {
                    Menu("使用系统代理", systemImage: "desktopcomputer") {
                        ForEach(detected) { node in
                            Button("\(node.kind.title) · \(node.endpoint)") {
                                kind = node.kind
                                address = node.endpoint
                                if name.isEmpty { name = node.name }
                            }
                        }
                    }.fixedSize()
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 14) {
                GridRow {
                    Text("协议").foregroundStyle(.secondary)
                    Picker("协议", selection: $kind) {
                        ForEach(ProxyKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                }
                GridRow {
                    Text("地址").foregroundStyle(.secondary)
                    TextField("主机:端口 或代理链接", text: $address)
                        .focused($focused).textContentType(.URL)
                        .onChange(of: address) { _, value in
                            if let parsed = try? LaneNode.parse(value, defaultKind: kind), value.contains("://") {
                                kind = parsed.kind
                                address = parsed.endpoint
                            }
                            error = nil
                        }
                }
                GridRow {
                    Text("名称").foregroundStyle(.secondary)
                    TextField("可选，默认使用协议和地址", text: $name)
                }
            }.controlSize(.large)
            if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(edit.assignTo == nil ? "保存" : "保存并选用") {
                    do {
                        let node = try LaneNode.parse(address, defaultKind: kind, name: name, id: edit.original?.id ?? UUID())
                        try save(node)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(address.isEmpty)
            }
        }.padding(24).frame(width: 450).onAppear { focused = true }
    }
}
