import Foundation
import Security
import ServiceManagement

public enum ServicePhase: String, Codable, Sendable {
    case stopped, starting, running, recovering, stopping, requiresApproval, failed
}

public struct ServiceStatus: Codable, Equatable, Sendable {
    public var phase: ServicePhase
    public var message: String?
    public var since: Date?

    public init(phase: ServicePhase = .stopped, message: String? = nil, since: Date? = nil) {
        self.phase = phase
        self.message = message
        self.since = since
    }
}

@objc(NodeLaneControl) public protocol LaneControl {
    func start(_ plan: Data, reply: @escaping (Data?, String?) -> Void)
    func stop(reply: @escaping (Data?, String?) -> Void)
    func status(reply: @escaping (Data?, String?) -> Void)
}

public actor LaneService {
    public static let label = "com.serein431.nodelane.helper"
    private let service = SMAppService.daemon(plistName: label + ".plist")
    private var connection: NSXPCConnection?
    private var revision: UInt64 = 0

    public init() {}

    public func authorize() async throws {
        if service.status == .notRegistered || service.status == .notFound {
            do { try service.register() }
            catch {
                guard service.status == .requiresApproval || service.status == .enabled else {
                    throw PlanError("无法注册后台助手。请将 NodeLane 放进“应用程序”后重试。\(error.localizedDescription)")
                }
            }
        }
        switch service.status {
        case .enabled: return
        case .requiresApproval:
            SMAppService.openSystemSettingsLoginItems()
            throw PlanError(Self.approvalMessage)
        default: throw PlanError("后台助手未就绪，请在“应用程序”中重新打开 NodeLane。")
        }
    }

    public func start(_ plan: LanePlan) async throws {
        try await start(LaunchRequest(plan: plan))
    }

    public func start(_ request: LaunchRequest) async throws {
        let plan = request.plan
        _ = try request.outbounds()
        guard !plan.activeRules.isEmpty else { throw PlanError("请先为应用选择节点。") }
        revision &+= 1
        let current = revision
        try await authorize()
        guard current == revision else { throw CancellationError() }
        let data = try JSONEncoder().encode(request)
        guard data.count <= Self.maxPlanBytes else { throw PlanError("分流规则过大，请减少应用数量。") }
        _ = try await self.request { $0.start(data, reply: $1) }
    }

    public func stop() async throws {
        revision &+= 1
        guard connection != nil || service.status == .enabled else { return }
        _ = try await request { $0.stop(reply: $1) }
    }

    public func status() async throws -> ServiceStatus {
        if connection == nil {
            switch service.status {
            case .enabled: break
            case .requiresApproval: return ServiceStatus(phase: .requiresApproval, message: Self.approvalMessage)
            default: return ServiceStatus()
            }
        }
        return try await request { $0.status(reply: $1) }
    }

    public static let maxPlanBytes = 1_048_576
    private static let approvalMessage = "请在系统设置的“登录项与扩展”中允许 NodeLane 后台运行，再开启分流。"

    private func channel() throws -> NSXPCConnection {
        if let connection { return connection }
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/LaneHelper")
        let requirement = try LaneIdentity.requirement(at: helper, identifier: Self.label)
        let link = NSXPCConnection(machServiceName: Self.label, options: .privileged)
        link.remoteObjectInterface = NSXPCInterface(with: LaneControl.self)
        link.setCodeSigningRequirement(requirement)
        link.invalidationHandler = { [weak self, weak link] in
            guard let link else { return }
            Task { await self?.forget(link) }
        }
        link.interruptionHandler = { [weak link] in link?.invalidate() }
        link.resume()
        connection = link
        return link
    }

    private func forget(_ link: NSXPCConnection) {
        if connection === link { connection = nil }
    }

    private func request(_ send: (LaneControl, @escaping (Data?, String?) -> Void) -> Void) async throws -> ServiceStatus {
        let link = try channel()
        return try await withCheckedThrowingContinuation { continuation in
            let reply = PendingReply(continuation)
            let object = link.remoteObjectProxyWithErrorHandler { _ in
                reply.finish(nil, "无法连接后台助手，请检查系统授权并重新打开 NodeLane。")
                link.invalidate()
            }
            guard let control = object as? LaneControl else {
                reply.finish(nil, "无法打开后台助手连接。")
                return
            }
            send(control, reply.finish)
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
                reply.finish(nil, "后台助手响应超时，请检查连接状态。")
            }
        }
    }
}

// XPC interruption, timeout and the remote reply can race.
private final class PendingReply: @unchecked Sendable {
    private let lock = NSLock()
    private var completion: CheckedContinuation<ServiceStatus, Error>?

    init(_ completion: CheckedContinuation<ServiceStatus, Error>) { self.completion = completion }

    func finish(_ data: Data?, _ message: String?) {
        let continuation = lock.withLock {
            defer { completion = nil }
            return completion
        }
        guard let continuation else { return }
        if let message { continuation.resume(throwing: PlanError(message)) }
        else if let data, let status = try? JSONDecoder().decode(ServiceStatus.self, from: data) {
            continuation.resume(returning: status)
        } else { continuation.resume(throwing: PlanError("后台助手返回的状态无效。")) }
    }
}

public enum LaneIdentity {
    public static let appID = "com.serein431.nodelane"

    // Ad-hoc signatures do not have a team identity. Match the exact signed code
    // in this installation, using the kernel's per-message XPC code requirement.
    public static func requirement(at url: URL, identifier: String) throws -> String {
        var code: SecStaticCode?
        let failure = PlanError("NodeLane 组件签名校验失败，请重新安装应用。")
        guard url.resolvingSymlinksInPath().path == url.path,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess else {
            throw failure
        }
        var values: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &values) == errSecSuccess,
              let info = values as? [String: Any], info[kSecCodeInfoIdentifier as String] as? String == identifier,
              let hash = info[kSecCodeInfoUnique as String] as? Data, hash.count == 20 else { throw failure }
        return "cdhash H\"" + hash.map { String(format: "%02x", $0) }.joined() + "\""
    }
}
