import XCTest
@testable import LaneCore

final class ModelsTests: XCTestCase {
    func testPastedEndpointsAndIPv6() throws {
        let node = try LaneNode.parse("socks5://[::1]:7890", defaultKind: .http)
        XCTAssertEqual(node.kind, .socks5)
        XCTAssertEqual(node.endpoint, "[::1]:7890")
        XCTAssertEqual(try LaneNode.parse("localhost:3128", defaultKind: .http).kind, .http)
        for input in ["example.com:65536", "http://user:pass@localhost:1234", "http://example.com:80/service", "192.168.1.999:10", "socks5://localhost:0", "file:///tmp/test"] {
            XCTAssertThrowsError(try LaneNode.parse(input, defaultKind: .socks5))
        }
    }

    func testBrokenReferenceDoesNotFallBackSilently() {
        let rule = LaneRule(name: "Sample", path: "/Applications/Sample.app", nodeID: UUID())
        XCTAssertThrowsError(try LanePlan(rules: [rule]).check())
    }
}
