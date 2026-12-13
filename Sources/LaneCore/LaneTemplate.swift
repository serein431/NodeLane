import Darwin
import Foundation

public struct LaneTemplate: Codable, Sendable {
    private static let byteLimit = 128 * 1024
    private let rules: [Entry]
    public let slots: [String]
    public var applicationNames: [String] { rules.map(\.application) }

    public init(plan: LanePlan) throws {
        try plan.check()
        var names: [UUID: String] = [:]
        let entries = plan.rules.map { rule in
            let slot = rule.nodeID.map { id -> String in
                if let name = names[id] { return name }
                let name = "节点 \(names.count + 1)"
                names[id] = name
                return name
            }
            return Entry(application: (rule.path as NSString).lastPathComponent, slot: slot)
        }
        try self.init(entries: entries)
    }

    private init(entries: [Entry]) throws {
        guard (1...256).contains(entries.count) else { throw PlanError("模板应包含 1 到 256 个应用。") }
        var used = Set<String>()
        var slots: [String] = []
        for entry in entries {
            let name = entry.application
            guard !name.isEmpty, name.utf8.count <= 255, name.utf8.first != 46,
                  name == name.trimmingCharacters(in: .whitespacesAndNewlines),
                  name.rangeOfCharacter(from: .controlCharacters) == nil,
                  name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:%")) == nil else {
                throw PlanError("模板只接受应用或命令的文件名。")
            }
            guard used.insert(name.lowercased()).inserted else { throw PlanError("模板中有重名程序，\(name) 只能添加一次。") }
            if let slot = entry.slot, !slots.contains(slot) {
                guard slots.count < 128, slot == "节点 \(slots.count + 1)" else {
                    throw PlanError("模板的节点占位符应从 1 开始依次编号。")
                }
                slots.append(slot)
            }
        }
        self.rules = entries
        self.slots = slots
    }

    public static func read(from url: URL) throws -> LaneTemplate {
        guard url.isFileURL, url.host?.isEmpty != false else { throw PlanError("请从本机选择模板文件。") }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw PlanError("无法打开模板文件。") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (1...byteLimit).contains(Int(info.st_size)),
              let data = try file.read(upToCount: byteLimit + 1), data.count <= byteLimit else {
            throw PlanError("请选择大小在 128 KB 以内的非空模板文件。")
        }
        do {
            return try JSONDecoder().decode(Self.self, from: data)
        } catch is DecodingError {
            throw PlanError("无法识别模板，请检查 JSON 格式和必填字段。")
        }
    }

    public func write(to url: URL) throws {
        guard url.isFileURL, url.host?.isEmpty != false else { throw PlanError("请选择本机文件位置。") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.byteLimit else { throw PlanError("模板过大，请减少应用数量。") }
        try data.write(to: url, options: .atomic)
    }

    public func resolve(using plan: LanePlan, assignments: [String: UUID]) throws -> LanePlan {
        try plan.check()
        let nodeIDs = Set(plan.nodes.map(\.id))
        guard Set(assignments.keys) == Set(slots), assignments.values.allSatisfy(nodeIDs.contains) else {
            throw PlanError("请为模板里的每个节点选择一个本机节点。")
        }
        let byName = Dictionary(grouping: plan.rules) { ($0.path as NSString).lastPathComponent.lowercased() }
        var result = LanePlan(nodes: plan.nodes)
        var missing: [String] = []
        for entry in rules {
            let name = entry.application
            let matches = byName[name.lowercased()] ?? []
            guard matches.count <= 1 else { throw PlanError("本机已保存多个 \(name)，请先处理重名程序。") }
            let path: String
            if let saved = matches.first, FileManager.default.fileExists(atPath: saved.path) {
                path = saved.path
            } else if let installed = try Self.installedBundle(name) {
                path = installed
            } else {
                missing.append(name)
                continue
            }
            let display = name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
            let node = entry.slot.flatMap { assignments[$0] }
            result.rules.append(LaneRule(name: String(display.prefix(60)), path: path, nodeID: node))
        }
        guard missing.isEmpty else { throw PlanError("请先在本机添加以下程序，再导入模板。\n" + missing.joined(separator: "、")) }
        try result.check()
        return result
    }

    private static func installedBundle(_ name: String) throws -> String? {
        guard name.lowercased().hasSuffix(".app") else { return nil }
        var found: String?
        for folder in ["/Applications", "/System/Applications"] {
            let root = URL(filePath: folder, directoryHint: .isDirectory)
            let candidate = root.appending(component: name, directoryHint: .isDirectory)
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &directory), directory.boolValue,
                  candidate.resolvingSymlinksInPath().deletingLastPathComponent().path == root.resolvingSymlinksInPath().path else { continue }
            guard found == nil else { throw PlanError("找到多个 \(name)，请先在本机添加需要的程序。") }
            found = candidate.path
        }
        return found
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Field.self)
        guard Set(fields.allKeys) == [.version, .rules], try fields.decode(Int.self, forKey: .version) == 1 else {
            throw PlanError("模板版本或字段不受支持。")
        }
        var list = try fields.nestedUnkeyedContainer(forKey: .rules)
        var entries: [Entry] = []
        while !list.isAtEnd {
            guard entries.count < 256 else { throw PlanError("模板最多支持 256 个应用。") }
            let item = try list.nestedContainer(keyedBy: Field.self)
            guard Set(item.allKeys) == [.application, .slot] else { throw PlanError("模板中的应用字段无效。") }
            let name = try item.decode(String.self, forKey: .application)
            let slot = try item.decodeIfPresent(String.self, forKey: .slot)
            entries.append(Entry(application: name, slot: slot))
        }
        try self.init(entries: entries)
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: Field.self)
        try fields.encode(1, forKey: .version)
        var list = fields.nestedUnkeyedContainer(forKey: .rules)
        for entry in rules {
            var item = list.nestedContainer(keyedBy: Field.self)
            try item.encode(entry.application, forKey: .application)
            try item.encode(entry.slot, forKey: .slot)
        }
    }

    private struct Entry: Sendable {
        let application: String
        let slot: String?
    }

    // Dynamic coding keys keep unknown fields visible to the schema checks above.
    private struct Field: CodingKey, Hashable, Sendable {
        let stringValue: String
        var intValue: Int? { nil }
        init?(intValue: Int) { return nil }
        init(stringValue: String) { self.stringValue = stringValue }
        static let version = Field(stringValue: "version")
        static let rules = Field(stringValue: "rules")
        static let application = Field(stringValue: "application")
        static let slot = Field(stringValue: "slot")
    }
}
