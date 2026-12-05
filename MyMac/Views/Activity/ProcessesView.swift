import AppKit
import SwiftUI

struct ProcessesView: View {
    @ObservedObject var model: ActivityModel

    enum Sort: String, CaseIterable, Identifiable {
        case memory = "Memory", cpu = "CPU", name = "Name"
        var id: String { rawValue }
    }

    @AppStorage("processesGroupByApp") private var groupByApp = true
    @AppStorage("processesShowSystem") private var showSystem = false
    @State private var sort: Sort = .memory
    @State private var search = ""
    @State private var selection = Set<Int32>()
    @State private var expanded = Set<String>()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Processes",
                       subtitle: "Everything running on your Mac. Only your own programs can be stopped; macOS's are protected.",
                       icon: ActivityPage.processes.icon, color: Theme.activity)
            controls.padding(.horizontal, 24).padding(.bottom, 10)
            if model.processes.isEmpty {
                EmptyState(icon: "cpu", title: "Reading processes…", loading: true)
            } else if rows.isEmpty {
                EmptyState(icon: "magnifyingglass", title: "No matches")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        header
                        ForEach(rows) { group in
                            if groupByApp {
                                GroupRow(model: model, group: group, expanded: expanded.contains(group.id),
                                         selection: $selection, showSystem: showSystem) {
                                    if expanded.contains(group.id) { expanded.remove(group.id) } else { expanded.insert(group.id) }
                                }
                            } else if let p = group.processes.first {
                                ProcessRow(model: model, process: p, selection: $selection)
                            }
                        }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 16)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !selectedProcesses.isEmpty { selectionBar.padding(.horizontal, 20).padding(.bottom, 14) }
        }
        .liveActivity(model)
        .onChange(of: model.processes) { list in
            // Forget selections whose process has exited or isn't the same run any more.
            let alive = Set(list.filter(\.verdict.canQuit).map(\.pid))
            selection = selection.intersection(alive)
        }
    }

    // MARK: Data

    /// Groups (or one-process groups when not grouping), filtered and sorted.
    private var rows: [ProcessGroup] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        var groups: [ProcessGroup] = groupByApp
            ? model.groups
            : model.processes.map { ProcessGroup(id: "pid:\($0.pid)", name: $0.displayName,
                                                 appBundlePath: $0.appBundlePath, processes: [$0]) }
        if !showSystem { groups = groups.filter { !$0.isSystem } }
        if !query.isEmpty {
            groups = groups.filter { g in
                g.name.lowercased().contains(query) || g.processes.contains {
                    $0.name.lowercased().contains(query) || String($0.pid) == query
                        || ($0.path?.lowercased().contains(query) ?? false)
                }
            }
        }
        switch sort {
        case .memory: return groups.sorted { $0.memory > $1.memory }
        case .cpu: return groups.sorted { $0.cpu > $1.cpu }
        case .name: return groups.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private var selectedProcesses: [ProcessSample] {
        model.processes.filter { selection.contains($0.pid) && $0.verdict.canQuit }
    }

    // MARK: Pieces

    private var controls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                TextField("Search name, PID or path", text: $search).textFieldStyle(.plain).font(Theme.body)
            }
            .padding(.horizontal, 10)
            .frame(width: 240, height: Theme.controlHeight)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).strokeBorder(Theme.strongStroke))
            Toggle("Group by app", isOn: $groupByApp).toggleStyle(.switch).controlSize(.small)
            Toggle("Show system processes", isOn: $showSystem).toggleStyle(.switch).controlSize(.small)
            Spacer()
            Text("\(model.processes.count) processes").font(Theme.caption).foregroundStyle(Theme.textTertiary)
            Picker("Sort", selection: $sort) {
                ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        .font(Theme.body)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("NAME").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 66)
            Text("STATUS").frame(width: 92, alignment: .leading)
            Text("CPU").frame(width: 64, alignment: .trailing)
            Text("MEMORY").frame(width: 84, alignment: .trailing)
            Spacer().frame(width: 60)
        }
        .font(Theme.overline).tracking(0.6).foregroundStyle(Theme.textTertiary)
        .padding(.horizontal, 12).padding(.bottom, 2)
    }

    private var selectionBar: some View {
        let list = selectedProcesses
        let bytes = list.reduce(Int64(0)) { $0 + ($1.memory ?? 0) }
        return HStack(spacing: 14) {
            Text("\(list.count) selected").font(Theme.body).foregroundStyle(Theme.textSecondary)
            Text(ByteFormat.string(bytes)).font(Theme.number(16))
            Spacer()
            Button("Deselect All") { selection.removeAll() }.buttonStyle(SecondaryButtonStyle())
            Button { model.requestStop(list) } label: { Label("Quit Selected…", systemImage: "xmark.octagon") }
                .buttonStyle(PrimaryButtonStyle(tint: Theme.danger))
                .disabled(model.isStopping)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.stroke))
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
    }
}

