import Foundation
import LaneCore
import Network
import SystemConfiguration
import os

enum SystemProxy {
    static func current() -> [LaneNode] {
        guard let settings = SCDynamicStoreCopyProxies(nil) as? [String: Any] else { return [] }
        // The HTTPS entry in macOS is a CONNECT proxy, not necessarily TLS to the proxy.
        let entries: [(String, ProxyKind)] = [("SOCKS", .socks5), ("HTTP", .http), ("HTTPS", .http)]
        var results: [LaneNode] = []
        for (key, kind) in entries {
            guard (settings[key + "Enable"] as? NSNumber)?.boolValue == true,
                  let host = settings[key + "Proxy"] as? String,
                  let port = settings[key + "Port"] as? Int,
                  !results.contains(where: { $0.host == host && $0.port == port && $0.kind == kind }) else { continue }
            let node = LaneNode(name: "系统代理 · \(kind.title)", host: host, port: port, kind: kind)
            if (try? node.check()) != nil { results.append(node) }
        }
        return results
    }
}

/// Only opens a TCP connection to the chosen endpoint. No request is sent to a test site.
enum PortCheck {
    static func measure(_ node: LaneNode) async throws -> Int {
        try node.check()
        guard let port = NWEndpoint.Port(rawValue: UInt16(node.port)) else { throw PlanError("端口无效。") }
        let connection = NWConnection(host: NWEndpoint.Host(node.host), port: port, using: .tcp)
        let queue = DispatchQueue(label: "com.serein431.nodelane.port-check")
        let started = ContinuousClock.now
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timeout = DispatchSource.makeTimerSource(queue: queue)
                let finished = OSAllocatedUnfairLock(initialState: false)
                @Sendable func finish(_ result: Result<Int, Error>) {
                    let claimed = finished.withLock { done in
                        guard !done else { return false }
                        done = true
                        return true
                    }
                    guard claimed else { return }
                    timeout.cancel()
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(with: result)
                }
                timeout.schedule(deadline: .now() + 4)
                timeout.setEventHandler { finish(.failure(PlanError("端口连接超时。"))) }
                timeout.resume()
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        let elapsed = started.duration(to: .now).components
                        let ms = Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
                        finish(.success(ms))
                    case .failed(let error): finish(.failure(error))
                    case .cancelled: finish(.failure(CancellationError()))
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
        } onCancel: { connection.cancel() }
    }
}
