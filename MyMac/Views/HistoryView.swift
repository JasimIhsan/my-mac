import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var history: CleaningHistory
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("History").font(.title2.bold())
                    Text("Freed in total: \(ByteFormat.string(history.totalFreed))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clear History") { confirmClear = true }
                    .disabled(history.entries.isEmpty)
            }
            .padding()

            List {
                ForEach(history.entries) { entry in
                    DisclosureGroup {
                        ForEach(entry.items, id: \.self) { item in
                            HStack {
                                Text(item.category).foregroundStyle(.secondary).frame(width: 140, alignment: .leading)
                                Text(item.name)
                                Spacer()
                                Text(ByteFormat.string(item.size)).monospacedDigit()
                            }
                            .font(.callout)
                        }
                        ForEach(entry.failures, id: \.self) { failure in
                            Label(failure, systemImage: "xmark.circle").foregroundStyle(.red).font(.callout)
                        }
                    } label: {
                        HStack {
                            Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                            if entry.dryRun {
                                Text("Dry run").font(.caption).padding(.horizontal, 5)
                                    .background(.blue.opacity(0.15), in: Capsule())
                            }
                            Spacer()
                            Text("\(entry.items.count) items").foregroundStyle(.secondary)
                            Text(ByteFormat.string(entry.freedBytes)).monospacedDigit().bold()
                        }
                    }
                }
            }
            .overlay {
                if history.entries.isEmpty { Text("No cleanups yet").foregroundStyle(.secondary) }
            }
        }
        .confirmationDialog("Clear the cleaning history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { history.clear() }
        }
    }
}
