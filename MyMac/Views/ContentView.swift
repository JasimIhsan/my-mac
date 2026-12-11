import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.openWindow) private var openWindow
    @State private var sidebar: SidebarSelection? = .all

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $sidebar)
                .navigationSplitViewColumnWidth(min: 250, ideal: 270, max: 340)
        } detail: {
            VStack(spacing: 0) {
                banners
                detail
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if showsActionBar { ActionBar().padding(.horizontal, 20).padding(.bottom, 14).padding(.top, 6) }
            }
        }
        .navigationTitle("")
        .toolbar { toolbar }
        .modifier(UpdateSheetHost(updater: model.updater))
        .modifier(ActivitySheetHost(model: model.activity))
        .sheet(item: $model.pendingClean) { pending in
            ConfirmationSheet(items: pending.items)
        }
        .alert(resultTitle, isPresented: resultBinding, presenting: model.lastResult) { _ in
            Button("OK") { model.lastResult = nil }
            Button("Show Log") { model.lastResult = nil; openWindow(id: "log") }
        } message: { result in
            Text(resultMessage(result))
        }
    }

    // MARK: Pieces

    @ViewBuilder private var banners: some View {
        VStack(spacing: 8) {
            if model.showFullDiskAccessBanner {
                Banner(style: .warning, title: "Some folders couldn't be read",
                       message: "macOS blocked access to \(model.deniedPaths.count) folder(s), so sizes may be low. "
                           + "Grant My Mac Full Disk Access in System Settings → Privacy & Security, then Rescan.",
                       actionTitle: "Open Settings", action: model.openFullDiskAccessSettings,
                       onDismiss: { model.fullDiskAccessDismissed = true })
                    .help(model.deniedPaths.prefix(10).joined(separator: "\n"))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, model.showFullDiskAccessBanner ? 14 : 0)
    }

    private var showsActionBar: Bool {
        switch sidebar {
        case .history, .uninstaller, .storage, .git, .services, .files, .updates, .power, .awake, .devTools, .activity: return false
        default: return true
        }
    }

    @ViewBuilder private var detail: some View {
        switch sidebar {
        case .history:
            HistoryView()
        case .uninstaller:
            UninstallerView(model: model.uninstaller)
        case .devTools:
            DevToolsView(model: model.devTools)
        case .awake:
            KeepAwakeView(awake: model.awake)
        case .power:
            PowerView(model: model.power)
        case .updates:
            UpdatesView(model: model.updates)
        case .files:
            FilesView(model: model.files)
        case .services:
            ServicesView(model: model.services)
        case .git:
            GitAccountsView(git: model.git)
        case .storage:
            StorageView(storage: model.storage) { sidebar = $0 }
        case .activity(let page):
            switch page {
            case .overview: ActivityOverviewView(model: model.activity) { sidebar = .activity($0) }
            case .processes: ProcessesView(model: model.activity)
            case .ports: PortsView(model: model.activity)
            case .history: ActivityHistoryView(model: model.activity)
            }
        case .category(let id):
            if let cleaner = model.cleaner(id) {
                CategoryDetailView(cleaner: cleaner)
            }
        default:
            AllItemsView()
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { model.rescan() } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
            }
            .disabled(model.isScanning || model.isCleaning)
            .help("Scan every category again (⌘R)")
            Button { openWindow(id: "log") } label: { Label("Log", systemImage: "text.alignleft") }
                .help("Every command run and its output")
            UpdateToolbarButton(updater: model.updater)
        }
    }

    // MARK: Bindings

    private var resultBinding: Binding<Bool> {
        Binding(get: { model.lastResult != nil }, set: { if !$0 { model.lastResult = nil } })
    }

    private var resultTitle: String {
        guard let r = model.lastResult else { return "" }
        return r.dryRun ? "Dry run complete" : (r.failures.isEmpty ? "Cleaning complete" : "Cleaning finished with errors")
    }

    private func resultMessage(_ r: CleanResult) -> String {
        var text = (r.dryRun ? "Would free " : "Freed ") + ByteFormat.string(r.freedBytes)
            + " from \(r.cleaned.count) item\(r.cleaned.count == 1 ? "" : "s")."
        if !r.dryRun, r.useTrash, r.cleaned.contains(where: \.isFileDeletion) {
            text += " Files are in the Trash; empty it to get the space back."
        }
        if !r.failures.isEmpty {
            text += "\n\nFailed:\n" + r.failures.prefix(5).map { "• \($0.itemName): \($0.message)" }.joined(separator: "\n")
            if r.failures.count > 5 { text += "\n…and \(r.failures.count - 5) more (see the Log)" }
        }
        return text
    }
}

/// Floating bar with the current selection and the clean button.
struct ActionBar: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let count = model.selectedItems.count
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.14))
                if model.isCleaning {
                    ProgressView().controlSize(.small)
                } else {
                    Text("\(count)").font(Theme.number(13)).foregroundStyle(Theme.accent)
                        .lineLimit(1).minimumScaleFactor(0.6).padding(4)
                }
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(model.isCleaning ? "Cleaning…" : (count == 1 ? "1 item selected" : "\(count) items selected"))
                        .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(ByteFormat.string(model.selectedBytes)).font(Theme.number(17))
                    Text(model.selectionUsesTrash ? "after emptying the Trash" : "to free")
                        .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer()
            Button("Deselect All") { model.setSelection(model.allItems, selected: false) }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(count == 0 || model.isCleaning)
            Button { model.cleanSelected() } label: {
                Label("Review & Clean", systemImage: "trash")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(count == 0 || model.isCleaning)
            .keyboardShortcut(.delete, modifiers: .command)
            .help("Review the selected items before anything is removed (⌘⌫)")
        }
        .padding(.leading, 12).padding(.trailing, 12).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.stroke))
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
    }
}
