import SwiftUI

extension CleanItem {
    var sizeText: String { (sizeIsApproximate ? "≈ " : "") + ByteFormat.string(size) }
    var sortDate: Date { lastModified ?? .distantPast }

    /// The file or folder this item is about, for Show in Finder.
    var location: URL? {
        switch action {
        case .delete(let url): return url
        case .deletePaths(let urls): return urls.first
        case let .shell(_, _, fallback, measure): return measure ?? fallback
        }
    }
    var safetySortKey: Int { safety.map { $0.isSafe ? 0 : 1 } ?? -1 }
}

enum DateText {
    static func relative(_ date: Date?) -> String {
        guard let date else { return "—" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }
}
