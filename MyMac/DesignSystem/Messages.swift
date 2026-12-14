import SwiftUI

/// The technical detail behind a message, folded away under "Details". Developer builds only:
/// in release builds this view is empty.
struct TechnicalDetail: View {
    let detail: String?
    @State private var open = false

    var body: some View {
        if AppEnvironment.isDeveloperBuild, let detail, !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                        Text("Developer details")
                    }
                    .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                }
                .buttonStyle(.plain)
                if open {
                    HStack(alignment: .top) {
                        Text(detail)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.textSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button { Pasteboard.copy(detail) } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(GhostIconButtonStyle()).help("Copy")
                    }
                    .padding(8)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
        }
    }
}

/// A one-line status message (success or failure) with the developer detail under it.
struct MessageLine: View {
    let message: UserMessage

    private var color: Color {
        switch message.kind {
        case .success: return Theme.safe
        case .info: return Theme.info
        case .warning: return Theme.caution
        case .failure: return Theme.danger
        }
    }
    private var icon: String {
        switch message.kind {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failure: return "xmark.octagon.fill"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label { Text(message.text).foregroundStyle(Theme.textSecondary) } icon: { Image(systemName: icon).foregroundStyle(color) }
                .font(Theme.caption)
            TechnicalDetail(detail: message.detail)
        }
    }
}

/// Shown in place of a feature when the tool it needs isn't installed: what's missing, how to get it,
/// and a way to check again.
struct MissingToolView: View {
    let command: String
    let feature: String
    var retry: (() -> Void)?

    private var tool: ToolCatalog.Tool? { ToolCatalog.tool(for: command) }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "shippingbox").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.textTertiary)
            Text("\(tool?.name ?? command) isn't installed").font(Theme.headline).foregroundStyle(Theme.textSecondary)
            Text("\(feature) needs \(tool?.name ?? command). \(tool?.installHint ?? "")")
                .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center).frame(maxWidth: 360)
            HStack(spacing: 8) {
                if let url = tool?.url {
                    Button("How to Install") { NSWorkspace.shared.open(url) }.buttonStyle(SecondaryButtonStyle())
                }
                if let retry { Button("Check Again", action: retry).buttonStyle(SecondaryButtonStyle()) }
            }
            .padding(.top, 2)
            TechnicalDetail(detail: "Looked for `\(command)` in:\n" + ShellRunner.searchPaths.joined(separator: "\n"))
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }
}