/// An app with its helpers (expandable), or a single process.
private struct GroupRow: View {
    @ObservedObject var model: ActivityModel
    let group: ProcessGroup
    let expanded: Bool
    @Binding var selection: Set<Int32>
    let showSystem: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            if group.processes.count == 1, let p = group.processes.first {
                ProcessRow(model: model, process: p, selection: $selection)
            } else {
                summary
                if expanded {
                    ForEach(group.processes.sorted { ($0.memory ?? 0) > ($1.memory ?? 0) }
                        .filter { showSystem || !$0.isSystem }) { p in
                        ProcessRow(model: model, process: p, selection: $selection, indented: true)
                    }
                }
            }
        }
    }

    private var summary: some View {
        let main = group.main
        let selectable = main?.verdict.canQuit == true && main?.verdict.canForceQuit == true
        return HStack(spacing: 12) {
            Button(action: toggle) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(Theme.textSecondary)
                    .frame(width: 14)
            }
            .buttonStyle(.plain)
            CheckCircle(isOn: main.map { selection.contains($0.pid) } ?? false, enabled: selectable) {
                guard let main else { return }
                if selection.contains(main.pid) { selection.remove(main.pid) } else { selection.insert(main.pid) }
            }
            ProcessIcon(appBundlePath: group.appBundlePath, isSystem: group.isSystem)
            VStack(alignment: .leading, spacing: 1) {
                Text(group.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text("\(group.processes.count) processes").font(Theme.caption).foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: toggle)
            VerdictBadge(verdict: group.verdict).frame(width: 92, alignment: .leading)
            Text(ActivityFormat.cpu(group.cpu)).font(Theme.number(12.5, weight: .medium)).frame(width: 64, alignment: .trailing)
            Text(ByteFormat.string(group.memory)).font(Theme.number(13, weight: .semibold)).frame(width: 84, alignment: .trailing)
            StopButtons(model: model, process: main)
        }
        .rowCard(selected: main.map { selection.contains($0.pid) } ?? false)
    }
}

private struct ProcessRow: View {
    @ObservedObject var model: ActivityModel
    let process: ProcessSample
    @Binding var selection: Set<Int32>
    var indented = false

    var body: some View {
        let selected = selection.contains(process.pid)
        HStack(spacing: 12) {
            Spacer().frame(width: indented ? 26 : 14)
            CheckCircle(isOn: selected, enabled: process.verdict.canForceQuit) {
                if selected { selection.remove(process.pid) } else { selection.insert(process.pid) }
            }
            .help(process.verdict.canForceQuit ? "" : "Caution and Protected processes are stopped one at a time, or not at all.")
            ProcessIcon(appBundlePath: process.isRegularApp ? process.appBundlePath : nil, isSystem: process.isSystem,
                        size: indented ? 20 : 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(process.displayName).font(.system(size: indented ? 12 : 13, weight: .medium)).lineLimit(1)
                    .truncationMode(.middle)
                Text(detail).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(process.path ?? process.name)
            VerdictBadge(verdict: process.verdict).frame(width: 92, alignment: .leading)
            Text(ActivityFormat.cpu(process.cpu)).font(Theme.number(12.5, weight: .medium)).frame(width: 64, alignment: .trailing)
            Text(process.memory.map(ByteFormat.string) ?? "—").font(Theme.number(13, weight: .semibold))
                .frame(width: 84, alignment: .trailing)
            StopButtons(model: model, process: process)
        }
        .rowCard(selected: selected, compact: indented)
        .contextMenu { ProcessMenu(model: model, process: process) }
    }

    private var detail: String {
        var parts = ["PID \(process.pid)", "up \(ActivityFormat.uptime(since: process.startDate))"]
        if let threads = process.threads { parts.append("\(threads) threads") }
        if let path = process.path { parts.append((path as NSString).abbreviatingWithTildeInPath) }
        return parts.joined(separator: " · ")
    }
}

/// Quit button plus a menu with Force Quit and the rest, or a lock when the process is protected.
private struct StopButtons: View {
    @ObservedObject var model: ActivityModel
    let process: ProcessSample?

    var body: some View {
        HStack(spacing: 2) {
            if let process, process.verdict.canQuit {
                Button { model.requestStop([process]) } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(GhostIconButtonStyle(tint: Theme.danger))
                    .help("Quit \(process.displayName)…")
                    .disabled(model.isStopping)
                Menu {
                    ProcessMenu(model: model, process: process)
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 26)
            } else {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    .frame(width: 26, height: 26)
                    .help(process?.verdict.reason ?? "Protected")
                if let process {
                    Menu { ProcessMenu(model: model, process: process) } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 26)
                } else {
                    Spacer().frame(width: 26)
                }
            }
        }
        .frame(width: 60)
    }
}

private struct ProcessMenu: View {
    @ObservedObject var model: ActivityModel
    let process: ProcessSample

    var body: some View {
        if process.verdict.canQuit {
            Button("Quit \(process.displayName)…") { model.requestStop([process]) }
        }
        if process.verdict.canForceQuit {
            Button("Force Quit \(process.displayName)…") { model.pendingAction = .processes([process]) }
        }
        if let reason = process.verdict.reason {
            Text(reason)
        }
        Divider()
        if let path = process.path {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: process.appBundlePath ?? path)])
            }
            Button("Copy Path") { copy(path) }
        }
        Button("Copy PID") { copy(String(process.pid)) }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private extension View {
    func rowCard(selected: Bool, compact: Bool = false) -> some View {
        padding(.horizontal, 12).padding(.vertical, compact ? 5 : 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Theme.accent.opacity(0.08) : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Theme.accent.opacity(0.35) : Theme.stroke))
    }
}
