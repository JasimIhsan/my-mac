import SwiftUI

struct AllItemsView: View {
    @EnvironmentObject var model: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header(title: "All Items", subtitle: "Everything My Mac found, across categories.")
            ItemTable(items: model.allItems, showCategory: true)
        }
    }
}

struct CategoryDetailView: View {
    @EnvironmentObject var model: AppViewModel
    let cleaner: any Cleaner

    var body: some View {
        let state = model.states[cleaner.id] ?? CategoryState()
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                header(title: cleaner.name, subtitle: cleaner.description)
                Spacer()
                Button("Rescan") { model.rescan(only: [cleaner.id]) }
                    .disabled(state.isScanning || !cleaner.isImplemented)
                    .padding(.trailing)
            }
            if let notice = state.notice {
                Banner(style: notice.kind.bannerStyle, title: notice.title, message: notice.message,
                       actionTitle: notice.kind == .info ? nil : "Rescan",
                       action: notice.kind == .info ? nil : { model.rescan(only: [cleaner.id]) })
                    .padding(.horizontal).padding(.bottom, 8)
            }
            if state.isScanning && state.items.isEmpty && state.insights.isEmpty {
                Spacer()
                HStack { Spacer(); ProgressView("Scanning \(cleaner.name)…"); Spacer() }
                Spacer()
            } else if cleaner is InsightProviding {
                InsightsAndItemsView(state: state)
            } else {
                ItemTable(items: state.items, showCategory: false)
            }
        }
    }
}

private func header(title: String, subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.title2.bold())
        Text(subtitle).foregroundStyle(.secondary).font(.callout)
    }
    .padding()
}

struct ItemTable: View {
    @EnvironmentObject var model: AppViewModel
    let items: [CleanItem]
    let showCategory: Bool

    @State private var sortOrder = [KeyPathComparator(\CleanItem.size, order: .reverse)]

    private var sorted: [CleanItem] { items.sorted(using: sortOrder) }
    private var cleanable: [CleanItem] { items.filter(\.isCleanable) }
    private var allSelected: Bool {
        !cleanable.isEmpty && cleanable.allSatisfy { model.selection.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle(isOn: Binding(get: { allSelected },
                                     set: { model.setSelection(cleanable, selected: $0) })) {
                    Text("Select all (\(cleanable.count))")
                }
                .disabled(cleanable.isEmpty)
                Button("Select stale/safe only") {
                    model.setSelection(cleanable, selected: false)
                    model.setSelection(cleanable.filter { $0.preselected }, selected: true)
                }
                .disabled(cleanable.isEmpty)
                .help("Reset to the suggested selection")
                Spacer()
                Text("\(items.count) items").foregroundStyle(.secondary)
            }
            .padding(.horizontal).padding(.bottom, 6)

            Table(sorted, sortOrder: $sortOrder) {
                TableColumn("") { item in
                    Toggle("", isOn: Binding(get: { model.selection.contains(item.id) },
                                             set: { model.setSelected(item, $0) }))
                        .labelsHidden()
                        .disabled(!item.isCleanable)
                        .help(item.blockedReason ?? "")
                }
                .width(24)

                TableColumn("Name", value: \.name) { item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).lineLimit(1)
                        Text(showCategory ? "\(categoryName(item)) · \(item.detail)" : item.detail)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        if let note = item.blockedReason ?? item.note {
                            Text(note).font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                        }
                    }
                    .help(item.detail)
                    .opacity(item.isCleanable ? 1 : 0.6)
                }
                .width(min: 220, ideal: 380)

                TableColumn("Size", value: \.size) { item in
                    Text(item.sizeText).monospacedDigit()
                }
                .width(min: 70, ideal: 90)

                TableColumn("Last Modified", value: \.sortDate) { item in
                    Text(DateText.relative(item.lastModified))
                        .foregroundStyle(.secondary)
                        .help(item.lastModified?.formatted(date: .abbreviated, time: .shortened) ?? "")
                }
                .width(min: 90, ideal: 110)

                TableColumn("Risk", value: \.risk) { item in
                    RiskBadge(risk: item.risk)
                }
                .width(70)

                TableColumn("Status", value: \.safetySortKey) { item in
                    if let safety = item.safety { SafetyBadge(safety: safety) }
                }
                .width(80)
            }
            .overlay {
                if items.isEmpty {
                    Text("Nothing here").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func categoryName(_ item: CleanItem) -> String {
        model.cleaner(item.cleanerID)?.name ?? item.cleanerID
    }
}
