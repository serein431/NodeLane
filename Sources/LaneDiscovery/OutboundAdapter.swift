import Foundation
import LaneCore
import Yams

enum OutboundAdapter {
    private typealias Object = [String: Any]
    private static let invalid = PlanError("节点参数缺失或格式无效。")
    private static let unsupported = PlanError("当前内核不支持这个节点的代理类型或选项。")
    private static let transportError = PlanError("当前内核不支持这个节点的传输方式。")

    static func convert(_ node: Yams.Node, native: Bool) throws -> [String: Any] {
        let source = try Fields(node)
        let type: String
        switch try source.required("type").lowercased() {
        case "ss" where !native: type = "shadowsocks"
        case "socks5" where !native: type = "socks"
        case "hy2" where !native: type = "hysteria2"
        case let value where ["http", "socks", "shadowsocks", "anytls", "trojan", "vless", "vmess", "hysteria2", "tuic"].contains(value):
            type = value
        default: throw unsupported
        }
        let port = try source.integer(native ? "server_port" : "port", in: 1...65535)
        let server = try host(source.required("server"))
        var result: Object = ["type": type, "server": server]
        result["server_port"] = port

        // Materialize only known protocol fields. The caller resolves all names and dependencies.
        try source.reject(["certificate", "private-key", "client-fingerprint-sha256", "fingerprint", "client-cert",
                           "client-key", "certificate_path", "key_path", "command", "listeners", "inbounds", "outbounds"])
        if type != "shadowsocks" { try source.reject(["plugin", "plugin_opts", "plugin-opts"]) }
        if type != "hysteria2" { try source.reject(["obfs", "obfs-password"]) }
        if let mux = try source.object(native ? "multiplex" : "smux"), try mux.flag("enabled") == true {
            throw transportError
        }
        if native, let network = try source.text("network") {
            guard ["tcp", "udp"].contains(network), !["http", "anytls"].contains(type) else { throw transportError }
            result["network"] = network
        } else if !native, !["http", "anytls"].contains(type), try source.flag("udp") == false {
            result["network"] = "tcp"
        }
        result["tls"] = try tls(source, type: type, native: native)
        result["transport"] = try transport(source, type: type, native: native)

        switch type {
        case "http", "socks":
            if type == "socks" {
                guard try source.text("version") ?? "5" == "5" else { throw unsupported }
                result["version"] = "5"
            } else {
                result["headers"] = try headers(source)
                result["path"] = try path(source)
            }
            result["username"] = try source.text("username")
            result["password"] = try source.text("password")
        case "shadowsocks":
            try shadowsocks(source, native: native, into: &result)
            if !native, try source.flag("udp-over-tcp") == true { result["udp_over_tcp"] = true }
        case "anytls":
            result["password"] = try source.required("password")
            result["idle_session_check_interval"] = try source.duration(native ? "idle_session_check_interval" : "idle-session-check-interval")
            result["idle_session_timeout"] = try source.duration(native ? "idle_session_timeout" : "idle-session-timeout")
            result["min_idle_session"] = try source.integer(native ? "min_idle_session" : "min-idle-session", in: 0...1024)
        case "trojan":
            result["password"] = try source.required("password")
        case "vless", "vmess":
            result["uuid"] = try source.uuid()
            if type == "vless" {
                guard try source.text("encryption") ?? "none" == "none" else { throw unsupported }
                if let flow = try source.text("flow") {
                    guard flow == "xtls-rprx-vision", result["tls"] != nil, result["transport"] == nil else { throw transportError }
                    result["flow"] = flow
                }
            } else {
                result["security"] = try source.choice(native ? "security" : "cipher", ["auto", "none", "zero", "aes-128-gcm", "aes-128-ctr", "chacha20-poly1305"]) ?? "auto"
                result["alter_id"] = try source.integer(native ? "alter_id" : "alterId", in: 0...65535) ?? 0
            }
            if let encoding = try source.choice(native ? "packet_encoding" : "packet-encoding", ["xudp", "packetaddr", "none"]) {
                result["packet_encoding"] = encoding == "none" ? "" : encoding
            }
        case "hysteria2":
            try hysteria(source, native: native, into: &result)
        case "tuic":
            try source.reject(["token"])
            result["uuid"] = try source.uuid()
            result["password"] = try source.required("password")
            result["congestion_control"] = try source.choice(native ? "congestion_control" : "congestion-controller", ["bbr", "cubic", "new_reno"])
            result["udp_relay_mode"] = try source.choice(native ? "udp_relay_mode" : "udp-relay-mode", ["native", "quic"])
            result["zero_rtt_handshake"] = try source.flag(native ? "zero_rtt_handshake" : "reduce-rtt")
            result["heartbeat"] = try source.duration(native ? "heartbeat" : "heartbeat-interval", unit: "ms")
        default: throw unsupported
        }
        guard result["server_port"] != nil || result["server_ports"] != nil else { throw invalid }
        return result
    }

