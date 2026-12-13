import AppKit
import LaneCore
import UniformTypeIdentifiers

@MainActor
extension Dashboard {
    func commit(_ change: (inout LanePlan) throws -> Void) throws {
        guard loadError == nil else { throw PlanError("请先恢复应用配置。") }
        var copy = plan
        try change(&copy)
        try changeLibrary { try $0.replaceCurrent(with: copy) }
    }

    func changeLibrary(_ change: (inout LaneLibrary) throws -> Void) throws {
        guard !locked else { throw PlanError("请等待当前操作完成。") }
        var copy = library
        try change(&copy)
        try store.save(copy)
        library = copy
        notice = nil
    }

    func selectProfile(_ id: UUID) {
        do {
            try changeLibrary { try $0.select(id) }
            page = .apps
        } catch { notice = error.localizedDescription }
    }

    func update(_ change: (inout LanePlan) throws -> Void) {
        do { try commit(change) } catch { notice = error.localizedDescription }
    }

    func chooseApplications(replacing id: UUID? = nil) {
        let panel = NSOpenPanel()
        panel.title = id == nil ? "添加应用" : "重新选择程序"
        panel.prompt = id == nil ? "添加" : "选用"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = id == nil
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.applicationBundle, .executable, .unixExecutable]
        guard panel.runModal() == .OK else { return }
        addApplications(panel.urls, replacing: id)
    }

    func addApplications(_ urls: [URL], replacing id: UUID? = nil) {
        update { plan in
            var inserted = false
            for url in urls {
                guard url.isFileURL else { throw PlanError("请选择本机应用。") }
                let link = url.standardizedFileURL.resolvingSymlinksInPath()
                let bundle = link.pathExtension.lowercased() == "app"
                let executable = bundle ? Bundle(url: link)?.executableURL : link
                guard let executable, executable != Bundle.main.executableURL,
                      (try? executable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      FileManager.default.isExecutableFile(atPath: executable.path) else {
                    throw PlanError("无法使用 \(link.lastPathComponent)，请选择应用或可执行文件。")
                }
                let path = link.path
                if plan.rules.contains(where: { $0.id != id && $0.path == path }) { continue }
                let name = bundle ? link.deletingPathExtension().lastPathComponent : link.lastPathComponent
                if let id, let i = plan.rules.firstIndex(where: { $0.id == id }) {
                    plan.rules[i].path = path
                    plan.rules[i].name = name
                } else {
                    plan.rules.append(LaneRule(name: name, path: path))
                }
                inserted = true
            }
            if !inserted { throw PlanError("所选应用已在列表中。") }
        }
    }

    func assign(_ rule: LaneRule, to node: LaneNode?) {
        guard rule.nodeID != node?.id else { return }
        update { plan in
            guard let index = plan.rules.firstIndex(where: { $0.id == rule.id }) else { return }
            plan.rules[index].nodeID = node?.id
        }
    }

    func saveNode(_ node: LaneNode, assignTo ruleID: UUID? = nil) throws {
        try commit { plan in
            if let ruleID, !plan.rules.contains(where: { $0.id == ruleID }) {
                throw PlanError("当前方案中的应用已变化，请重新选择应用。")
            }
            if !plan.nodes.contains(where: { $0.id == node.id }),
               let existing = plan.nodes.first(where: { $0.hasSameEndpoint(as: node) }) {
                guard let ruleID, let index = plan.rules.firstIndex(where: { $0.id == ruleID }) else {
                    throw PlanError("这个入口已保存为“\(existing.name)”。")
                }
                plan.rules[index].nodeID = existing.id
                return
            }
            guard !plan.nodes.contains(where: { $0.id != node.id && $0.name.localizedCaseInsensitiveCompare(node.name) == .orderedSame }) else {
                throw PlanError("已有同名节点，请换一个名称。")
            }
            if let i = plan.nodes.firstIndex(where: { $0.id == node.id }) {
                plan.nodes[i] = node
            } else {
                plan.nodes.append(node)
            }
            if let ruleID, let i = plan.rules.firstIndex(where: { $0.id == ruleID }) {
                plan.rules[i].nodeID = node.id
            }
        }
    }

    func removeNode(_ id: UUID) throws {
        try commit { plan in
            plan.nodes.removeAll { $0.id == id }
            for index in plan.rules.indices where plan.rules[index].nodeID == id { plan.rules[index].nodeID = nil }
        }
    }
}
