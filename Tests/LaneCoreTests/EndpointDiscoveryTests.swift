import XCTest
import LaneCore
@testable import LaneDiscovery

final class EndpointDiscoveryTests: XCTestCase {
    func testMixedListenerAndMatchingSystemProxy() throws {
        let config = try XCTUnwrap(ProxyConfiguration.parse("""
        mixed-port: 7890
        socks-port: 0
        listeners:
          - {type: mixed, port: 17891, listen: 127.0.0.1, proxy: Studio}
        proxies:
          - {name: Studio, type: socks5, server: example.org, port: 9999}
          - {name: Work, type: http, server: example.org, port: 9998}
        """))
        let ports = ListeningPorts("""
        tcp46 0 0 *.7890 *.* LISTEN 0 0 0 0 FlClashCore:100
        tcp4 0 0 127.0.0.1.17891 *.* LISTEN 0 0 0 0 FlClashCore:100
        """)
        let system = EndpointDiscovery.systemConfiguration(["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 7890])
        let profiles = [ClientProfile(client: .flClash, key: "current", title: "Local", runtime: true, config: config),
                        ClientProfile(client: .flClash, key: "saved", title: "Other", runtime: false, config: config)]
        let groups = EndpointDiscovery.groups(profiles, system: system, ports: ports)
        XCTAssertEqual(groups.count, 2)
        let live = try XCTUnwrap(groups.first)
        XCTAssertEqual(live.endpoints.map(\.port), [7890, 17891])
        XCTAssertTrue(live.endpoints.allSatisfy { $0.selectable && $0.kinds == [.socks5, .http] })
        XCTAssertEqual(live.endpoints.last?.binding, "Studio")
        XCTAssertEqual(live.lines, ["Studio", "Work"])
        let bound = try XCTUnwrap(live.lineReferences.first)
        let hop = try XCTUnwrap(EndpointDiscovery.resolve(bound, in: profiles).first)
        let outbound = try XCTUnwrap(JSONSerialization.jsonObject(with: hop) as? [String: Any])
        XCTAssertEqual(outbound["server_port"] as? Int, 9999)
        XCTAssertEqual(groups.last?.lines, ["Studio", "Work"])
        XCTAssertFalse(groups.last?.endpoints.contains(where: \.selectable) ?? true)
    }

    func testAuthenticationIPv6AndOtherOwners() throws {
        let config = try XCTUnwrap(ProxyConfiguration.parse("""
        inbounds:
          - {type: http, listen: '::', listen_port: 8000, users: [{username: test}]}
          - {type: socks, listen_port: 8001}
          - {type: tun, listen_port: 8002}
          - {type: mixed, listen_port: 70000}
        """))
        let ports = ListeningPorts("""
        tcp6 0 0 *.8000 *.* LISTEN 0 0 0 0 sing-box:101
        tcp4 0 0 127.0.0.1.8001 *.* LISTEN 0 0 0 0 Other:102
        """)
        let profile = ClientProfile(client: .singBox, key: "config", title: "Local", runtime: true, config: config)
        let group = try XCTUnwrap(EndpointDiscovery.groups([profile], system: ProxyConfiguration(), ports: ports).first)
        XCTAssertEqual(group.endpoints.map(\.address), ["[::1]:8000", "127.0.0.1:8001"])
        XCTAssertEqual(group.endpoints.map(\.status), ["需要认证", "其他进程占用"])
        XCTAssertFalse(group.endpoints.contains(where: \.selectable))
    }
}
