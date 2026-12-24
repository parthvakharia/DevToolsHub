import Foundation

/// A process listening on a TCP port.
public struct ListeningPort: Equatable, Hashable, Sendable, Identifiable {
    public let port: Int
    public let pid: Int32
    public let command: String
    public let user: String
    /// Such as 127.0.0.1, ::1 or * for every address.
    public let addresses: [String]

    public var id: String { "\(pid):\(port)" }

    /// Only reachable from this Mac.
    public var isLocalOnly: Bool {
        !addresses.isEmpty && addresses.allSatisfy { ["127.0.0.1", "::1", "[::1]", "localhost"].contains($0) }
    }
}

public enum PortList {
    /// The arguments for `/usr/sbin/lsof`: listening TCP sockets, numeric, in field form.
    public static let lsofArguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcLn"]

    /// Reads `lsof -F pcLn` output. Each process starts with p (pid), then c (command), L (user),
    /// then an f line and n line (address:port) for each socket.
    public static func parse(_ output: String) -> [ListeningPort] {
        struct Key: Hashable { let pid: Int32; let port: Int }
        var order: [Key] = []
        var found: [Key: (command: String, user: String, addresses: [String])] = [:]
        var pid: Int32?
        var command = ""
        var user = ""
        for line in output.split(whereSeparator: \.isNewline) {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p":
                pid = Int32(value)
                command = ""
                user = ""
            case "c": command = value
            case "L": user = value
            case "n":
                guard let pid, let (address, port) = split(value) else { continue }
                let key = Key(pid: pid, port: port)
                if found[key] == nil {
                    order.append(key)
                    found[key] = (command, user, [])
                }
                if !(found[key]?.addresses.contains(address) ?? true) {
                    found[key]?.addresses.append(address)
                }
            default: continue
            }
        }
        return order.compactMap { key in
            found[key].map { ListeningPort(port: key.port, pid: key.pid, command: $0.command, user: $0.user, addresses: $0.addresses) }
        }
        .sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    /// "127.0.0.1:3000", "*:8080" or "[::1]:5432" into address and port.
    static func split(_ name: String) -> (String, Int)? {
        // A connection would be "a:1->b:2", but we only ask for listening sockets.
        let name = name.split(separator: "-").first.map(String.init) ?? name
        guard let colon = name.lastIndex(of: ":"), let port = Int(name[name.index(after: colon)...]), (0...65535).contains(port) else { return nil }
        var address = String(name[..<colon])
        if address.hasPrefix("["), address.hasSuffix("]") { address = String(address.dropFirst().dropLast()) }
        return (address, port)
    }

    /// Whether a search like "3000", ":3000", "node" or "postgres" matches.
    public static func matches(_ entry: ListeningPort, query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return true }
        let digits = query.hasPrefix(":") ? String(query.dropFirst()) : query
        if let port = Int(digits) { return String(entry.port).hasPrefix(String(port)) || entry.pid == Int32(port) }
        return entry.command.lowercased().contains(query) || entry.user.lowercased().contains(query)
    }
}
