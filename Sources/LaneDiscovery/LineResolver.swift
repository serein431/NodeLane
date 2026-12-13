import Foundation
import LaneCore

extension EndpointDiscovery {
    public static func validate(_ line: LineReference) async throws {
        let node = LaneNode(name: "线路检查", line: line)
        let plan = LanePlan(rules: [LaneRule(name: "线路检查", path: "/Applications/NodeLane.app", nodeID: node.id)], nodes: [node])
        _ = try await prepare(plan)
    }

    public static func prepare(_ plan: LanePlan) async throws -> LaunchRequest {
        try plan.check()
        let assigned = Set(plan.activeRules.compactMap(\.nodeID))
        let nodes = plan.nodes.filter { assigned.contains($0.id) && $0.line != nil }
        guard !nodes.isEmpty else { return LaunchRequest(plan: plan) }
        let profiles = ClientProfiles(home: FileManager.default.homeDirectoryForCurrentUser).read()
        var routes: [UUID: [Data]] = [:]
        for node in nodes {
            try Task.checkCancellation()
            guard let line = node.line else { continue }
            do { routes[node.id] = try resolve(line, in: profiles) }
            catch let error as PlanError { throw PlanError("“\(node.name)”\(error.message)") }
        }
        let request = LaunchRequest(plan: plan, routes: routes)
        guard try JSONEncoder().encode(request).count <= LaneService.maxPlanBytes else {
            throw PlanError("线路配置过大，请减少同时使用的线路。")
        }
        guard let core = Bundle.main.url(forResource: "sing-box", withExtension: nil) else {
            throw PlanError("找不到分流内核，请从安装好的 NodeLane 打开。")
        }
        try verify(request, core: core)
        return request
    }

    static func resolve(_ reference: LineReference, in profiles: [ClientProfile]) throws -> [Data] {
        guard let profile = profiles.first(where: {
            $0.client.rawValue == reference.client && $0.profileKey == reference.profileKey
        }) else { throw PlanError("的来源配置已变化，请重新选择线路。") }
        var next: String? = reference.name
        var pendingVia = reference.via
        var seen = Set<String>()
        var chain = [Data]()
        while let name = next {
            guard seen.insert(name).inserted, seen.count <= 32, chain.count < 8 else {
                throw PlanError("的前置代理有循环或层数过多。")
            }
            if !chain.isEmpty, let members = profile.config.groups[name] {
                guard let selected = pendingVia ?? profile.selections[name] ?? (members.count == 1 ? members.first : nil),
                      members.contains(selected) else { throw PlanError("需要先在原客户端选择前置代理。") }
                pendingVia = nil
                next = selected
                continue
            }
            guard let definitions = profile.config.definitions[name], definitions.count == 1,
                  let source = definitions.first, !chain.isEmpty || source.kind == reference.kind else {
                throw PlanError("的线路已更名、缺失或重名，请重新选择。")
            }
            let hop = try OutboundAdapter.convert(source.node, native: source.native)
            chain.append(try JSONSerialization.data(withJSONObject: hop, options: .sortedKeys))
            next = source.node[source.native ? "detour" : "dialer-proxy"]?.string
            if next == "" { next = nil }
        }
        guard pendingVia == nil else { throw PlanError("的前置线路已变化，请重新选择。") }
        return chain
    }

    /// Check the exact outbound graph before stopping any working session. No TUN or outbound requests.
    static func verify(_ request: LaunchRequest, core: URL) throws {
        let config: [String: Any] = [
            "outbounds": try request.outbounds(),
            "dns": ["servers": [["tag": "system", "type": "local"]]],
            "route": ["default_domain_resolver": "system"]
        ]
        let data = try JSONSerialization.data(withJSONObject: config)
        let input = try anonymousInput(data, in: FileManager.default.temporaryDirectory)
        defer { try? input.close() }
        let task = Process()
        task.executableURL = core
        task.arguments = ["check", "-c", "stdin"]
        task.standardInput = input
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.environment = ["PATH": "/usr/bin:/usr/sbin:/bin:/sbin"]
        try task.run()
        let timeout = DispatchWorkItem { if task.isRunning { task.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 6, execute: timeout)
        defer { timeout.cancel() }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw PlanError("线路配置未通过内核检查，请检查协议参数或更换线路。") }
    }
}
