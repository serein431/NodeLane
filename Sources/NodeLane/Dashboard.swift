import AppKit
import Combine
import LaneCore
import LaneDiscovery
import ServiceManagement

struct LaneEvent: Identifiable, Codable {
    let id: UUID
    let date: Date
    let message: String
    let failed: Bool
}

@MainActor
final class Dashboard: ObservableObject {
    static let shared = Dashboard()
    let store = PlanStore()
    private let service = LaneService()
    @Published var page: Page = .apps
    @Published var edit: NodeEdit?
    @Published var library = LaneLibrary()
    var plan: LanePlan { library.plan }
    @Published var profileEdit: ProfileEdit?
    @Published var loadError: String?
    @Published var notice: String?
    @Published private(set) var busy = false
    @Published private(set) var status = ServiceStatus()
    @Published private(set) var events: [LaneEvent] = []
    @Published private var applied: LaunchRequest?
    @Published private var unreachable = false
    private var watcher: Task<Void, Never>?
    private var generation = 0
    private var serviceNotice: String?
    private var quitting = false
    private let historyKey = "recentServiceEvents"

    private init() {
        if let data = UserDefaults.standard.data(forKey: historyKey),
           let saved = try? JSONDecoder().decode([LaneEvent].self, from: data) { events = saved }
        load()
    }

    func load() {
        do {
            library = try store.loadLibrary()
            loadError = nil
        } catch { loadError = "读取配置失败。\(error.localizedDescription)" }
    }

    func observe() {
        guard watcher == nil else { return }
        watcher = Task {
            while !Task.isCancelled {
                if !busy { await refresh() }
                try? await Task.sleep(for: .seconds(connected || unreachable || needsApproval ? 3 : 12))
            }
        }
    }

    var connected: Bool { [.running, .recovering, .starting, .stopping].contains(status.phase) }
    var needsShutdown: Bool { busy || connected || (unreachable && applied != nil) }
    var needsApproval: Bool { status.phase == .requiresApproval }
    var locked: Bool { busy || loadError != nil || quitting }
    var pendingChanges: [LanePlan.RouteChange] {
        guard connected, let applied else { return [] }
        return plan.routeChanges(from: applied.plan)
    }
    var hasChanges: Bool { !pendingChanges.isEmpty }
    var applyTitle: String { plan.activeRules.isEmpty ? "停止分流" : "应用更改" }
    var needsAttention: Bool { unreachable || needsApproval || status.phase == .failed || status.phase == .recovering }
    var canToggle: Bool { !busy && !quitting && (connected || (!locked && !plan.activeRules.isEmpty)) }
    var statusTitle: String {
        if busy { return "正在更新连接" }
        if unreachable { return "助手无响应" }
        switch status.phase {
        case .running: return "分流已开启"
        case .starting: return "正在连接"
        case .stopping: return "正在停止"
        case .stopped: return "分流已关闭"
        case .recovering: return "正在恢复网络"
        case .requiresApproval: return "等待系统授权"
        case .failed: return "连接中断"
        }
    }

    var statusDetail: String {
        let current = connected ? (applied?.plan ?? plan) : plan
        let routes = current.activeRules
        if current.rules.isEmpty { return "请先添加应用" }
        if routes.isEmpty { return "请为应用选择节点" }
        return "\(routes.count) 个应用 · \(Set(routes.compactMap(\.nodeID)).count) 个节点"
    }

    func openApproval() { SMAppService.openSystemSettingsLoginItems() }
    func refreshStatus() {
        guard !busy, !quitting else { return }
        Task { await refresh() }
    }
    func addApps() { page = .apps; chooseApplications() }
    func addNode() { page = .nodes; edit = NodeEdit() }
    func clearEvents() { events = []; UserDefaults.standard.removeObject(forKey: historyKey) }

    private func record(_ text: String, failed: Bool = false) {
        events.insert(LaneEvent(id: UUID(), date: Date(), message: text, failed: failed), at: 0)
        events = Array(events.prefix(100))
        if let data = try? JSONEncoder().encode(events) { UserDefaults.standard.set(data, forKey: historyKey) }
    }

    private func accept(_ next: ServiceStatus) {
        let regained = unreachable
        guard status != next || regained else { return }
        unreachable = false
        if regained && notice == serviceNotice { notice = nil }
        serviceNotice = nil
        let previous = status
        status = next
        if next.phase == .stopped || next.phase == .failed { applied = nil }
        if regained || previous.phase != next.phase || previous.message != next.message {
            let detail = next.message ?? statusTitle
            if events.first?.message != detail { record(detail, failed: next.phase == .failed) }
            if next.phase == .failed || next.phase == .requiresApproval { notice = detail }
            if (previous.phase == .requiresApproval || previous.phase == .failed), previous.phase != next.phase,
               notice == previous.message { notice = nil }
        }
    }

    private func refresh() async {
        let revision = generation
        do {
            let next = try await service.status()
            guard generation == revision else { return }
            accept(next)
        } catch {
            guard generation == revision, !unreachable else { return }
            unreachable = true
            serviceNotice = error.localizedDescription
            notice = error.localizedDescription
            record(error.localizedDescription, failed: true)
        }
    }

    func toggle() {
        guard canToggle else { return }
        run(connected ? nil : plan)
    }

    func apply() {
        guard !locked, hasChanges else { return }
        run(plan.activeRules.isEmpty ? nil : plan)
    }

    private func run(_ target: LanePlan?) {
        if let target, let missing = target.activeRules.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) {
            page = .apps
            notice = "找不到 \(missing.name)，请重新选择程序。"
            return
        }
        generation += 1
        let revision = generation
        let previous = applied
        let switching = connected && target != nil
        busy = true
        notice = nil
        Task {
            defer { if generation == revision { busy = false } }
            do {
                var prepared: LaunchRequest?
                if let target { prepared = try await EndpointDiscovery.prepare(target) }
                guard generation == revision else { return }
                if switching || target == nil { try await service.stop() }
                guard generation == revision else { return }
                if let prepared {
                    do {
                        try await service.start(prepared)
                        applied = prepared
                    } catch {
                        guard generation == revision else { return }
                        if switching, let previous {
                            do {
                                try await service.start(previous)
                                applied = previous
                            } catch {
                                throw PlanError("新配置启动失败，恢复之前连接时出错。\(error.localizedDescription)")
                            }
                            throw PlanError("新配置未生效，已恢复之前的分流。\(error.localizedDescription)")
                        }
                        throw error
                    }
                } else { applied = nil }
            } catch {
                guard generation == revision else { return }
                notice = error.localizedDescription
                record(error.localizedDescription, failed: true)
            }
            guard generation == revision else { return }
            busy = false
            await refresh()
        }
    }

    func shutdown() async -> Bool {
        quitting = true
        generation += 1
        watcher?.cancel()
        watcher = nil
        do {
            try await service.stop()
            return true
        } catch {
            let message = "停止分流失败。\(error.localizedDescription)"
            notice = message
            record(message, failed: true)
            busy = false
            quitting = false
            observe()
            return false
        }
    }
}
