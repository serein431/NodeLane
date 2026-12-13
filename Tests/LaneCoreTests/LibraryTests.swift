import XCTest
@testable import LaneCore

final class LibraryTests: XCTestCase {
    func testProfileIsolationAndSharedNodeDeletion() throws {
        let node = LaneNode(name: "Home", host: "localhost", port: 1234, kind: .http)
        let rule = LaneRule(name: "App", path: "/Applications/Sample.app", nodeID: node.id)
        var library = LaneLibrary(plan: LanePlan(rules: [rule], nodes: [node]))
        let original = library.selected
        try library.add(name: "工作", rules: library.plan.rules)
        var draft = library.plan
        draft.rules[0].nodeID = nil
        try library.replaceCurrent(with: draft)
        XCTAssertTrue(library.plan.activeRules.isEmpty)
        XCTAssertThrowsError(try library.replaceCurrent(with: LanePlan()))
        try library.select(original)
        XCTAssertEqual(library.plan.activeRules, [rule])
        try library.removeCurrent()
        XCTAssertThrowsError(try library.removeCurrent())
    }
}
