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
                Text("Removable · \(state.items.count) items · \(ByteFormat.string(removableBytes))").tag(Tab.removable)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.margin).padding(.bottom, 12)

            switch tab {
            case .breakdown: InsightList(insights: state.insights, isScanning: state.isScanning)
            case .removable: ItemList(items: state.items, showCategory: false)
            }
        }
    }
}

struct InsightList: View {
    let insights: [StorageInsight]
    let isScanning: Bool

    private var largest: Int64 { insights.compactMap(\.size).max() ?? 1 }

    var body: some View {
        if insights.isEmpty {
            EmptyState(icon: "chart.bar", title: isScanning ? "Measuring…" : "Nothing measured yet", loading: isScanning)
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(insights) { insight in
                        InsightCard(insight: insight, largest: largest)
                    }
                }
                .padding(.horizontal, Theme.margin).padding(.bottom, 16)
            }
        }
    }
}

private struct InsightCard: View {
    let insight: StorageInsight
    let largest: Int64
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                InsightRow(insight: insight, largest: largest)
                if !insight.children.isEmpty {
                    Button { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } } label: {
                        Image(systemName: "chevron.right").rotationEffect(.degrees(expanded ? 90 : 0))
                    }
                    .buttonStyle(GhostIconButtonStyle())
                    .help(expanded ? "Hide details" : "Show what's inside")
                }
            }
            if expanded {
                VStack(spacing: 6) {
                    ForEach(insight.children) { child in
                        InsightRow(insight: child, largest: insight.size ?? largest, compact: true)
                    }
                }
                .padding(.top, 10).padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.stroke).frame(width: 2).padding(.top, 10) }
            }
        }
        .card(padding: 14)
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
        case .removableHere: return Theme.safe
        case .otherCategory: return Theme.accent
        case .automatic, .manual: return Theme.textTertiary
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(insight.title).font(compact ? Theme.body : .system(size: 13.5, weight: .semibold))
                    if !compact { Pill(text: insight.handling.label, color: handlingColor) }
                }
                Text(insight.explanation)
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(compact ? 1 : 3)
                    .truncationMode(.middle)
                MeterBar(fraction: fraction, color: handlingColor, height: compact ? 3 : 5)
            }
            VStack(alignment: .trailing, spacing: 4) {
                Text(insight.sizeText).font(Theme.number(compact ? 12.5 : 15, weight: .semibold))
                    .help(insight.sizeIsPartial ? "Some folders couldn't be read without Full Disk Access." : "")
                if let path = insight.path {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([path]) }
                        .buttonStyle(.plain).font(Theme.caption).foregroundStyle(Theme.accent)
                }
            }
            .frame(minWidth: 96, alignment: .trailing)
        }
    }
}
