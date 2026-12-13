import Foundation

public struct LaneProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var rules: [LaneRule]

    public init(name: String, rules: [LaneRule] = []) {
        id = UUID()
        self.name = name
        self.rules = rules
    }
}

public struct LaneLibrary: Codable, Equatable, Sendable {
    public private(set) var selected: UUID
    public private(set) var profiles: [LaneProfile]
    public private(set) var nodes: [LaneNode]

    public init(plan: LanePlan = LanePlan()) {
        let first = LaneProfile(name: "日常", rules: plan.rules)
        profiles = [first]
        selected = first.id
        nodes = plan.nodes
    }

    public var current: LaneProfile { profiles.first { $0.id == selected } ?? profiles[0] }
    public var plan: LanePlan { LanePlan(rules: current.rules, nodes: nodes) }

    public func profilesUsing(_ nodeID: UUID) -> [LaneProfile] {
        profiles.filter { profile in profile.rules.contains { $0.nodeID == nodeID } }
    }

    public mutating func replaceNode(_ id: UUID, with replacement: UUID) throws {
        guard id != replacement, nodes.contains(where: { $0.id == id }), nodes.contains(where: { $0.id == replacement }) else {
            throw PlanError("节点已变化，请重新选择替代节点。")
        }
        for profile in profiles.indices {
            for index in profiles[profile].rules.indices where profiles[profile].rules[index].nodeID == id {
                profiles[profile].rules[index].nodeID = replacement
            }
        }
        nodes.removeAll { $0.id == id }
    }

    public func check() throws {
        guard (1...32).contains(profiles.count), Set(profiles.map(\.id)).count == profiles.count,
              profiles.contains(where: { $0.id == selected }) else { throw PlanError("分流方案数量或标识无效。") }
        var names = Set<String>()
        for profile in profiles {
            let name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...36).contains(name.count), name.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw PlanError("方案名称应为 1 到 36 个字符。")
            }
            guard names.insert(name.lowercased()).inserted else { throw PlanError("已有同名方案。") }
            try LanePlan(rules: profile.rules, nodes: nodes).check()
        }
    }

    public mutating func select(_ id: UUID) throws {
        guard profiles.contains(where: { $0.id == id }) else { throw PlanError("找不到此方案。") }
        selected = id
    }

    public mutating func add(name: String, rules: [LaneRule]) throws {
        guard profiles.count < 32 else { throw PlanError("最多可保存 32 个方案。") }
        let profile = LaneProfile(name: name, rules: rules)
        profiles.append(profile)
        selected = profile.id
    }

    public mutating func rename(_ name: String) {
        if let index = profiles.firstIndex(where: { $0.id == selected }) { profiles[index].name = name }
    }

    public mutating func removeCurrent() throws {
        guard profiles.count > 1 else { throw PlanError("至少保留一个方案。") }
        profiles.removeAll { $0.id == selected }
        selected = profiles[0].id
    }

    public mutating func replaceCurrent(with plan: LanePlan) throws {
        try plan.check()
        guard let index = profiles.firstIndex(where: { $0.id == selected }) else { throw PlanError("找不到当前方案。") }
        let removed = Set(nodes.map(\.id)).subtracting(plan.nodes.map(\.id))
        for nodeID in removed {
            if let profile = profilesUsing(nodeID).first(where: { $0.id != selected }) {
                throw PlanError("“\(profile.name)”仍在使用这个节点，请先在该方案中更换节点。")
            }
        }
        profiles[index].rules = plan.rules
        nodes = plan.nodes
    }
}