    private static func host(_ value: String) throws -> String {
        let address = value.hasPrefix("[") && value.hasSuffix("]") && value.contains(":")
            ? String(value.dropFirst().dropLast()) : value
        try LaneNode(name: "Proxy", host: address, port: 1, kind: .http).check()
        return address
    }

    private static func tls(_ node: Fields, type: String, native: Bool) throws -> Object? {
        let mandatory = ["anytls", "trojan", "hysteria2", "tuic"].contains(type)
        let options = native ? try node.object("tls") : node
        try options?.reject(["certificate", "certificate_path", "certificate_provider", "certificate_public_key_sha256",
                             "key_path", "client_certificate", "client_certificate_path", "client_key", "client_key_path",
                             "ech", "ech-opts", "engine", "kernel_tx", "kernel_rx"])
        let enabled = try options?.flag(native ? "enabled" : "tls") ?? mandatory
        guard enabled, let options else {
            if mandatory || options?.has(native ? "reality" : "reality-opts") == true { throw transportError }
            return nil
        }
        guard !["socks", "shadowsocks"].contains(type) else { throw transportError }
        var tls: Object = ["enabled": true]
        let name = try native ? options.text("server_name") : options.text("servername") ?? options.text("sni")
        if let name { tls["server_name"] = try host(name) }
        tls["insecure"] = try options.flag(native ? "insecure" : "skip-cert-verify")
        tls["disable_sni"] = try options.flag(native ? "disable_sni" : "disable-sni")
        if let alpn = try options.strings("alpn"), !alpn.isEmpty {
            guard alpn.count <= 16, alpn.allSatisfy({ (1...255).contains($0.utf8.count) }) else { throw invalid }
            tls["alpn"] = alpn
        }
        let utls = native ? try options.object("utls") : nil
        var fingerprint = try native ? utls?.text("fingerprint") : options.text("client-fingerprint")
        let reality = try options.object(native ? "reality" : "reality-opts")
        if let reality, try reality.flag("enabled") != false {
            guard ["vless", "vmess", "trojan"].contains(type), name != nil else { throw transportError }
            let key = try reality.required(native ? "public_key" : "public-key")
            let base64 = key.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            let shortID = try reality.text(native ? "short_id" : "short-id") ?? ""
            guard key.utf8.count == 43, Data(base64Encoded: base64 + "=")?.count == 32,
                  shortID.utf8.count <= 16, shortID.utf8.count.isMultiple(of: 2), shortID.allSatisfy(\.isHexDigit) else { throw invalid }
            tls["reality"] = ["enabled": true, "public_key": key, "short_id": shortID] as Object
            fingerprint = fingerprint ?? "chrome"
        }
        if let fingerprint, fingerprint != "none", try utls?.flag("enabled") != false {
            guard !["hysteria2", "tuic"].contains(type),
                  ["chrome", "edge", "firefox", "safari", "ios", "android", "360", "qq", "random", "randomized"].contains(fingerprint) else { throw unsupported }
            tls["utls"] = ["enabled": true, "fingerprint": fingerprint] as Object
        } else if tls["reality"] != nil { throw transportError }
        return tls
    }

