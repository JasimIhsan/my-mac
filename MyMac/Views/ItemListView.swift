import AppKit
import SwiftUI

struct AllItemsView: View {
    @EnvironmentObject var model: AppViewModel

    var body: some View {
        let cleanable = model.allItems.filter(\.isCleanable)
        let safeBytes = cleanable.filter { $0.risk == .safe }.reduce(Int64(0)) { $0 + $1.size }
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "All Items", subtitle: "Everything My Mac found, across every category.",
                       icon: "square.stack.3d.up.fill", color: Theme.accent)
            HStack(spacing: 10) {
                StatTile(label: "Reclaimable", value: ByteFormat.string(model.totalReclaimable), icon: "externaldrive")
                StatTile(label: "Safe to remove", value: ByteFormat.string(safeBytes), color: Theme.safe,
                         icon: "checkmark.shield")
                StatTile(label: "Items", value: "\(model.allItems.count)", icon: "square.stack")
                StatTile(label: "Selected", value: ByteFormat.string(model.selectedBytes), color: Theme.accent,
                         icon: "checkmark.circle")
            }
            .padding(.horizontal, 24).padding(.bottom, 14)
            ItemList(items: model.allItems, showCategory: true)
        }
    }
}

struct CategoryDetailView: View {
    @EnvironmentObject var model: AppViewModel
    let cleaner: any Cleaner

    var body: some View {
        let state = model.states[cleaner.id] ?? CategoryState()
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: cleaner.name, subtitle: cleaner.description, icon: cleaner.icon,
                       color: Theme.color(forCategory: cleaner.id)) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(ByteFormat.string(state.cleanableBytes)).font(Theme.number(22))
                        .foregroundStyle(Theme.color(forCategory: cleaner.id))
                    Text("reclaimable").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
                .padding(.trailing, 6)
                Button { model.rescan(only: [cleaner.id]) } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(state.isScanning || !cleaner.isImplemented)
            }
            if let notice = state.notice {
                Banner(style: notice.kind.bannerStyle, title: notice.title, message: notice.message,
                       actionTitle: notice.kind == .info ? nil : "Rescan",
                       action: notice.kind == .info ? nil : { model.rescan(only: [cleaner.id]) })
                    .padding(.horizontal, 24).padding(.bottom, 12)
            }
            if state.isScanning && state.items.isEmpty && state.insights.isEmpty {
                EmptyState(icon: cleaner.icon, title: "Scanning \(cleaner.name)…", loading: true)
            } else if cleaner is InsightProviding {
                InsightsAndItemsView(state: state)
            } else {
                ItemList(items: state.items, showCategory: false)
            }
        }
    }
}

/// The items of one or all categories as selectable rows, with search and sorting.
struct ItemList: View {
    @EnvironmentObject var model: AppViewModel
    let items: [CleanItem]
    let showCategory: Bool

    enum Sort: String, CaseIterable, Identifiable {
        case size = "Size", name = "Name", date = "Last Modified", risk = "Risk"
        var id: String { rawValue }
    }
    @State private var sort: Sort = .size
    @State private var search = ""

    private var cleanable: [CleanItem] { items.filter(\.isCleanable) }
    private var allSelected: Bool {
        !cleanable.isEmpty && cleanable.allSatisfy { model.selection.contains($0.id) }
    }

