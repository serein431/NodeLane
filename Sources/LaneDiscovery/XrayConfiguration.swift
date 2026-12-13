import Foundation
import Yams

enum XrayConfiguration {
    private enum ConversionError: Error { case unsupported }
    private static let unsupported = ConversionError.unsupported

    static func normalize(_ root: Yams.Node) -> Yams.Node? {
        let listeners = root["inbounds"]?.array() ?? []
        let lines = root["outbounds"]?.array() ?? []
        guard listeners.contains(where: { $0["protocol"] != nil }) || lines.contains(where: { $0["protocol"] != nil }) else {
            return nil
        }
        // Older V2Ray files may inherit transport settings outside each entry.
        guard root["transport"] == nil || root["transport"]?.mapping?.isEmpty == true else {
            return ["inbounds": [], "proxies": []]
        }
        let inbounds = listeners.compactMap { try? inbound($0) }
        let proxies = lines.enumerated().compactMap { try? outbound($0.element, index: $0.offset) }
        return ["inbounds": Node(inbounds), "proxies": Node(proxies)]
    }

    private static func inbound(_ item: Node) throws -> Node {
        try item.only(["protocol", "tag", "listen", "port", "settings", "sniffing", "streamSettings"])
        let kind = try item.required("protocol").lowercased()
        guard ["socks", "http"].contains(kind), let port = item["port"]?.int, (1...65535).contains(port) else {
            throw unsupported
        }
        let settings = item["settings"] ?? [:]
        try settings.only(["auth", "accounts", "udp", "ip", "userLevel", "allowTransparent", "timeout"])
        let auth = try settings.text("auth") ?? "noauth"
        guard ["noauth", "password"].contains(auth) else { throw unsupported }
        let accounts = settings["accounts"]
        guard accounts == nil || accounts?.sequence != nil else { throw unsupported }
        var result: Node = ["type": Node(kind), "listen_port": Node(String(port)),
                            "listen": Node(try item.text("listen") ?? "127.0.0.1")]
        result["tag"] = try item.text("tag").map { Node($0) }
        // ProxyConfiguration only needs the auth restriction. Discard inbound credentials.
        if auth == "password" || accounts?.sequence?.isEmpty == false { result["users"] = [[:]] }
        if let stream = item["streamSettings"] {
            try stream.only(["network", "security", "tcpSettings", "rawSettings", "tlsSettings", "realitySettings"])
            try checkTCP(stream)
            switch try stream.text("security") ?? "none" {
            case "none":
                guard stream["tlsSettings"] == nil, stream["realitySettings"] == nil else { throw unsupported }
            case "tls", "reality": result["tls"] = ["enabled": "true"]
            default: throw unsupported
            }
        }
        return result
    }

