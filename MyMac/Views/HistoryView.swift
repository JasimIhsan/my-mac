import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var history: CleaningHistory
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "History", subtitle: "Every cleanup and dry run, newest first.",
                       icon: "clock.arrow.circlepath", color: Theme.color(forCategory: "history")) {
                Button("Clear History") { confirmClear = true }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.danger))
                    .disabled(history.entries.isEmpty)
            }
            HStack(spacing: 10) {
                StatTile(label: "Freed in total", value: ByteFormat.string(history.totalFreed), color: Theme.safe,
                         icon: "arrow.down.circle")
                StatTile(label: "Cleanups", value: "\(history.entries.filter { !$0.dryRun }.count)", icon: "sparkles")
                StatTile(label: "Dry runs", value: "\(history.entries.filter(\.dryRun).count)", icon: "eye")
            }
            .padding(.horizontal, 24).padding(.bottom, 14)

            if history.entries.isEmpty {
                EmptyState(icon: "clock", title: "No cleanups yet",
                           message: "When you clean something, it's recorded here.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(history.entries) { entry in HistoryCard(entry: entry) }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 16)
                }
            }
        }
        .confirmationDialog("Clear the cleaning history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { history.clear() }
        }
    }
}

private struct HistoryCard: View {
    let entry: HistoryEntry
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                HStack(spacing: 12) {
                    IconChip(systemName: entry.dryRun ? "eye" : (entry.failures.isEmpty ? "checkmark" : "exclamationmark"),
                             color: entry.dryRun ? Theme.accent : (entry.failures.isEmpty ? Theme.safe : Theme.caution),
                             size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 13, weight: .medium))
                            if entry.dryRun { Pill(text: "Dry run", color: Theme.accent) }
                            if !entry.failures.isEmpty {
                                Pill(text: "\(entry.failures.count) failed", color: Theme.danger)
                            }
                        }
                        Text("\(entry.items.count) item\(entry.items.count == 1 ? "" : "s")")
                            .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Text(ByteFormat.string(entry.freedBytes)).font(Theme.number(15, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary).rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(entry.items, id: \.self) { item in
                        HStack {
                            Text(item.category).foregroundStyle(Theme.textSecondary).frame(width: 140, alignment: .leading)
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(ByteFormat.string(item.size)).font(Theme.number(12, weight: .medium))
                        }
                        .font(Theme.caption)
                    }
                    ForEach(entry.failures, id: \.self) { failure in
                        Label(failure, systemImage: "xmark.circle").foregroundStyle(Theme.danger).font(Theme.caption)
                    }
                }
                .padding(.top, 12).padding(.leading, 42)
            }
        }
        .card(padding: 12)
    }
}
