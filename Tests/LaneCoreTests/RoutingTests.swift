import XCTest
@testable import LaneCore

final class RoutingTests: XCTestCase {
    private let interface = "utun1456"
    private let tunnel = """
        0/1 172.30.253.2 UGSc utun1456
        128.0/1 172.30.253.2 UGSc utun1456
        2000::/3 fd91:848f:634e:1::2 UGSc utun1456
        172.30.253.1 127.0.0.1 UHS lo0
        """

    private func snapshot(_ dns: String = "192.168.1.1", index: UInt32 = 42, online: Bool = true,
                          extra: String = "", omitTunnel: Bool = false) throws -> NetworkSnapshot {
        try NetworkSnapshot(interface: interface, index: index, routes: """
            Destination Gateway Flags Netif Expire
            \(online ? "default 192.168.1.1 UGSc en0" : "")
            192.168.1 link#5 UCS en0
            default fe80::%utun3 UGcIg utun3
            \(index == 0 || omitTunnel ? "" : tunnel)
            \(extra)
            """, dns: dns.isEmpty ? "" : "nameserver[0] : \(dns)")
    }

    private func configuration() throws -> Data {
        let http = LaneNode(name: "HTTP", host: "127.0.0.1", port: 8888, kind: .http)
        let socks = LaneNode(name: "SOCKS", host: "::1", port: 7890, kind: .socks5)
        let plan = LanePlan(rules: [
            LaneRule(name: "Editor", path: "/Applications/Test [A]+.app", nodeID: http.id),
            LaneRule(name: "Helper", path: "/Applications/Test [A]+.app/Contents/MacOS/(Tool)", nodeID: socks.id),
            LaneRule(name: "Unassigned", path: "/Applications/Other.app")
        ], nodes: [http, socks])
        return try Routing.configuration(plan: plan, interface: interface, snapshot: snapshot(index: 0))
    }

    func testTemporaryPathsMatchTheirPhysicalAliasesOnly() throws {
        for path in ["/tmp/Editor.app", "/private/var/folders/Tool"] {
            let pattern = try Routing.processPattern(path: path)
            let suffix = path.hasSuffix(".app") ? "/Contents/MacOS/Editor" : ""
            let logical = path.replacingOccurrences(of: "/private/", with: "/") + suffix
            for candidate in [logical, "/private" + logical] {
                XCTAssertNotNil(candidate.range(of: pattern, options: .regularExpression))
            }
            XCTAssertNil(("/Backup" + logical).range(of: pattern, options: .regularExpression))
        }
    }