    private static func transport(_ node: Fields, type: String, native: Bool) throws -> Object? {
        let options: Fields
        let kind: String
        if native {
            guard let transport = try node.object("transport") else { return nil }
            kind = try transport.required("type")
            options = transport
        } else {
            try node.reject(["transport", "xhttp-opts", "h2-opts", "http-opts", "kcp-opts", "http-upgrade-opts", "ws-path", "ws-headers"])
            kind = try node.text("network") ?? "tcp"
            if (node.has("ws-opts") && kind != "ws") || (node.has("grpc-opts") && kind != "grpc") { throw transportError }
            if kind == "tcp" { return nil }
            guard ["ws", "grpc"].contains(kind) else { throw transportError }
            options = try node.object(kind + "-opts") ?? Fields()
        }
        guard ["trojan", "vless", "vmess"].contains(type) else { throw transportError }
        switch kind {
        case "ws":
            guard try options.flag("v2ray-http-upgrade") != true else { throw transportError }
            var ws: Object = ["type": "ws"]
            ws["path"] = try path(options) ?? "/"
            ws["headers"] = try headers(options)
            ws["max_early_data"] = try options.integer(native ? "max_early_data" : "max-early-data", in: 0...65535)
            ws["early_data_header_name"] = try options.choice(native ? "early_data_header_name" : "early-data-header-name", ["Sec-WebSocket-Protocol"])
            return ws
        case "grpc":
            var grpc: Object = ["type": "grpc"]
            grpc["service_name"] = try options.text(native ? "service_name" : "grpc-service-name")
            return grpc
        default: throw transportError
        }
    }

    private static func path(_ node: Fields) throws -> String? {
        guard let path = try node.text("path") else { return nil }
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !path.contains(where: \.isWhitespace) else { throw invalid }
        return path
    }

    private static func headers(_ node: Fields) throws -> [String: String]? {
        guard let headers = try node.object("headers") else { return nil }
        var result: [String: String] = [:]
        for key in headers.values.keys {
            let output: String
            switch key.lowercased() {
            case "host": output = "Host"
            case "user-agent": output = "User-Agent"
            default: throw unsupported
            }
            guard let values = try headers.strings(key), values.count == 1, let value = values.first,
                  !value.isEmpty, result[output] == nil else { throw invalid }
            result[output] = value
        }
        return result.isEmpty ? nil : result
    }

