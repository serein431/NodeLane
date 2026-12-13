import SwiftUI
import LaneCore

enum LaneAccent: String, CaseIterable {
    case teal = "海松", blue = "湖蓝", orange = "琥珀", pink = "石榴", system = "系统"
    var color: Color {
        switch self {
        case .teal: return .lane
        case .blue: return .blue
        case .orange: return .orange
        case .pink: return .pink
        case .system: return Color(nsColor: .controlAccentColor)
        }
    }
}

enum LaneTheme: String, CaseIterable {
    case auto = "跟随系统", light = "浅色", dark = "深色"
    var scheme: ColorScheme? {
        switch self {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct PreferencesView: View {
    @ObservedObject var support = SupportCenter.shared
    @AppStorage("accent") private var accent = LaneAccent.teal
    @AppStorage("theme") private var theme = LaneTheme.auto
    @AppStorage("compact") private var compact = false
    @AppStorage("paths") private var paths = true
    @AppStorage("menuProfiles") private var menuProfiles = true

    var body: some View {
        TabView(selection: $support.tab) {
            general
                .tabItem { Label("通用", systemImage: "gearshape") }.tag(SupportCenter.Tab.general)
            AboutView(support: support)
                .tabItem { Label("关于", systemImage: "info.circle") }.tag(SupportCenter.Tab.about)
        }
        .frame(width: 450, height: 380)
        .tint(accent.color).preferredColorScheme(theme.scheme)
    }

    private var general: some View {
        Form {
            Section("外观") {
                Picker("主题", selection: $theme) {
                    ForEach(LaneTheme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                LabeledContent("强调色") {
                    HStack(spacing: 10) {
                        ForEach(LaneAccent.allCases, id: \.self) { item in
                            Button { accent = item } label: {
                                Circle().fill(item.color).frame(width: 20, height: 20)
                                    .overlay { if item == accent { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                            }.buttonStyle(.plain).help(item.rawValue).accessibilityLabel(item.rawValue)
                                .accessibilityAddTraits(item == accent ? .isSelected : [])
                        }
                    }
                }
            }
            Section("列表与菜单栏") {
                Picker("行距", selection: $compact) {
                    Text("标准").tag(false)
                    Text("紧凑").tag(true)
                }.pickerStyle(.segmented)
                Toggle("显示应用路径", isOn: $paths)
                Toggle("在菜单栏列出分流方案", isOn: $menuProfiles)
            }
            Button("恢复默认外观") { accent = .teal; theme = .auto; compact = false; paths = true; menuProfiles = true }
        }.formStyle(.grouped)
    }
}

struct ProfileEdit: Identifiable {
    enum Mode { case create, duplicate, rename, importing(LaneTemplate) }
    let id = UUID()
    let mode: Mode
    let title: String
    let initialName: String
}

struct ProfilePicker: View {
    @ObservedObject var model: Dashboard
    @State private var deleting = false
    private var current: LaneProfile { model.library.current }

    var body: some View {
        Menu {
            ForEach(model.library.profiles) { profile in
                Button { model.selectProfile(profile.id) } label: {
                    if profile.id == current.id { Label(profile.name, systemImage: "checkmark") }
                    else { Text(profile.name) }
                }
            }
            Divider()
            Button("新建方案…", systemImage: "plus") {
                model.profileEdit = ProfileEdit(mode: .create, title: "新建方案", initialName: "")
            }
            Button("复制当前方案…", systemImage: "doc.on.doc") {
                model.profileEdit = ProfileEdit(mode: .duplicate, title: "复制方案", initialName: current.name + " 副本")
            }
            Button("重命名…", systemImage: "pencil") {
                model.profileEdit = ProfileEdit(mode: .rename, title: "重命名方案", initialName: current.name)
            }
            Divider()
            Button("导入模板…", systemImage: "square.and.arrow.down") { importTemplate() }
            Button("导出分享模板…", systemImage: "square.and.arrow.up") { exportTemplate() }
                .disabled(current.rules.isEmpty)
            Divider()
            Button("删除当前方案…", systemImage: "trash", role: .destructive) { deleting = true }
                .disabled(model.library.profiles.count == 1)
        } label: {
            Label(current.name, systemImage: "square.stack").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }.controlSize(.large).disabled(model.locked).help("切换或管理分流方案")
        .confirmationDialog("删除“\(current.name)”及其应用分配？", isPresented: $deleting) {
            Button("删除方案", role: .destructive) {
                do { try model.changeLibrary { try $0.removeCurrent() } } catch { model.notice = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func exportTemplate() {
        do {
            let template = try LaneTemplate(plan: model.plan)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "NodeLane.json"
            panel.message = "包含应用文件名和节点分配关系。节点使用编号代替。"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try template.write(to: url)
        } catch { model.notice = error.localizedDescription }
    }

    private func importTemplate() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let template = try LaneTemplate.read(from: url)
            if !template.slots.isEmpty && model.plan.nodes.isEmpty { throw PlanError("请先添加一个本机代理节点，再导入此模板。") }
            model.profileEdit = ProfileEdit(mode: .importing(template), title: "导入方案", initialName: "导入的方案")
        } catch { model.notice = error.localizedDescription }
    }
}

struct ProfileEditor: View {
    @ObservedObject var model: Dashboard
    let edit: ProfileEdit
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var assignments: [String: UUID] = [:]
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(edit.title).font(.title2.bold())
            TextField("方案名称", text: $name).controlSize(.large)
            if case let .importing(template) = edit.mode {
                Text(template.applicationNames.joined(separator: "、")).lineLimit(3).foregroundStyle(.secondary)
                ScrollView {
                    ForEach(template.slots, id: \.self) { slot in
                        Picker(slot, selection: Binding(get: { assignments[slot] }, set: { assignments[slot] = $0 })) {
                            Text("选择本机节点").tag(nil as UUID?)
                            ForEach(model.plan.nodes) { node in Text(node.name).tag(Optional(node.id)) }
                        }
                    }
                }.frame(height: min(CGFloat(template.slots.count) * 32, 210))
            }
            if let error { Text(error).foregroundStyle(.red).lineLimit(4).textSelection(.enabled) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 410).onAppear { name = edit.initialName }
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try model.changeLibrary { library in
                switch edit.mode {
                case .create: try library.add(name: title, rules: [])
                case .duplicate: try library.add(name: title, rules: library.current.rules)
                case .rename: library.rename(title)
                case .importing(let template):
                    let plan = try template.resolve(using: library.plan, assignments: assignments)
                    try library.add(name: title, rules: plan.rules)
                }
            }
            model.page = .apps
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
