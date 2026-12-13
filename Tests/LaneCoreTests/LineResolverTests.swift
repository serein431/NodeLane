import XCTest
import LaneCore
@testable import LaneDiscovery

final class LineResolverTests: XCTestCase {
    func testPinnedNodeKeepsItsSourceAcrossClientProfileChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let client = root.appendingPathComponent("Library/Application Support/io.github.clash-verge-rev.clash-verge-rev")
        let profiles = client.appendingPathComponent("profiles")
        try FileManager.default.createDirectory(at: profiles, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func select(_ key: String) throws {
            let manifest = """
            current: \(key)
            items:
              - {uid: first, type: remote, file: first.yaml, name: Studio}
              - {uid: second, type: local, file: second.yaml, name: Office}
            """
            try Data(manifest.utf8).write(to: client.appendingPathComponent("profiles.yaml"))
        }
        func config(_ port: Int) -> String {
            "proxies: [{name: Work, type: http, server: localhost, port: \(port)}]"
        }
        try Data(config(9001).utf8).write(to: profiles.appendingPathComponent("first.yaml"))
        try Data(config(9002).utf8).write(to: profiles.appendingPathComponent("second.yaml"))
        let live = "mixed-port: 7890\n" + config(9001)
        try Data(live.utf8).write(to: client.appendingPathComponent("clash-verge.yaml"))
        try select("first")
        let reader = ClientProfiles(home: root)
        let initial = reader.read(custom: [])
        let groups = EndpointDiscovery.groups(initial, system: ProxyConfiguration(), ports: nil)
        let pinned = try XCTUnwrap(groups.first { $0.profile == "Office" }?.lineReferences.first)
        let encoded = try JSONEncoder().encode(pinned)
        let restored = try JSONDecoder().decode(LineReference.self, from: encoded)
        // The client has switched, but its generated configuration still belongs to Studio.
        try select("second")
        let switched = reader.read(custom: [])
        XCTAssertEqual(switched.first(where: \.runtime)?.config.entries.first?.port, 7890)
        for snapshot in [initial, switched] {
            let data = try XCTUnwrap(EndpointDiscovery.resolve(restored, in: snapshot).first)
            let outbound = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(outbound["server_port"] as? Int, 9002)
        }
    }

    func testMultipleFormatsAndMissingSource() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let native = root.appendingPathComponent("native.json")
        let xray = root.appendingPathComponent("alternate.json")
        let bad = root.appendingPathComponent("broken.yaml")
        try Data(#"{"outbounds":[{"tag":"Work","type":"http","server":"localhost","server_port":9001}]}"#.utf8).write(to: native)
        try Data(#"{"outbounds":[{"tag":"Work","protocol":"socks","settings":{"servers":[{"address":"127.0.0.1","port":9002}]}}]}"#.utf8).write(to: xray)
        try Data("malformed: [".utf8).write(to: bad)
        let reader = ClientProfiles(home: root)
        let urls = [native, native, bad, xray]
        let profiles = reader.read(custom: urls)
        let groups = EndpointDiscovery.groups(profiles, system: ProxyConfiguration(), ports: nil)
        let refs = groups.flatMap(\.lineReferences)
        XCTAssertEqual(refs.count, 2)
        XCTAssertTrue(refs.allSatisfy { $0.unavailableReason == nil })
        XCTAssertFalse(refs[0].sourceID == refs[1].sourceID)
        for ref in refs { XCTAssertEqual(try EndpointDiscovery.resolve(ref, in: profiles).count, 1) }
        try FileManager.default.removeItem(at: native)
        let remaining = reader.read(custom: urls)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertThrowsError(try EndpointDiscovery.resolve(refs[0], in: remaining))
    }

    func testProfileIdentityPersistenceAndChain() throws {
        let source = try XCTUnwrap(ProxyConfiguration.parse("""
        proxies:
          - {type: http, name: A, server: example.org, port: 8080, password: sample-secret, dialer-proxy: Front}
          - {type: socks5, name: B, server: localhost, port: 9010}
        proxy-groups:
          - {name: Front, type: select, proxies: [B, C]}
        """))
        let first = ClientProfile(client: .flClash, key: "first.yaml", title: "One", runtime: true, config: source, selections: ["Front": "B"])
        let second = ClientProfile(client: .flClash, key: "second.yaml", title: "Two", runtime: false, config: source)
        let groups = EndpointDiscovery.groups([first, second], system: ProxyConfiguration(), ports: nil)
        let ref = try XCTUnwrap(groups.first?.lineReferences.first)
        let other = try XCTUnwrap(groups.last?.lineReferences.first)
        let node = LaneNode(name: "A", line: ref)
        XCTAssertFalse(node.hasSameEndpoint(as: LaneNode(name: "A", line: other)))
        let plan = LanePlan(rules: [LaneRule(name: "Viewer", path: "/Applications/Viewer.app", nodeID: node.id)], nodes: [node])
        let bytes = try JSONEncoder().encode(plan)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("sample-secret"))
        XCTAssertEqual(try JSONDecoder().decode(LanePlan.self, from: bytes), plan)
        let chain = try EndpointDiscovery.resolve(ref, in: [second, first])
        let request = LaunchRequest(plan: plan, routes: [node.id: chain])
        let hops = try request.outbounds()
        XCTAssertEqual(hops.count, 2)
        XCTAssertEqual(hops[0]["tag"] as? String, node.id.uuidString)
        XCTAssertEqual(hops[0]["detour"] as? String, hops[1]["tag"] as? String)
        XCTAssertEqual(hops[1]["type"] as? String, "socks")
        XCTAssertThrowsError(try EndpointDiscovery.resolve(ref, in: [second]))
        XCTAssertThrowsError(try LaunchRequest(plan: plan).outbounds())
        let invalid = Data(#"{"type":"http","server":"localhost","server_port":8080,"tls":{"certificate_path":"private.key"}}"#.utf8)
        XCTAssertThrowsError(try LaunchRequest(plan: plan, routes: [node.id: [invalid]]).outbounds())
    }

    func testLoopAndUnusedReference() throws {
        let source = try XCTUnwrap(ProxyConfiguration.parse("""
        proxies:
          - {type: http, name: A, server: localhost, port: 8080, dialer-proxy: A}
        """))
        let profile = ClientProfile(client: .mihomo, key: "x", title: "Y", runtime: true, config: source)
        let groups = EndpointDiscovery.groups([profile], system: ProxyConfiguration(), ports: nil)
        let line = try XCTUnwrap(groups.first?.lineReferences.first)
        XCTAssertThrowsError(try EndpointDiscovery.resolve(line, in: [profile]))
        let manual = try LaneNode.parse("127.0.0.1:9011", defaultKind: .socks5)
        let plan = LanePlan(rules: [LaneRule(name: "Viewer", path: "/Applications/Viewer.app", nodeID: manual.id)],
                            nodes: [manual, LaneNode(name: "A", line: line)])
        XCTAssertEqual(try LaunchRequest(plan: plan).outbounds().count, 1)
    }
}
