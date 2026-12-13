import Foundation
import XCTest
@testable import LaneCore

final class PlanStoreTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var legacy: URL { root.appendingPathComponent("com.nodecloak/application-proxy.json") }
    private var saved: URL { root.appendingPathComponent("com.serein431.nodelane/plan.json") }
    private var apps: URL { root.appendingPathComponent("Applications") }
    private var store: PlanStore { PlanStore(support: root, applications: apps) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testMigrationPreservesBindingsAndMissingPathsOnlyOnFirstLoad() throws {
        try FileManager.default.createDirectory(at: apps.appendingPathComponent("Codex.app"), withIntermediateDirectories: true)
        let data = Data(#"""
        {"version":1,"proxies":[
          {"id":"old","name":"Local","proxy":{"mode":"socks5","host":"127.0.0.1","port":1080,"username":"","credentialRef":null},"hasPassword":false,"preProxyEnabled":false},
          {"id":"other","name":"Office","proxy":{"mode":"http","host":"example.org","port":8080},"hasPassword":false}
        ],"rules":[
          {"app":"codex","executable":"","proxyId":"old","enabled":false},
          {"app":"custom","executable":"/Missing/Editor.app","proxyId":"old","enabled":true},
          {"app":"custom","executable":"/Missing/bin/tool","proxyId":"other","enabled":true}
        ]}
        """#.utf8)
        try data.write(to: legacy)
        let result = try store.load()
        XCTAssertEqual(result.nodes.map(\.kind), [.socks5, .http])
        XCTAssertEqual(result.rules.map(\.name), ["Codex", "Editor", "tool"])
        XCTAssertEqual(result.rules.first?.path, apps.appendingPathComponent("Codex.app").path)
        XCTAssertNil(result.rules.first?.nodeID)
        XCTAssertEqual(result.activeRules.compactMap(\.nodeID), result.nodes.map(\.id))
        XCTAssertEqual(try Data(contentsOf: legacy), data)
        try Data("invalid".utf8).write(to: legacy)
        XCTAssertEqual(try store.load(), result)
        try store.save(LanePlan())
        XCTAssertEqual(try store.load(), LanePlan())
        XCTAssertEqual(try mode(saved.deletingLastPathComponent()), 0o700)
        XCTAssertEqual(try mode(saved), 0o600)
    }

    func testRejectsIncompatibleProxiesAndOrphanedBindings() throws {
        let data = Data(#"""
        {"version":1,"proxies":[
          {"id":"auth","name":"A","proxy":{"mode":"http","host":"localhost","port":80,"credentialRef":"sample"},"hasPassword":false},
          {"id":"pass","name":"B","proxy":{"mode":"socks5","host":"localhost","port":80},"hasPassword":true},
          {"id":"pre","name":"C","proxy":{"mode":"socks5","host":"localhost","port":80,"preProxy":{}},"hasPassword":false},
          {"id":"unknown","name":"D","proxy":{"mode":"custom","host":"localhost","port":80},"hasPassword":false},
          {"id":"user","name":"E","proxy":{"mode":"http","host":"localhost","port":80,"username":"sample"},"hasPassword":false}
        ],"rules":[
          {"app":"custom","executable":"/Applications/One.app","proxyId":"auth","enabled":true},
          {"app":"custom","executable":"/Applications/Two.app","proxyId":"missing","enabled":true}
        ]}
        """#.utf8)
        try data.write(to: legacy)
        XCTAssertEqual(try store.load(), LanePlan())
        XCTAssertFalse(String(decoding: try Data(contentsOf: saved), as: UTF8.self).contains("sample"))
    }

    func testFailedSaveAndCorruptNewFilePreserveExistingData() throws {
        let valid = LanePlan(rules: [LaneRule(name: "App", path: "/Applications/App.app")])
        try store.save(valid)
        XCTAssertThrowsError(try store.save(LanePlan(rules: valid.rules + valid.rules)))
        XCTAssertEqual(try store.load(), valid)
        let malformed = Data("{invalid".utf8)
        try malformed.write(to: saved)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: saved), malformed)
    }

    private func mode(_ url: URL) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
    }
}
