import Foundation

/// A port a process is listening on.
struct ListeningPort: Identifiable, Hashable, Sendable {
    enum Proto: String, Sendable { case tcp = "TCP", udp = "UDP" }

    var proto: Proto
    var port: Int
    /// Every address it's bound to ("*", "127.0.0.1", "::1"…).
    var addresses: [String]
    var pid: Int32
    var command: String

    var id: String { "\(proto.rawValue)-\(port)-\(pid)" }
    var isLocalOnly: Bool { addresses.allSatisfy { $0 == "127.0.0.1" || $0 == "::1" || $0 == "localhost" } }
    var addressText: String { addresses.contains("*") ? "All interfaces" : addresses.joined(separator: ", ") }
}

/// A running Docker container and the host ports it publishes.
struct DockerContainer: Hashable, Sendable {
    var id: String
    var name: String
    var image: String
    var hostPorts: Set<Int>
}

enum PortScanner {
    /// Ports in this range are usually development servers, databases and tools.
    static let devPortRange = 1024...49151

    // MARK: lsof

    /// Arguments for listening TCP sockets, in lsof's field format.
    static let tcpArguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcPn"]
    /// Arguments for UDP sockets.
    static let udpArguments = ["-nP", "-iUDP", "-F", "pcPn"]

    /// Parses `lsof -F pcPn` output. UDP sockets connected to a peer ("a->b") aren't listening, so they're skipped.
    static func parseLsof(_ output: String) -> [ListeningPort] {
        var result: [String: ListeningPort] = [:]
        var pid: Int32?
        var command = ""
        var proto: ListeningPort.Proto?

        for line in output.split(whereSeparator: \.isNewline) {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p": pid = Int32(value); command = ""; proto = nil
            case "c": command = value
            case "f": proto = nil
            case "P": proto = ListeningPort.Proto(rawValue: value.uppercased())
            case "n":
                guard let pid, let proto, !value.contains("->"), let (address, port) = splitAddress(value) else { continue }
                let key = "\(proto.rawValue)-\(port)-\(pid)"
                if var existing = result[key] {
                    if !existing.addresses.contains(address) { existing.addresses.append(address) }
                    result[key] = existing
                } else {
                    result[key] = ListeningPort(proto: proto, port: port, addresses: [address], pid: pid, command: command)
                }
            default: continue
            }
        }
        return result.values.sorted { ($0.port, $0.proto.rawValue, $0.pid) < ($1.port, $1.proto.rawValue, $1.pid) }
    }

    /// "127.0.0.1:5432" → ("127.0.0.1", 5432); "[::1]:3000" → ("::1", 3000); "*:*" → nil.
    static func splitAddress(_ name: String) -> (String, Int)? {
        guard let colon = name.lastIndex(of: ":") else { return nil }
        guard let port = Int(name[name.index(after: colon)...]), port > 0 else { return nil }
        var address = String(name[..<colon])
        if address.hasPrefix("["), address.hasSuffix("]") { address = String(address.dropFirst().dropLast()) }
        return (address.isEmpty ? "*" : address, port)
    }

    // MARK: Docker

    static let dockerArguments = ["ps", "--format", "{{.ID}}\t{{.Names}}\t{{.Image}}\t{{.Ports}}"]

    static func parseDockerPs(_ output: String) -> [DockerContainer] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3, !parts[0].isEmpty else { return nil }
            let ports = parts.count >= 4 ? publishedPorts(parts[3]) : []
            return DockerContainer(id: parts[0], name: parts[1], image: parts[2], hostPorts: ports)
        }
    }

    /// Host ports from Docker's Ports column: "0.0.0.0:5432->5432/tcp, :::8000-8001->8000-8001/tcp, 6379/tcp".
    static func publishedPorts(_ column: String) -> Set<Int> {
        var ports = Set<Int>()
        for entry in column.components(separatedBy: ", ") {
            guard let arrow = entry.range(of: "->") else { continue }   // "6379/tcp" isn't published
            let host = entry[..<arrow.lowerBound]
            guard let colon = host.lastIndex(of: ":") else { continue }
            let spec = host[host.index(after: colon)...]
            let bounds = spec.split(separator: "-").compactMap { Int($0) }
            if bounds.count == 2, bounds[0] <= bounds[1], bounds[1] - bounds[0] < 1000 {
                ports.formUnion(bounds[0]...bounds[1])
            } else if let single = bounds.first {
                ports.insert(single)
            }
        }
        return ports
    }

    // MARK: macOS's own ports

    /// Why a well-known macOS process is listening, and what to do about it.
    static func systemNote(port: Int, command: String) -> String? {
        switch (command, port) {
        case ("ControlCenter", 5000), ("ControlCenter", 7000):
            return "macOS AirPlay Receiver. To free this port, turn off AirPlay Receiver in System Settings → General → AirDrop & Handoff."
        case ("rapportd", _):
            return "Continuity and Handoff between your Apple devices."
        case ("sharingd", _):
            return "AirDrop and sharing."
        case ("mDNSResponder", _), (_, 5353):
            return "Bonjour: finds printers and other devices on the network."
        case ("identityservicesd", _):
            return "iMessage and FaceTime."
        default:
            return nil
        }
    }

    static func isLikelyHTTP(_ port: ListeningPort) -> Bool {
        guard port.proto == .tcp else { return false }
        let known: Set<Int> = [80, 443, 3000, 3001, 4000, 4200, 5000, 5173, 5174, 8000, 8008, 8080, 8081, 8443, 8888, 9000]
        return known.contains(port.port) || (3000...9999).contains(port.port)
    }
}
