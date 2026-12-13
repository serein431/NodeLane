import Darwin
import Foundation
import LaneCore

private final class Control: NSObject, LaneControl {
    let queue = DispatchQueue(label: "com.serein431.nodelane.session")
    private let session: Session
    private var closed = false

    init(_ installation: Installation) {
        session = Session(installation: installation, queue: queue)
    }

    private func perform(_ reply: @escaping (Data?, String?) -> Void, _ block: @escaping (Session) throws -> Void) {
        queue.async { [self] in
            guard !closed else { reply(nil, "分流会话已关闭。"); return }
            do {
                try block(session)
                reply(try JSONEncoder().encode(session.status), nil)
            } catch { reply(nil, error.localizedDescription) }
        }
    }

    func start(_ plan: Data, reply: @escaping (Data?, String?) -> Void) {
        perform(reply) { try $0.start(plan) }
    }

    func stop(reply: @escaping (Data?, String?) -> Void) {
        perform(reply) { try $0.stop() }
    }

    func status(reply: @escaping (Data?, String?) -> Void) {
        perform(reply) { _ in }
    }

    func close() {
        queue.async { [self] in
            closed = true
            try? session.stop()
            exit(EXIT_SUCCESS)
        }
    }
}

private final class Listener: NSObject, NSXPCListenerDelegate {
    let installation: Installation
    let control: Control
    private let lock = NSLock()
    private var claimed = false

    init(_ installation: Installation) {
        self.installation = installation
        control = Control(installation)
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard installation.accepts(connection) else { return false }
        return lock.withLock {
            guard !claimed else { return false }
            claimed = true
            connection.setCodeSigningRequirement(installation.clientRequirement)
            connection.exportedInterface = NSXPCInterface(with: LaneControl.self)
            connection.exportedObject = control
            connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
            connection.invalidationHandler = { [control] in control.close() }
            connection.resume()
            return true
        }
    }
}

do {
    let delegate = try Listener(Installation())
    let listener = NSXPCListener(machServiceName: LaneService.label)
    listener.delegate = delegate
    signal(SIGTERM, SIG_IGN)
    let termination = DispatchSource.makeSignalSource(signal: SIGTERM)
    termination.setEventHandler { delegate.control.close() }
    termination.resume()
    listener.resume()
    withExtendedLifetime((listener, delegate, termination)) { dispatchMain() }
} catch {
    NSLog("%@", error.localizedDescription)
    exit(EXIT_FAILURE)
}
