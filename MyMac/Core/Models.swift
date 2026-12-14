import Foundation

/// How risky it is to remove an item.
enum RiskLevel: Int, Codable, Comparable, CaseIterable, Sendable {
    case safe = 0
    case caution = 1
    case danger = 2

    static func < (lhs: RiskLevel, rhs: RiskLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    var label: String {
        switch self {
        case .safe: return "Safe"
        case .caution: return "Check first"
        case .danger: return "Risky"
        }
    }
}

/// A plain "is it OK to remove this right now" verdict, shown for Docker resources.
enum SafetyStatus: Hashable, Sendable {
    case safe(String)
    case unsafe(String)

    var isSafe: Bool { if case .safe = self { return true } else { return false } }
    var reason: String {
        switch self {
        case .safe(let r), .unsafe(let r): return r
        }
    }
}

/// What has to happen to remove an item. Cleaners interpret these through `CleanerEnvironment`.
enum CleanAction: Hashable, Sendable {
    /// Delete a file or folder (Trash or permanent, per settings) after validation.
    case delete(URL)
    /// Delete several paths that belong together (e.g. an emulator's .avd folder and its .ini file).
    case deletePaths([URL])
    /// Run a tool. If the tool isn't installed and `fallbackDelete` is set, delete that path instead.
    /// `measure` is re-measured afterwards to work out how much was actually freed.
    case shell(tool: String, args: [String], fallbackDelete: URL?, measure: URL?)
}

struct CleanItem: Identifiable, Hashable, Sendable {
    let id: String
    let cleanerID: String
    var name: String
    var detail: String
    var size: Int64
    var lastModified: Date?
    var risk: RiskLevel
    var action: CleanAction
    /// Selected automatically after a scan.
    var preselected: Bool = false
    /// The shown size can overstate what is freed (hard links, shared layers).
    var sizeIsApproximate: Bool = false
    var note: String?
    /// Docker-style safe/unsafe verdict.
    var safety: SafetyStatus?
    /// If set, the item is shown but can't be selected.
    var blockedReason: String?

    var isCleanable: Bool { blockedReason == nil }

    /// True when removing the item goes through the file system (and so through the Trash setting).
    var isFileDeletion: Bool {
        switch action {
        case .delete, .deletePaths: return true
        case .shell: return false
        }
    }
}

struct CleanFailure: Hashable, Sendable {
    let itemName: String
    let message: String
}

struct CleanResult: Sendable {
    var dryRun: Bool
    /// Whether deleted files went to the Trash (false: removed permanently).
    var useTrash = true
    var freedBytes: Int64 = 0
    var cleaned: [CleanItem] = []
    var failures: [CleanFailure] = []

    mutating func merge(_ other: CleanResult) {
        freedBytes += other.freedBytes
        cleaned += other.cleaned
        failures += other.failures
    }
}

/// A message a cleaner wants to show above its items (e.g. "Docker isn't running").
struct CleanerNotice: Hashable, Sendable {
    enum Kind: Sendable { case info, warning, error }
    var kind: Kind
    var title: String
    var message: String
}

enum CleanerError: LocalizedError {
    case pathRejected(String)
    case toolFailed(String)
    /// A failure already written for the user, with its developer detail.
    case failed(UserMessage)
    case notImplemented

    var errorDescription: String? {
        switch self {
        case .pathRejected(let m): return "Refused: \(m)"
        case .toolFailed(let m): return m
        case .failed(let m): return m.text
        case .notImplemented: return "This cleaner isn't implemented yet."
        }
    }
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        return f.string(fromByteCount: bytes)
    }
}
