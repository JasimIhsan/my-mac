import SwiftUI

extension RiskLevel {
    var color: Color {
        switch self {
        case .safe: return .green
        case .caution: return .orange
        case .danger: return .red
        }
    }
}

struct RiskBadge: View {
    let risk: RiskLevel
    var body: some View {
        Text(risk.label)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(risk.color)
            .background(risk.color.opacity(0.15), in: Capsule())
    }
}

struct SafetyBadge: View {
    let safety: SafetyStatus
    var body: some View {
        let color: Color = safety.isSafe ? .green : .red
        Label(safety.isSafe ? "Safe" : "Unsafe", systemImage: safety.isSafe ? "checkmark.shield" : "exclamationmark.shield")
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .help(safety.reason)
    }
}

struct Banner: View {
    enum Style { case info, warning, error }
    let style: Style
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?
    var onDismiss: (() -> Void)?

    private var color: Color {
        switch style {
        case .info: return .blue
        case .warning: return .orange
        case .error: return .red
        }
    }
    private var icon: String {
        switch style {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
            if let actionTitle, let action { Button(actionTitle, action: action) }
            if let onDismiss {
                Button(action: onDismiss) { Image(systemName: "xmark") }.buttonStyle(.borderless)
            }
        }
        .padding(10)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(color.opacity(0.3)))
    }
}

extension CleanerNotice.Kind {
    var bannerStyle: Banner.Style {
        switch self {
        case .info: return .info
        case .warning: return .warning
        case .error: return .error
        }
    }
}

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
