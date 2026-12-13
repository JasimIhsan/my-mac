import SwiftUI

/// The categories of junk, biggest first. Click one to see and choose its items.
struct JunkFilesView: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var navigator: Navigator

    private var cleaners: [any Cleaner] {
        model.cleaners.sorted { bytes($0.id) > bytes($1.id) }
    }

    private func bytes(_ id: String) -> Int64 { model.states[id]?.cleanableBytes ?? 0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summary
                VStack(spacing: 6) {
                    ForEach(cleaners, id: \.id) { cleaner in
                        CategoryLink(cleaner: cleaner, state: model.states[cleaner.id] ?? CategoryState()) {
                            navigator.go(.junk(cleaner.id))
                        }
                    }
                }
                if !model.allItems.isEmpty {
                    Button("See all \(model.allItems.count) items in one list") { navigator.go(.junk(Navigator.allItems)) }
                        .buttonStyle(LinkButtonStyle())
                }
            }
            .padding(Theme.margin)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.isScanning ? "Scanning your Mac…" : "\(ByteFormat.string(model.totalReclaimable)) can be freed")
                        .font(Theme.title)
                    Text(model.isScanning
                         ? "Sizes appear as each category finishes."
                         : "\(ByteFormat.string(model.safeBytes)) of it is safe to remove in one go.")
                        .font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { model.smartClean() } label: { Label("Clean Safe Items…", systemImage: "sparkles") }
                    .buttonStyle(PrimaryButtonStyle(large: true))
                    .disabled(model.isScanning || model.isCleaning || model.safeItems.isEmpty)
                    .help("Selects only Safe items and shows them before anything is removed")
            }
            if model.isScanning {
                MeterBar(fraction: model.scanProgress, height: 8)
            } else {
                SegmentBar(segments: cleaners.map {
                    SegmentBar.Segment(id: $0.id, value: Double(bytes($0.id)), color: Theme.color(forCategory: $0.id))
                }, height: 8)
            }
        }
        .card(padding: 18)
    }
}

private struct CategoryLink: View {
    let cleaner: any Cleaner
    let state: CategoryState
    let action: () -> Void

    private var warning: CleanerNotice? { state.notice.flatMap { $0.kind == .info ? nil : $0 } }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconChip(systemName: cleaner.icon, color: Theme.color(forCategory: cleaner.id), size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cleaner.name).font(Theme.headline)
                    Text(warning?.title ?? cleaner.description)
                        .font(Theme.caption).foregroundStyle(warning == nil ? Theme.textSecondary : Theme.caution)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if state.isScanning {
                    ProgressView().controlSize(.small)
                } else if !cleaner.isImplemented {
                    Text("Soon").font(Theme.caption).foregroundStyle(Theme.textTertiary)
                } else {
                    Text(ByteFormat.string(state.cleanableBytes)).font(Theme.number(14))
                        .foregroundStyle(state.cleanableBytes > 0 ? Theme.textPrimary : Theme.textTertiary)
                }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .buttonStyle(CardButtonStyle(padding: 12))
    }
}