    private static func outbound(_ item: Node, index: Int) throws -> Node {
        // In particular, never flatten proxySettings, sendThrough, dialerProxy or an enabled mux.
        try item.only(["protocol", "tag", "settings", "streamSettings", "mux"])
        if let mux = item["mux"] {
            try mux.only(["enabled", "concurrency", "xudpConcurrency", "xudpProxyUDP443"])
            guard mux["enabled"]?.bool == false else { throw unsupported }
        }
        let kind = try item.required("protocol").lowercased()
        guard ["http", "socks", "vmess", "vless", "trojan", "shadowsocks"].contains(kind),
              let settings = item["settings"] else { throw unsupported }
        let type = ["socks": "socks5", "shadowsocks": "ss"][kind] ?? kind
        let name = try item.text("tag") ?? "Xray \(index + 1)"
        guard displayName(name) == name else { throw unsupported }
        var result: Node = ["type": Node(type), "name": Node(name)]
        let key = ["vmess", "vless"].contains(kind) ? "vnext" : "servers"
        let server: Node
        if settings[key] != nil {
            try settings.only([key])
            server = try settings.single(key)
        } else {
            server = settings
        }
        result["server"] = Node(try server.required("address"))
        result["port"] = Node(try server.required("port"))
        switch kind {
        case "socks", "http":
            try server.only(["address", "port", "users", "user", "pass", "version", "level", "email"])
            if let version = try server.text("version"), kind != "socks" || version != "5" { throw unsupported }
            if let users = server["users"] {
                guard server["user"] == nil, server["pass"] == nil, let list = users.sequence else { throw unsupported }
                if !list.isEmpty {
                    let user = try server.single("users")
                    try user.only(["user", "pass", "level", "email"])
                    try credentials(user, into: &result)
                }
            } else if server["user"] != nil || server["pass"] != nil {
                try credentials(server, into: &result)
            }
        case "vmess", "vless":
            var fields: Set<String> = ["id", "level", "email"]
            fields.formUnion(kind == "vmess" ? ["security", "alterId"] : ["encryption", "flow"])
            let user: Node
            if server["users"] != nil {
                try server.only(["address", "port", "users"])
                user = try server.single("users")
                try user.only(fields)
            } else {
                try server.only(fields.union(["address", "port"]))
                user = server
            }
            result["uuid"] = Node(try user.required("id"))
            if kind == "vmess" {
                result["cipher"] = Node(try user.text("security") ?? "auto")
                result["alterId"] = Node(try user.text("alterId") ?? "0")
            } else {
                result["encryption"] = Node(try user.text("encryption") ?? "none")
                result["flow"] = try user.text("flow").map { Node($0) }
            }
        case "trojan":
            try server.only(["address", "port", "password", "email", "level", "flow"])
            guard try server.text("flow") == nil else { throw unsupported }
            result["password"] = try server.secret("password")
        case "shadowsocks":
            try server.only(["address", "port", "password", "method", "email", "level", "uot", "ota"])
            try server.requireOff(["uot", "ota"])
            result["cipher"] = Node(try server.required("method"))
            result["password"] = try server.secret("password")
        default: throw unsupported
        }
        try transport(item["streamSettings"] ?? [:], into: &result)
        // Validate the final projection with the same adapter used when a user selects a line.
        _ = try OutboundAdapter.convert(result, native: false)
        return result
    }

    private static func credentials(_ account: Node, into result: inout Node) throws {
        result["username"] = try account.secret("user")
        result["password"] = try account.secret("pass")
    }

    private static func checkTCP(_ stream: Node) throws {
        guard ["tcp", "raw"].contains(try stream.text("network") ?? "tcp") else { throw unsupported }
        for key in ["tcpSettings", "rawSettings"] {
            guard let tcp = stream[key] else { continue }
            try tcp.only(["header", "acceptProxyProtocol"])
            try tcp.requireOff(["acceptProxyProtocol"])
            if let header = tcp["header"] {
                try header.only(["type"])
                guard try header.text("type") ?? "none" == "none" else { throw unsupported }
            }
        }
    }

