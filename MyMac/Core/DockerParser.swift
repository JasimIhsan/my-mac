import Foundation

/// Parsed output of `docker system df -v --format '{{json .}}'` (or the plain text summary as a fallback).
struct DockerDiskUsage: Equatable, Sendable {
    struct Image: Equatable, Sendable {
        var id: String
        var repository: String
        var tag: String
        var size: Int64
        var uniqueSize: Int64
        var sharedSize: Int64
        var containers: Int
        var createdAt: Date?

        var isDangling: Bool { repository == "<none>" && tag == "<none>" }
        var displayName: String { isDangling ? "<untagged> " + shortID : "\(repository):\(tag)" }
        var shortID: String {
            let raw = id.hasPrefix("sha256:") ? String(id.dropFirst(7)) : id
            return String(raw.prefix(12))
        }
    }

    struct Container: Equatable, Sendable {
        var id: String
        var name: String
        var image: String
        var state: String
        var status: String
        var size: Int64
        var createdAt: Date?
        var isRunning: Bool { ["running", "restarting", "paused"].contains(state.lowercased()) }
    }

    struct Volume: Equatable, Sendable {
        var name: String
        var links: Int
        var size: Int64
        var isAnonymous: Bool
    }

    struct BuildCacheEntry: Equatable, Sendable {
        var id: String
        var size: Int64
        var inUse: Bool
        var shared: Bool
        var lastUsed: Date?
    }

    /// One row of the text summary (`docker system df`), used when JSON isn't available.
    struct SummaryRow: Equatable, Sendable {
        var type: String
        var total: Int
        var active: Int
        var size: Int64
        var reclaimable: Int64
    }

    var images: [Image] = []
    var containers: [Container] = []
    var volumes: [Volume] = []
    var buildCache: [BuildCacheEntry] = []
    var summary: [SummaryRow] = []

    var buildCacheReclaimable: Int64 {
        buildCache.filter { !$0.inUse && !$0.shared }.reduce(0) { $0 + $1.size }
    }
}

enum DockerParser {
    enum ParseError: Error { case invalidJSON, unexpectedFormat }

    static func parseVerboseJSON(_ text: String) throws -> DockerDiskUsage {
        // Some versions print one JSON object; take the first non-empty line that parses.
        let candidate = text.split(whereSeparator: \.isNewline).map(String.init)
            .first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("{") } ?? text
        guard let data = candidate.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ParseError.invalidJSON
        }
        guard root["Images"] != nil || root["Containers"] != nil || root["Volumes"] != nil else {
            throw ParseError.unexpectedFormat
        }

        var usage = DockerDiskUsage()
        for obj in root["Images"] as? [[String: Any]] ?? [] {
            usage.images.append(.init(
                id: str(obj["ID"]),
                repository: str(obj["Repository"], default: "<none>"),
                tag: str(obj["Tag"], default: "<none>"),
                size: bytes(obj["Size"]),
                uniqueSize: bytes(obj["UniqueSize"]),
                sharedSize: bytes(obj["SharedSize"]),
                containers: int(obj["Containers"]),
                createdAt: date(obj["CreatedAt"])))
        }
        for obj in root["Containers"] as? [[String: Any]] ?? [] {
            usage.containers.append(.init(
                id: str(obj["ID"]),
                name: str(obj["Names"]),
                image: str(obj["Image"]),
                state: str(obj["State"]),
                status: str(obj["Status"]),
                size: bytes(obj["Size"]),
                createdAt: date(obj["CreatedAt"])))
        }
        for obj in root["Volumes"] as? [[String: Any]] ?? [] {
            usage.volumes.append(.init(
                name: str(obj["Name"]),
                links: int(obj["Links"]),
                size: bytes(obj["Size"]),
                isAnonymous: str(obj["Labels"]).contains("com.docker.volume.anonymous")))
        }
        for obj in root["BuildCache"] as? [[String: Any]] ?? [] {
            usage.buildCache.append(.init(
                id: str(obj["ID"]),
                size: bytes(obj["Size"]),
                inUse: bool(obj["InUse"]),
                shared: bool(obj["Shared"]),
                lastUsed: date(obj["LastUsedAt"])))
        }
        return usage
    }

    /// Parses the plain `docker system df` table:
    /// TYPE  TOTAL  ACTIVE  SIZE  RECLAIMABLE
    /// Images  31  20  11.79GB  2.799GB (23%)
    static func parseSummaryTable(_ text: String) throws -> [DockerDiskUsage.SummaryRow] {
        var rows: [DockerDiskUsage.SummaryRow] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.uppercased().hasPrefix("TYPE") { continue }
            // Columns are separated by 2+ spaces; the type itself may contain one space ("Local Volumes").
            let cols = trimmed.components(separatedBy: "  ").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard cols.count >= 5,
                  let total = Int(cols[1]), let active = Int(cols[2]),
                  let size = SizeParser.parse(cols[3]),
                  let reclaimable = SizeParser.parse(cols[4]) else { continue }
            rows.append(.init(type: cols[0], total: total, active: active, size: size, reclaimable: reclaimable))
        }
        guard !rows.isEmpty else { throw ParseError.unexpectedFormat }
        return rows
    }

    // MARK: Helpers

    private static func str(_ v: Any?, default d: String = "") -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return d
    }
    private static func int(_ v: Any?) -> Int {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) ?? 0 }
        return 0
    }
    private static func bool(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let s = v as? String { return s.lowercased() == "true" }
        return false
    }
    private static func bytes(_ v: Any?) -> Int64 {
        if let n = v as? NSNumber { return n.int64Value }
        if let s = v as? String { return SizeParser.parse(s) ?? 0 }
        return 0
    }

    static func date(_ v: Any?) -> Date? {
        guard var s = v as? String, !s.isEmpty else { return nil }
        // Trim nanoseconds to something DateFormatter handles reliably.
        if let dot = s.firstIndex(of: "."), let space = s[dot...].firstIndex(of: " ") {
            s.removeSubrange(dot..<space)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd HH:mm:ss Z zzz", "yyyy-MM-dd HH:mm:ss Z"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        // "+0000 UTC" style suffixes that zzz can't read: drop the zone name.
        let parts = s.split(separator: " ")
        if parts.count >= 3 {
            f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
            return f.date(from: parts.prefix(3).joined(separator: " "))
        }
        return nil
    }
}