    private var shown: [CleanItem] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = query.isEmpty ? items : items.filter {
            $0.name.lowercased().contains(query) || $0.detail.lowercased().contains(query)
                || categoryName($0).lowercased().contains(query)
        }
        switch sort {
        case .size: return filtered.sorted { $0.size > $1.size }
        case .name: return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .date: return filtered.sorted { $0.sortDate > $1.sortDate }
        case .risk: return filtered.sorted { ($0.risk, $1.size) < ($1.risk, $0.size) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            controls.padding(.horizontal, 24).padding(.bottom, 10)
            if items.isEmpty {
                EmptyState(icon: "checkmark.seal", title: "Nothing to clean here",
                           message: "Rescan after you've built or installed something.")
            } else if shown.isEmpty {
                EmptyState(icon: "magnifyingglass", title: "No matches", message: "Nothing matches “\(search)”.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(shown) { item in
                            ItemRow(item: item, showCategory: showCategory,
                                    categoryName: categoryName(item),
                                    categoryIcon: model.cleaner(item.cleanerID)?.icon ?? "folder")
                        }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 16)
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            CheckCircle(isOn: allSelected, enabled: !cleanable.isEmpty) {
                model.setSelection(cleanable, selected: !allSelected)
            }
            Text("Select all (\(cleanable.count))").font(Theme.body).foregroundStyle(Theme.textSecondary)
            Button("Suggested") {
                model.setSelection(cleanable, selected: false)
                model.setSelection(cleanable.filter { $0.preselected }, selected: true)
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(cleanable.isEmpty)
            .help("Select only stale or safe items")
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                TextField("Search", text: $search).textFieldStyle(.plain).font(Theme.body)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 200, height: Theme.controlHeight)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)
                .strokeBorder(Theme.strongStroke))
            Menu {
                Picker("Sort by", selection: $sort) {
                    ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(sort.rawValue, systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .font(Theme.body)
            .help("Sort by")
        }
    }

    private func categoryName(_ item: CleanItem) -> String {
        model.cleaner(item.cleanerID)?.name ?? item.cleanerID
    }
}

/// One item: checkbox, what it is, its risk, age and size, and a remove button.
struct ItemRow: View {
    @EnvironmentObject var model: AppViewModel
    let item: CleanItem
    let showCategory: Bool
    let categoryName: String
    let categoryIcon: String
    @State private var hovering = false

    var body: some View {
        let selected = model.selection.contains(item.id)
        let color = Theme.color(forCategory: item.cleanerID)
        HStack(spacing: 12) {
            CheckCircle(isOn: selected, enabled: item.isCleanable) { model.setSelected(item, !selected) }
                .help(item.blockedReason ?? "")
            IconChip(systemName: categoryIcon, color: color, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if let safety = item.safety, !safety.isSafe { SafetyBadge(safety: safety) }
                }
                Text(showCategory ? "\(categoryName) · \(item.detail)" : item.detail)
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                    .lineLimit(1).truncationMode(.middle)
                if let note = item.blockedReason ?? item.note {
                    Text(note).font(.system(size: 10.5)).foregroundStyle(Theme.textTertiary).lineLimit(1)
                        .help(note)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            RiskBadge(risk: item.risk)
            Text(DateText.relative(item.lastModified))
                .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                .frame(width: 78, alignment: .trailing)
                .help(item.lastModified?.formatted(date: .abbreviated, time: .shortened) ?? "")
            Text(item.sizeText).font(Theme.number(13, weight: .semibold))
                .frame(width: 84, alignment: .trailing)
            DeleteItemButton(item: item).opacity(hovering ? 1 : 0.45)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(selected ? Theme.accent.opacity(0.08) : (hovering ? Theme.cardHover : Theme.card)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(selected ? Theme.accent.opacity(0.35) : Theme.stroke))
        .opacity(item.isCleanable ? 1 : 0.6)
        .contentShape(Rectangle())
        .onTapGesture { if item.isCleanable { model.setSelected(item, !selected) } }
        .onHover { hovering = $0 }
        .contextMenu { ItemMenu(item: item) }
        .animation(.easeOut(duration: 0.12), value: selected)
    }
}

/// Removes just this one item, through the same confirmation sheet as Clean Selected.
struct DeleteItemButton: View {
    @EnvironmentObject var model: AppViewModel
    let item: CleanItem

    var body: some View {
        Button(role: .destructive) { model.requestClean([item]) } label: {
            Image(systemName: "trash")
        }
        .buttonStyle(GhostIconButtonStyle(tint: item.isCleanable ? Theme.danger : Theme.textTertiary))
        .disabled(!item.isCleanable || model.isCleaning)
        .help(item.blockedReason ?? "Remove \(item.name)…")
        .accessibilityLabel("Remove \(item.name)")
    }
}

/// Right-click menu for a row.
struct ItemMenu: View {
    @EnvironmentObject var model: AppViewModel
    let item: CleanItem

    var body: some View {
        Button("Remove \(item.name)…") { model.requestClean([item]) }
            .disabled(!item.isCleanable || model.isCleaning)
        Button(model.selection.contains(item.id) ? "Deselect" : "Select") { model.toggle(item) }
            .disabled(!item.isCleanable)
        if let url = item.location {
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
        }
        if case let .shell(tool, args, _, _) = item.action {
            Divider()
            Button("Copy Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(([tool] + args).map(ShellRunner.quote).joined(separator: " "),
                                               forType: .string)
            }
        }
    }
}
