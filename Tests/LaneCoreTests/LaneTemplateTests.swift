import Foundation
import XCTest
@testable import LaneCore

final class LaneTemplateTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var file: URL { root.appendingPathComponent("template.json") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    func testRoundTripUsesOnlyBasenamesAndLocalAssignments() throws {
        let first = LaneNode(name: "Private", host: "private.example", port: 3128, kind: .http)
        let second = LaneNode(name: "Secret", host: "localhost", port: 7890, kind: .socks5)
        let names = ["Editor.app", "browser", "cli", "Music.app"]
        let ids: [UUID?] = [second.id, first.id, second.id, nil]
        let source = LanePlan(rules: zip(names, ids).map { name, id in
            LaneRule(name: "Personal Alias", path: "/Users/user-private/Documents/\(name)", nodeID: id)
        }, nodes: [first, second])
        try LaneTemplate(plan: source).write(to: file)
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        for value in ["Private", "Secret", "private.example", "localhost", "3128", "7890", "user-private", "Personal Alias", first.id.uuidString, second.id.uuidString, "/"] {
            XCTAssertFalse(text.contains(value))
        }
        let template = try LaneTemplate.read(from: file)
        XCTAssertEqual(template.slots, ["节点 1", "节点 2"])
        XCTAssertEqual(template.applicationNames, names)

        let local = LaneNode(name: "Local", host: "localhost", port: 8001, kind: .http)
        let other = LaneNode(name: "Other", host: "localhost", port: 8002, kind: .http)
        let rules = try names.map { name in
            let path = root.appendingPathComponent(name)
            try Data().write(to: path)
            return LaneRule(name: "Local alias", path: path.path)
        }
        let existing = LanePlan(rules: rules, nodes: [local, other])
        let resolved = try template.resolve(using: existing, assignments: ["节点 1": local.id, "节点 2": other.id])
        XCTAssertEqual(resolved.nodes, existing.nodes)
        XCTAssertEqual(resolved.rules.map(\.path), rules.map(\.path))
        XCTAssertEqual(resolved.rules.map(\.nodeID), [local.id, other.id, local.id, nil])
        XCTAssertEqual(resolved.activeRules.count, 3)
        XCTAssertEqual(existing.activeRules.count, 0)
        XCTAssertFalse(resolved.rules[0].id == existing.rules[0].id)
        XCTAssertThrowsError(try template.resolve(using: existing, assignments: [:]))
        XCTAssertThrowsError(try template.resolve(using: existing, assignments: ["节点 1": UUID(), "节点 2": local.id]))
    }

    func testRejectsUnsafeNamesDuplicatesAndUnknownFields() throws {
        for name in ["", " ", ".", "..", "../Bad.app", "/tmp/Bad.app", "x\\Bad.app", "x/\u{301}Bad.app", "%2e%2e%2fBad.app", "x:y", "A\nB", String(repeating: "x", count: 256)] {
            let item: [String: Any] = ["application": name, "slot": NSNull()]
            let data = try JSONSerialization.data(withJSONObject: ["version": 1, "rules": [item]])
            XCTAssertThrowsError(try JSONDecoder().decode(LaneTemplate.self, from: data))
        }
        for text in [
            #"{"version":1,"rules":[]}"#,
            #"{"version":2,"rules":[{"application":"Test.app","slot":null}]}"#,
            #"{"version":1,"rules":[{"application":"Test.app","slot":null}],"extra":1}"#,
            #"{"version":1,"rules":[{"application":"Test.app","slot":null,"path":"/tmp/app"}]}"#,
            #"{"version":1,"rules":[{"application":"Test.app"}]}"#,
            #"{"version":1,"rules":[{"application":"Test.app","slot":"节点 2"}]}"#,
            #"{"version":1,"rules":[{"application":"Tool","slot":null},{"application":"tool","slot":null}]}"#
        ] {
            XCTAssertThrowsError(try JSONDecoder().decode(LaneTemplate.self, from: Data(text.utf8)))
        }
        try Data(repeating: 32, count: 128 * 1024 + 1).write(to: file)
        XCTAssertThrowsError(try LaneTemplate.read(from: file))
    }

    func testMissingAndAmbiguousProgramsAreReported() throws {
        let missing = [LaneRule(name: "A", path: "/missing/first-cli"), LaneRule(name: "B", path: "/missing/second-cli")]
        let template = try LaneTemplate(plan: LanePlan(rules: missing))
        var reason = ""
        do { _ = try template.resolve(using: LanePlan(), assignments: [:]) }
        catch { reason = error.localizedDescription }
        XCTAssertEqual(reason.contains("first-cli") && reason.contains("second-cli"), true)

        let ambiguous = LanePlan(rules: missing + [LaneRule(name: "C", path: "/other/first-cli")])
        XCTAssertThrowsError(try LaneTemplate(plan: ambiguous))
        XCTAssertThrowsError(try template.resolve(using: ambiguous, assignments: [:]))
    }
}
