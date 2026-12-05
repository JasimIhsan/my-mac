import Foundation

/// One part of a storage breakdown: what it is, how big, and who can free it.
struct StorageInsight: Identifiable, Hashable, Sendable {
    enum Handling: Hashable, Sendable {
        /// Items in this category remove it.
        case removableHere
        /// Another My Mac category handles it (e.g. "Docker").
        case otherCategory(String)
        /// macOS frees or manages it on its own.
        case automatic
        /// Belongs to apps or to you; manage it in the app or by hand.
        case manual

        var label: String {
            switch self {
            case .removableHere: return "Removable here"
            case .otherCategory(let name): return "See \(name)"
            case .automatic: return "Managed by macOS"
            case .manual: return "Manage in the app"
            }
        }
    }

    var id: String
    var title: String
    var explanation: String
    var path: URL?
    /// nil when it couldn't be measured.
    var size: Int64?
    /// Some folders inside couldn't be read, so the real size is larger.
    var sizeIsPartial = false
    /// True when the size is an estimate from a tool rather than a measurement.
    var sizeIsEstimate = false
    var handling: Handling
    var children: [StorageInsight] = []

    var sizeText: String {
        guard let size else { return "Unknown" }
        return (sizeIsEstimate ? "≈ " : "") + ByteFormat.string(size) + (sizeIsPartial ? "+" : "")
    }
}

/// A cleaner that also explains what a part of the disk contains.
protocol InsightProviding {
    var insights: [StorageInsight] { get }
}

final class InsightBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [StorageInsight] = []
    var insights: [StorageInsight] {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}
