import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.openWindow) private var openWindow
    @State private var sidebar: SidebarSelection? = .all

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $sidebar)
                .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        } detail: {
            VStack(spacing: 0) {
                banners
                detail
                Divider()
                FooterView()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar { toolbar }
        .modifier(UpdateSheetHost(updater: model.updater))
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
            if settings.dryRun {
                Banner(style: .info, title: "Dry run is on",
                       message: "Cleaning only shows what would be removed. Nothing is deleted until you turn dry run off.",
                       actionTitle: "Turn Off", action: { settings.dryRun = false })
            }
            if model.showFullDiskAccessBanner {
                Banner(style: .warning, title: "Some folders couldn't be read",
                       message: "macOS blocked access to \(model.deniedPaths.count) folder(s), so sizes may be low. "
                           + "Grant My Mac Full Disk Access in System Settings → Privacy & Security, then Rescan.",
                       actionTitle: "Open Settings", action: model.openFullDiskAccessSettings,
                       onDismiss: { model.fullDiskAccessDismissed = true })
                    .help(model.deniedPaths.prefix(10).joined(separator: "\n"))
            }
        }
        .padding(.horizontal).padding(.top, settings.dryRun || model.showFullDiskAccessBanner ? 10 : 0)
    }

    @ViewBuilder private var detail: some View {
        switch sidebar {
        case .history:
            HistoryView()
        case .uninstaller:
            UninstallerView(model: model.uninstaller)
        case .category(let id):
            if let cleaner = model.cleaner(id) {
                CategoryDetailView(cleaner: cleaner)
            }
        default:
            AllItemsView()
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            VStack(alignment: .leading, spacing: 0) {
                Text(ByteFormat.string(model.totalReclaimable)).font(.headline.monospacedDigit())
                Text(model.isScanning ? "Scanning…" : "reclaimable").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if model.isScanning {
                ProgressView(value: model.scanProgress).progressViewStyle(.circular).controlSize(.small)
            }
            Button { model.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                .disabled(model.isScanning || model.isCleaning)
                .help("Scan every category again")
            Button { model.smartClean() } label: { Label("Smart Clean", systemImage: "sparkles") }
                .disabled(model.isScanning || model.isCleaning)
                .help("Select only Safe items and review them before cleaning")
            Button { model.cleanSelected() } label: { Label("Clean Selected", systemImage: "trash") }
                .disabled(model.selectedItems.isEmpty || model.isCleaning)
                .help("Review and clean the selected items")
            Button { openWindow(id: "log") } label: { Label("Log", systemImage: "terminal") }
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

struct FooterView: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        HStack(spacing: 12) {
            if model.isCleaning {
                ProgressView().controlSize(.small)
                Text("Cleaning…").foregroundStyle(.secondary)
            }
            Text("\(model.selectedItems.count) selected")
                .foregroundStyle(.secondary)
            Spacer()
            if settings.dryRun {
                Text("DRY RUN").font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.blue.opacity(0.15), in: Capsule()).foregroundStyle(.blue)
            }
            Text("Will free ") + Text(ByteFormat.string(model.selectedBytes)).bold()
                + Text(model.selectionUsesTrash ? " (after emptying Trash)" : "")
        }
        .font(.callout.monospacedDigit())
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
    }
}