    private static func shadowsocks(_ node: Fields, native: Bool, into result: inout Object) throws {
        let methods = ["aes-128-gcm", "aes-192-gcm", "aes-256-gcm", "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305",
                       "2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305",
                       "aes-128-ctr", "aes-192-ctr", "aes-256-ctr", "aes-128-cfb", "aes-192-cfb", "aes-256-cfb",
                       "chacha20-ietf", "xchacha20", "rc4-md5"]
        guard let method = try node.choice(native ? "method" : "cipher", methods) else { throw invalid }
        result["method"] = method
        result["password"] = try node.required("password")
        guard let plugin = try node.text("plugin") else {
            try node.reject(["plugin_opts", "plugin-opts"])
            return
        }
        guard plugin == "obfs-local" || (!native && plugin == "obfs") else { throw unsupported }
        let mode: String
        let domain: String?
        if native {
            var values: [String: String] = [:]
            for item in try node.required("plugin_opts").split(separator: ";") {
                let parts = item.split(separator: "=", maxSplits: 1)
                guard parts.count == 2, ["obfs", "obfs-host"].contains(parts[0]), values[String(parts[0])] == nil else { throw unsupported }
                values[String(parts[0])] = String(parts[1])
            }
            guard let obfs = values["obfs"] else { throw invalid }
            mode = obfs
            domain = values["obfs-host"]
        } else {
            guard let options = try node.object("plugin-opts") else { throw invalid }
            mode = try options.required("mode")
            domain = try options.text("host")
        }
        guard ["http", "tls"].contains(mode) else { throw unsupported }
        var options = "obfs=\(mode)"
        if let domain {
            // A numeric suffix here is plugin metadata, not the remote TCP port.
            if domain.filter({ $0 == ":" }).count == 1, let separator = domain.lastIndex(of: ":") {
                let suffix = domain[domain.index(after: separator)...]
                guard (1...10).contains(suffix.count), suffix.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw invalid }
                options += ";obfs-host=\(try host(String(domain[..<separator]))):\(suffix)"
            } else { options += ";obfs-host=\(try host(domain))" }
        }
        result["plugin"] = "obfs-local"
        result["plugin_opts"] = options
    }

    private static func hysteria(_ node: Fields, native: Bool, into result: inout Object) throws {
        result["password"] = try node.required("password")
        result["up_mbps"] = try node.integer(native ? "up_mbps" : "up", in: 0...1_000_000)
        result["down_mbps"] = try node.integer(native ? "down_mbps" : "down", in: 0...1_000_000)
        if let ports = try node.strings(native ? "server_ports" : "ports"), !ports.isEmpty {
            let entries = ports.flatMap { $0.split(separator: ",", omittingEmptySubsequences: false) }
            guard (1...64).contains(entries.count) else { throw invalid }
            result["server_ports"] = try entries.map { entry -> String in
                let bounds = entry.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "-" || $0 == ":" })
                guard (1...2).contains(bounds.count), let start = UInt16(bounds[0]), let end = UInt16(bounds.last ?? ""),
                      start > 0, start <= end else { throw invalid }
                return "\(start):\(end)"
            }
            result["hop_interval"] = try node.duration(native ? "hop_interval" : "hop-interval")
        }
        if node.has("obfs") {
            let obfs = native ? try node.object("obfs") : node
            guard let obfs, try obfs.required(native ? "type" : "obfs") == "salamander" else { throw unsupported }
            result["obfs"] = ["type": "salamander", "password": try obfs.required(native ? "password" : "obfs-password")]
        }
    }

    private struct Fields {
        var values: [String: Yams.Node] = [:]

        init() {}

        init(_ node: Yams.Node) throws {
            guard let map = node.mapping, map.count <= 128 else { throw invalid }
            for (key, value) in map {
                guard let name = key.scalar?.string, name.utf8.count <= 128, values[name] == nil else { throw invalid }
                values[name] = value
            }
        }

        func has(_ key: String) -> Bool { values[key] != nil }

        func reject(_ keys: [String]) throws {
            if keys.contains(where: has) { throw unsupported }
        }

        func object(_ key: String) throws -> Fields? { try values[key].map(Fields.init) }

        func text(_ key: String) throws -> String? {
            guard let node = values[key] else { return nil }
            if node.scalar?.style == .plain, node.null != nil { return nil }
            let value = try scalar(node)
            return value.isEmpty ? nil : value
        }

        func required(_ key: String) throws -> String {
            guard let value = try text(key) else { throw invalid }
            return value
        }

        func uuid() throws -> String {
            let value = try required("uuid")
            guard UUID(uuidString: value) != nil else { throw invalid }
            return value
        }

        func strings(_ key: String) throws -> [String]? {
            guard let node = values[key] else { return nil }
            if let sequence = node.sequence {
                guard sequence.count <= 64 else { throw invalid }
                return try sequence.map(scalar)
            }
            return try text(key).map { [$0] }
        }

        private func scalar(_ node: Yams.Node) throws -> String {
            guard let value = node.scalar?.string, value.utf8.count <= 4096,
                  value.rangeOfCharacter(from: .controlCharacters) == nil else { throw invalid }
            return value
        }

        func choice(_ key: String, _ accepted: [String]) throws -> String? {
            guard let value = try text(key) else { return nil }
            guard accepted.contains(value) else { throw unsupported }
            return value
        }

        func integer(_ key: String, in range: ClosedRange<Int>) throws -> Int? {
            guard let raw = try text(key) else { return nil }
            guard let value = Int(raw), range.contains(value) else { throw invalid }
            return value
        }

        func flag(_ key: String) throws -> Bool? {
            guard let value = try text(key) else { return nil }
            switch value.lowercased() {
            case "true", "1": return true
            case "false", "0": return false
            default: throw invalid
            }
        }

        func duration(_ key: String, unit: String = "s") throws -> String? {
            guard let value = try text(key) else { return nil }
            let digits = value.prefix { $0.isASCII && $0.isNumber }
            let suffix = String(value.dropFirst(digits.count))
            guard let number = UInt32(digits), ["", "ms", "s", "m", "h"].contains(suffix),
                  number <= 1_000_000 else { throw invalid }
            return "\(number)\(suffix.isEmpty ? unit : suffix)"
        }
    }
}
