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
            HStack {
                Toggle("Errors only", isOn: $errorsOnly)
                Spacer()
                Button("Copy All") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(log.plainText, forType: .string)
                }
                Button("Clear") { log.clear() }
            }
            .padding(8)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(shown) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(entry.date.formatted(date: .omitted, time: .standard))
                                    .foregroundStyle(.tertiary)
                                Text(entry.text)
                                    .foregroundStyle(color(entry.kind))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.system(.caption, design: .monospaced))
                            .id(entry.id)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: log.entries.count) { _ in
                    if let last = shown.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private func color(_ kind: LogEntry.Kind) -> Color {
        switch kind {
        case .command: return .accentColor
        case .stdout: return .primary
        case .stderr: return .orange
        case .info: return .secondary
        case .error: return .red
        }
    }
}
