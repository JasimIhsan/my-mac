import AppKit
import SwiftUI

struct LogView: View {
    @EnvironmentObject var log: LogStore
    @State private var errorsOnly = false

    private var shown: [LogEntry] {
        errorsOnly ? log.entries.filter { $0.kind == .error || $0.kind == .stderr } : log.entries
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Toggle("Errors only", isOn: $errorsOnly).toggleStyle(.switch).controlSize(.small)
                Spacer()
                Button("Copy All") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(log.plainText, forType: .string)
                }
                .buttonStyle(SecondaryButtonStyle())
                Button("Clear") { log.clear() }.buttonStyle(SecondaryButtonStyle(tint: Theme.danger))
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Theme.card)
            Rectangle().fill(Theme.stroke).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(shown) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(entry.date.formatted(date: .omitted, time: .standard))
                                    .foregroundStyle(Theme.textTertiary)
                                Text(entry.text)
                                    .foregroundStyle(color(entry.kind))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.system(.caption, design: .monospaced))
                            .id(entry.id)
                        }
                    }
                    .padding(12)
                }
                .background(Theme.inset)
                .onChange(of: log.entries.count) { _ in
                    if let last = shown.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private func color(_ kind: LogEntry.Kind) -> Color {
        switch kind {
        case .command: return Theme.accent
        case .stdout: return .primary
        case .stderr: return Theme.caution
        case .info: return Theme.textSecondary
        case .error: return Theme.danger
        }
    }
}
