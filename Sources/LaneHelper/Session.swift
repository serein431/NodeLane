import Darwin
import Foundation
import LaneCore

// Every session mutation, including recovery and teardown, runs on the helper's
// serial queue. A replacement can start only after the previous process exits.
final class Session {
    private let installation: Installation
    private let queue: DispatchQueue
    private var process: Process?
    private var executable: URL?
    private var timer: DispatchSourceTimer?
    private var plan: LanePlan?
    private var monitor: NetworkRecovery?
    private var attempts: [TimeInterval] = []
    private var interface = ""
    private(set) var status = ServiceStatus()

    init(installation: Installation, queue: DispatchQueue) {
        self.installation = installation
        self.queue = queue
    }

    func start(_ data: Data) throws {
        guard data.count <= LaneService.maxPlanBytes,
              let requested = try? JSONDecoder().decode(LanePlan.self, from: data) else {
            throw PlanError("无法读取应用分流配置。")
        }
        try requested.check()
        guard !requested.activeRules.isEmpty else { throw PlanError("请先为应用选择节点。") }
        if plan == requested, process?.isRunning == true { return }
        guard process == nil && timer == nil else { throw PlanError("请先停止正在运行的分流。") }
        for rule in requested.activeRules {
            var info = stat()
            let path = rule.path
            guard path != installation.app.path, !path.hasPrefix(installation.app.path + "/"),
                  lstat(path, &info) == 0,
                  (path.lowercased().hasSuffix(".app") && info.st_mode & S_IFMT == S_IFDIR) ||
                  (info.st_mode & S_IFMT == S_IFREG && info.st_mode & 0o111 != 0) else {
                throw PlanError("找不到可用的 \(rule.name)，请重新选择程序。")
            }
        }
        status = ServiceStatus(phase: .starting)
        do {
            let interface = "utun\(Int.random(in: 1024...32767))"
            let before = try Routing.snapshot(interface: interface)
            let config = try Routing.configuration(plan: requested, interface: interface, snapshot: before)
            self.interface = interface
            executable = try installation.stageCore()
            plan = requested
            try launch(config)
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(250))
            source.setEventHandler { [weak self] in self?.checkNetwork() }
            timer = source
            source.resume()
        } catch {
            fail(error.localizedDescription)
            throw error
        }
    }

    private func launch(_ config: Data) throws {
        guard process == nil, let executable else { throw PlanError("分流内核尚未就绪。") }
        let folder = executable.deletingLastPathComponent()
        let settings = folder.appendingPathComponent("plan.json")
        try config.write(to: settings, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: settings) }
        let input = try FileHandle(forReadingFrom: settings)
        defer { try? input.close() }
        let task = Process()
        task.executableURL = executable
        task.currentDirectoryURL = folder
        task.environment = ["PATH": "/usr/bin:/usr/sbin:/bin:/sbin", "HOME": folder.path]
        task.arguments = ["run", "-c", "stdin"]
        task.standardInput = input
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        process = task
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        while task.isRunning, ProcessInfo.processInfo.systemUptime < deadline {
            if let snapshot = try? Routing.snapshot(interface: interface) {
                if let conflict = snapshot.conflict { throw PlanError(conflict) }
                if snapshot.tunnelReady, task.isRunning {
                    monitor = NetworkRecovery(baseline: snapshot)
                    status = ServiceStatus(phase: .running, since: Date())
                    return
                }
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        throw PlanError(task.isRunning ? "等待网络接口就绪超时。" : "内核启动失败，请检查其他代理或 VPN 是否正在占用网络。")
    }

    private func checkNetwork() {
        guard let plan, var recovery = monitor else { return }
        let snapshot = try? Routing.snapshot(interface: interface)
        let decision = recovery.observe(snapshot, coreAlive: process?.isRunning == true)
        monitor = recovery
        switch decision {
        case .healthy:
            status = ServiceStatus(phase: .running, since: status.since)
        case .wait:
            status = ServiceStatus(phase: .recovering, message: "正在等待网络稳定。", since: status.since)
        case .stop(let message): fail(message)
        case .restart:
            let now = ProcessInfo.processInfo.systemUptime
            attempts.removeAll { now - $0 >= 120 }
            guard attempts.count < 3 else { fail("网络持续异常，已暂停自动重连。请检查网络后重新开启。"); return }
            guard now - (attempts.last ?? -.infinity) >= 5 else { return }
            attempts.append(now)
            status = ServiceStatus(phase: .recovering, message: "正在恢复分流连接。", since: status.since)
            do {
                try terminate()
                let before = try Routing.snapshot(interface: interface)
                if let conflict = before.conflict { fail(conflict); return }
                let config = try Routing.configuration(plan: plan, interface: interface, snapshot: before)
                try launch(config)
            } catch {
                do { try terminate() } catch { fail(error.localizedDescription); return }
                status.message = "正在重试。\(error.localizedDescription)"
            }
        }
    }

    private func terminate() throws {
        guard let task = process else { return }
        if task.isRunning { task.terminate() }
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while task.isRunning, ProcessInfo.processInfo.systemUptime < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if task.isRunning {
            guard kill(task.processIdentifier, SIGKILL) == 0 || errno == ESRCH else {
                throw PlanError("停止内核失败，请重试。")
            }
        }
        task.waitUntilExit()
        process = nil
    }

    func stop() throws {
        timer?.cancel()
        timer = nil
        status = ServiceStatus(phase: .stopping)
        try terminate()
        monitor = nil
        plan = nil
        attempts.removeAll()
        if let executable { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        executable = nil
        status = ServiceStatus()
    }

    private func fail(_ message: String) {
        do {
            try stop()
            status = ServiceStatus(phase: .failed, message: message)
        } catch {
            status = ServiceStatus(phase: .stopping, message: error.localizedDescription)
        }
    }
}