    private static func transport(_ stream: Node, into result: inout Node) throws {
        let security = try stream.text("security") ?? "none"
        let network = try stream.text("network") ?? "tcp"
        var allowed: Set<String> = ["network", "security"]
        switch security {
        case "none": result["tls"] = "false"
        case "tls", "reality":
            let key = security + "Settings"
            allowed.insert(key)
            let options = stream[key] ?? [:]
            result["tls"] = "true"
            result["servername"] = try options.text("serverName").map { Node($0) }
            result["client-fingerprint"] = try options.text("fingerprint").map { Node($0) }
            if security == "tls" {
                try options.only(["serverName", "fingerprint", "allowInsecure", "alpn", "show"])
                if let flag = options["allowInsecure"] {
                    guard let value = flag.bool else { throw unsupported }
                    result["skip-cert-verify"] = Node(String(value))
                }
                if let alpn = options["alpn"] {
                    guard let list = alpn.sequence, list.count <= 16 else { throw unsupported }
                    result["alpn"] = Node(try list.map { try $0.cleanScalar() })
                }
            } else {
                try options.only(["serverName", "fingerprint", "publicKey", "password", "shortId", "spiderX", "show"])
                let publicKey = try options.text("publicKey")
                let alternate = try options.text("password")
                guard let key = publicKey ?? alternate, publicKey == nil || alternate == nil || publicKey == alternate,
                      ["", "/"].contains(try options.text("spiderX") ?? "") else { throw unsupported }
                result["reality-opts"] = ["public-key": Node(key), "short-id": Node(try options.text("shortId") ?? "")]
            }
        default: throw unsupported
        }
        switch network {
        case "tcp", "raw":
            allowed.formUnion(["tcpSettings", "rawSettings"])
            try checkTCP(stream)
        case "ws":
            allowed.insert("wsSettings")
            let ws = stream["wsSettings"] ?? [:]
            try ws.only(["path", "host", "headers", "acceptProxyProtocol", "maxEarlyData", "earlyDataHeaderName"])
            try ws.requireOff(["acceptProxyProtocol"])
            var options: Node = [:]
            let path = try ws.text("path") ?? "/"
            guard !path.contains("?ed="), !path.contains("&ed=") else { throw unsupported }
            options["path"] = Node(path)
            var headers = ws["headers"] ?? [:]
            guard let map = headers.mapping else { throw unsupported }
            if let host = try ws.text("host") {
                let keys = map.compactMap { $0.key.string }.filter { $0.lowercased() == "host" }
                if let field = keys.first {
                    guard try headers.required(field) == host else { throw unsupported }
                } else { headers["Host"] = Node(host) }
            }
            options["headers"] = headers
            options["max-early-data"] = try ws.text("maxEarlyData").map { Node($0) }
            options["early-data-header-name"] = try ws.text("earlyDataHeaderName").map { Node($0) }
            result["network"] = "ws"
            result["ws-opts"] = options
        case "grpc":
            allowed.insert("grpcSettings")
            let grpc = stream["grpcSettings"] ?? [:]
            try grpc.only(["serviceName", "multiMode", "authority"])
            try grpc.requireOff(["multiMode"])
            guard try grpc.text("authority") == nil else { throw unsupported }
            result["network"] = "grpc"
            result["grpc-opts"] = ["grpc-service-name": Node(try grpc.text("serviceName") ?? "")]
        default: throw unsupported
        }
        try stream.only(allowed)
    }
}

private extension Yams.Node {
    struct UnsupportedField: Error {}

    func only(_ keys: Set<String>) throws {
        guard let mapping, mapping.count <= keys.count else { throw UnsupportedField() }
        var seen = Set<String>()
        for (field, _) in mapping {
            guard let key = field.scalar?.string, keys.contains(key), seen.insert(key).inserted else { throw UnsupportedField() }
        }
    }

    func single(_ key: String) throws -> Node {
        guard let list = self[key]?.sequence, list.count == 1, let value = list.first else { throw UnsupportedField() }
        return value
    }

    func cleanScalar() throws -> Node {
        guard let value = scalar?.string, value.utf8.count <= 4096, value.rangeOfCharacter(from: .controlCharacters) == nil,
              scalar?.style != .plain || null == nil else { throw UnsupportedField() }
        return Node(value, .implicit, .doubleQuoted)
    }

    func text(_ key: String) throws -> String? {
        guard let node = self[key] else { return nil }
        let value = try node.cleanScalar().scalar?.string
        return value == "" ? nil : value
    }

    func required(_ key: String) throws -> String {
        guard let value = try text(key) else { throw UnsupportedField() }
        return value
    }

    func secret(_ key: String) throws -> Node {
        Node(try required(key), .implicit, .doubleQuoted)
    }

    func requireOff(_ keys: [String]) throws {
        for key in keys where self[key] != nil {
            guard self[key]?.bool == false else { throw UnsupportedField() }
        }
    }
}
