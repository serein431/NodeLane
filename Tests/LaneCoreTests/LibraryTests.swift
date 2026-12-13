import XCTest
@testable import LaneCore

final class LibraryTests: XCTestCase {
    func testReplacementUpdatesOnlyAssignedRulesAcrossProfiles() throws {
        let old = LaneNode(name: "Old", host: "localhost", port: 8000, kind: .http)
        let new = LaneNode(name: "New", host: "localhost", port: 8080, kind: .http)
        let rules = [LaneRule(name: "Editor", path: "/Applications/Editor.app", nodeID: old.id),
                     LaneRule(name: "Browser", path: "/Applications/Browser.app")]
        var library = LaneLibrary(plan: LanePlan(rules: rules, nodes: [old, new]))
        try library.add(name: "工作", rules: rules)
        let original = library
        XCTAssertEqual(library.profilesUsing(old.id).count, 2)
        XCTAssertThrowsError(try library.replaceNode(old.id, with: UUID()))
        XCTAssertThrowsError(try library.replaceNode(old.id, with: old.id))
        XCTAssertEqual(library, original)
        try library.replaceNode(old.id, with: new.id)
        try library.check()
        XCTAssertEqual(library.nodes, [new])
        XCTAssertEqual(library.selected, original.selected)
        XCTAssertEqual(library.profilesUsing(new.id).count, 2)
        for profile in library.profiles {
            XCTAssertEqual(profile.rules.map(\.nodeID), [new.id, nil])
        }
    }

    func testRouteChangesCompareActualAssignmentsAndIdentifyStoppedApps() throws {
        let line = LineReference(client: "Local", profile: "Dev", profileKey: "a", name: "Tokyo", kind: "http", via: "first")
        let node = LaneNode(name: "One", line: line)
        let app = LaneRule(name: "Editor", path: "/Applications/Editor.app", nodeID: node.id)
        let running = LanePlan(rules: [app], nodes: [node])
        var draft = running
        draft.nodes[0].name = "Renamed"
        draft.nodes.append(LaneNode(name: "Unused", host: "localhost", port: 8000, kind: .http))
        draft.rules.append(LaneRule(name: "Browser", path: "/Applications/Browser.app"))
        XCTAssertTrue(draft.routeChanges(from: running).isEmpty)
        draft.nodes[0].line = LineReference(client: "Local", profile: "Dev", profileKey: "a", name: "Tokyo", kind: "http", via: "second")
        XCTAssertEqual(draft.routeChanges(from: running).first?.next?.line?.via, "second")
        draft.nodes[0].line = LineReference(client: "Local", profile: "Dev", profileKey: "b", name: "Tokyo", kind: "http", via: "first")
        XCTAssertEqual(draft.routeChanges(from: running).count, 1)
        draft.rules[0].path = "/Applications/Other.app"
        let changes = draft.routeChanges(from: running)
        XCTAssertEqual(changes.map(\.id), [draft.rules[0].path, app.path])
        XCTAssertNil(changes.first?.previous)
        XCTAssertNil(changes.last?.next)
        draft.rules[0].nodeID = nil
        XCTAssertEqual(draft.routeChanges(from: running).first?.previous, node)
    }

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
