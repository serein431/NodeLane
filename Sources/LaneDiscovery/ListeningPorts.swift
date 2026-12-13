import Foundation

/// Passive snapshot. A saved configuration can use the same port as a different running client.
struct ListeningPorts {
    private struct Socket {
        let family: String
        let host: String
        let owner: String
    }
    private var byPort: [Int: [Socket]] = [:]

    static func current() -> ListeningPorts? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        task.arguments = ["-anv", "-p", "tcp"]
        let output = Pipe()
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
        return ListeningPorts(String(decoding: data, as: UTF8.self))
    }

    init(_ output: String) {
        for line in output.split(separator: "\n") where line.contains("LISTEN") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count > 5, fields[0].hasPrefix("tcp"), fields[5] == "LISTEN",
                  let dot = fields[3].lastIndex(of: "."), let port = Int(fields[3].suffix(from: fields[3].index(after: dot))) else { continue }
            let host = String(fields[3][..<dot])
            let owner = fields.dropFirst(6).first(where: { $0.contains(":") })?.split(separator: ":").first?.lowercased() ?? ""
            byPort[port, default: []].append(Socket(family: String(fields[0]), host: host, owner: owner))
        }
    }

    func owners(of entry: ProxyEntry) -> [String] {
        let family = entry.host.contains(":") ? "6" : "4"
        let matches = (byPort[entry.port] ?? []).filter { $0.family.contains(family) }
        let exact = matches.filter { $0.host == entry.host }
        return (exact.isEmpty ? matches.filter { $0.host == "*" } : exact).map(\.owner)
    }
}