    func testConfigUsesOnlyAssignedProcessesAndGivesNestedExecutablePriority() throws {
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: configuration()) as? [String: Any])
        let route = try XCTUnwrap(config["route"] as? [String: Any])
        XCTAssertEqual(route["final"] as? String, "direct")
        let rules = try XCTUnwrap(route["rules"] as? [[String: Any]])
        XCTAssertEqual(rules.count, 2)
        let patterns = try rules.map { try XCTUnwrap(($0["process_path_regex"] as? [String])?.first) }
        let cli = "/Applications/Test [A]+.app/Contents/MacOS/(Tool)"
        let helper = "/Applications/Test [A]+.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper"
        XCTAssertNotNil(cli.range(of: patterns[0], options: .regularExpression))
        XCTAssertNil((cli + "-copy").range(of: patterns[0], options: .regularExpression))
        XCTAssertNotNil(helper.range(of: patterns[1], options: .regularExpression))
        XCTAssertNil(("/Backup" + helper).range(of: patterns[1], options: .regularExpression))
        let tun = try XCTUnwrap((config["inbounds"] as? [[String: Any]])?.first)
        XCTAssertEqual(tun["dns_mode"] as? String, "disabled")
        XCTAssertEqual(tun["interface_name"] as? String, interface)
        XCTAssertEqual(tun["route_exclude_address"] as? [String], ["169.254.0.0/16", "192.168.1.1/32", "fe80::/10"])
    }

    func testOfflineSingBoxCheck() throws {
        guard let binary = ProcessInfo.processInfo.environment["LANE_CHECK_BINARY"] else {
            throw XCTSkip("Set LANE_CHECK_BINARY to an installed sing-box for offline syntax validation.")
        }
        let data = try configuration()
        let child = Process(), input = Pipe()
        child.executableURL = URL(fileURLWithPath: binary)
        child.arguments = ["check", "-c", "stdin"]
        child.standardInput = input
        try child.run()
        try input.fileHandleForWriting.write(contentsOf: data)
        try input.fileHandleForWriting.close()
        child.waitUntilExit()
        XCTAssertEqual(child.terminationStatus, 0)
    }

    func testResolverNormalizationAndShortChangesKeepExistingCore() throws {
        XCTAssertEqual(NetworkSnapshot.resolvers("""
            nameserver[0] : fe80::5%en0
            nameserver[1] : 2001:0db8:0000::1
            nameserver[2] : 127.0.0.1
            nameserver[3] : ::1
            nameserver[4] : 2001:db8::1
            nameserver[5] : fe80::9%en1
            """), ["2001:db8::1/128"])
        let live = try snapshot()
        var recovery = NetworkRecovery(baseline: live)
        XCTAssertEqual(recovery.observe(try snapshot(""), now: 0), .healthy)
        XCTAssertEqual(recovery.observe(try snapshot("192.168.1.2"), now: 2), .healthy)
        XCTAssertEqual(recovery.observe(try snapshot("1.1.1.1"), now: 4), .wait)
        XCTAssertEqual(recovery.observe(try snapshot(online: false), now: 6), .wait)
        XCTAssertEqual(recovery.observe(live, now: 7200), .healthy)
        XCTAssertEqual(recovery.observe(try snapshot("1.1.1.1", extra: "1.1.1.1 192.168.1.1 UGHS en0"), now: 7202), .healthy)
    }

    func testPersistentChangesRequireTimeAndRepeatedEvidence() throws {
        let live = try snapshot()
        var recovery = NetworkRecovery(baseline: live)
        let changed = try snapshot("2001:db8::53")
        XCTAssertEqual(recovery.observe(changed, now: 0), .wait)
        XCTAssertEqual(recovery.observe(changed, now: 1), .wait)
        XCTAssertEqual(recovery.observe(changed, now: 2), .wait)
        XCTAssertEqual(recovery.observe(changed, now: 6), .restart)
        XCTAssertEqual(recovery.observe(live, now: 7), .healthy)
        let missing = try snapshot(omitTunnel: true)
        XCTAssertEqual(recovery.observe(missing, now: 10), .wait)
        XCTAssertEqual(recovery.observe(missing, now: 4000), .wait)
        XCTAssertEqual(recovery.observe(missing, now: 4002), .restart)
    }

    func testFirstLiveSampleCanAlreadyContainANewResolver() throws {
        let changedWhileStarting = try snapshot("1.1.1.1")
        var recovery = NetworkRecovery(baseline: changedWhileStarting)
        XCTAssertEqual(recovery.observe(changedWhileStarting, now: 1), .wait)
        XCTAssertEqual(recovery.observe(changedWhileStarting, now: 4), .wait)
        XCTAssertEqual(recovery.observe(changedWhileStarting, now: 7), .restart)
        let local = try snapshot("1.1.1.1", extra: "1.1.1.1 192.168.1.1 UGHS en0")
        XCTAssertEqual(recovery.observe(local, now: 8), .healthy)
        XCTAssertEqual(recovery.observe(nil, now: 9), .wait)
        XCTAssertEqual(recovery.observe(local, now: 10), .healthy)
    }

    func testConflictAndOwnershipTakePriorityOverRecovery() throws {
        let live = try snapshot()
        XCTAssertNil(live.conflict)
        XCTAssertThrowsError(try live.checkStart())
        XCTAssertThrowsError(try snapshot(index: 0, extra: "172.30/16 link#8 UCS en1").checkStart())
        var recovery = NetworkRecovery(baseline: live)
        for conflict in [try snapshot(index: 23), try snapshot(extra: "default 10.0.0.1 UGSc utun3"),
                         try snapshot(extra: "128.0/1 10.0.0.1 UGSc utun3")] {
            guard case .stop = recovery.observe(conflict) else { return XCTFail("Should stop on a competing tunnel") }
        }
    }
}
