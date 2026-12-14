import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var navigator: Navigator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 205, max: 260)
        } detail: {
            VStack(spacing: 0) {
                banners
                detail
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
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
            if AppEnvironment.isDeveloperBuild {
                Button("Show Log") { model.lastResult = nil; openWindow(id: "log") }
            }
        } message: { result in
            Text(resultMessage(result))
        }
    }

    // MARK: Pieces

    @ViewBuilder private var banners: some View {
        if model.showFullDiskAccessBanner {
            Banner(style: .warning, title: "Some folders couldn't be read",
                   message: "macOS blocked access to \(model.deniedPaths.count) folder(s), so sizes may be low. "
                       + "Turn on Full Disk Access for My Mac in System Settings, then scan again.",
                   actionTitle: "Open Settings", action: model.openFullDiskAccessSettings,
                   onDismiss: { model.fullDiskAccessDismissed = true })
                .help(model.deniedPaths.prefix(10).joined(separator: "\n"))
                .padding(.horizontal, Theme.margin).padding(.top, 12)
        }
    }

    @ViewBuilder private var detail: some View {
        switch navigator.section {
        case .home: HomeView(activity: model.activity, storage: model.storage, power: model.power, awake: model.awake)
        case .cleanup: CleanupSection()
        case .apps: AppsSection()
        case .monitor: MonitorSection()
        case .developer: DeveloperSection()
        case .awake: KeepAwakeView(awake: model.awake, lid: model.lid)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button { model.rescan() } label: {
                Label("Scan Again", systemImage: "arrow.clockwise")
            }
            .disabled(model.isScanning || model.isCleaning)
            .help("Look for junk files again (⌘R)")
            if AppEnvironment.isDeveloperBuild {
                Button { openWindow(id: "log") } label: { Label("Log", systemImage: "text.alignleft") }
                    .help("Every command My Mac has run (developer builds only)")
            }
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
            text += "\n\nCouldn't clean:\n" + r.failures.prefix(5).map { "• \($0.itemName): \($0.message)" }.joined(separator: "\n")
            if r.failures.count > 5 { text += "\n…and \(r.failures.count - 5) more (see History)" }
        }
        return text
    }
}

