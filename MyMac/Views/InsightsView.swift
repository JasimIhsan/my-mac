import AppKit
import SwiftUI

/// "What's inside" breakdown plus the removable items, switched with a segmented control.
struct InsightsAndItemsView: View {
    let state: CategoryState

    enum Tab: Hashable { case breakdown, removable }
    @State private var tab: Tab = .breakdown

    private var removableBytes: Int64 { state.items.filter(\.isCleanable).reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("What's inside").tag(Tab.breakdown)
                Text("Removable (\(state.items.count) · \(ByteFormat.string(removableBytes)))").tag(Tab.removable)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal).padding(.bottom, 8)

            switch tab {
            case .breakdown: InsightList(insights: state.insights, isScanning: state.isScanning)
            case .removable: ItemTable(items: state.items, showCategory: false)
            }
        }
    }
}

struct InsightList: View {
    let insights: [StorageInsight]
    let isScanning: Bool

    private var largest: Int64 { insights.compactMap(\.size).max() ?? 1 }

    var body: some View {
        List {
            ForEach(insights) { insight in
                if insight.children.isEmpty {
                    InsightRow(insight: insight, largest: largest)
                } else {
                    DisclosureGroup {
                        ForEach(insight.children) { child in
                            InsightRow(insight: child, largest: insight.size ?? largest, compact: true)
                        }
                    } label: {
                        InsightRow(insight: insight, largest: largest)
                    }
                }
            }
        }
        .overlay {
            if insights.isEmpty {
                if isScanning { ProgressView("Measuring…") } else { Text("Nothing measured yet").foregroundStyle(.secondary) }
            }
        }
    }
}

struct InsightRow: View {
    let insight: StorageInsight
    let largest: Int64
    var compact = false

    private var fraction: Double {
        guard let size = insight.size, largest > 0 else { return 0 }
        return min(1, Double(size) / Double(largest))
    }

    private var handlingColor: Color {
        switch insight.handling {
        case .removableHere: return .green
        case .otherCategory: return .blue
        case .automatic, .manual: return .secondary
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(insight.title).font(compact ? .callout : .body.weight(.medium))
                    if !compact {
                        Text(insight.handling.label)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .foregroundStyle(handlingColor)
                            .background(handlingColor.opacity(0.15), in: Capsule())
                    }
                }
                Text(insight.explanation)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(compact ? 1 : 3)
                    .truncationMode(.middle)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(handlingColor.opacity(0.7)).frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: 4)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 4) {
                Text(insight.sizeText).monospacedDigit().font(compact ? .callout : .body.weight(.semibold))
                    .help(insight.sizeIsPartial ? "Some folders couldn't be read without Full Disk Access." : "")
                if let path = insight.path {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([path])
                    }
                    .buttonStyle(.link).font(.caption)
                }
            }
            .frame(minWidth: 90, alignment: .trailing)
        }
        .padding(.vertical, compact ? 2 : 4)
    }
}
