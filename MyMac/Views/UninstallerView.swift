import AppKit
import SwiftUI

/// Uninstall apps together with everything they left around the Mac, or clean up after apps already deleted.
struct UninstallerView: View {
    @ObservedObject var model: UninstallerModel
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Uninstaller").font(.title2.bold())
                    Text("Remove an app with all its data, caches, preferences and system files.")
                        .foregroundStyle(.secondary).font(.callout).lineLimit(1)
                }
                Spacer()
                Picker("", selection: $model.tab) {
                    Text("Apps (\(model.apps.count))").tag(UninstallerModel.Tab.apps)
                    Text("Leftovers of removed apps (\(model.orphans.count))").tag(UninstallerModel.Tab.leftovers)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button("Rescan") { model.scan() }.disabled(model.isScanning)
            }
            .padding()

            if model.isScanning && !model.hasScanned {
                Spacer()
                HStack { Spacer(); ProgressView("Finding apps…"); Spacer() }
                Spacer()
            } else {
                HStack(spacing: 0) {
                    listPane.frame(width: 300)
                    Divider()
                    detailPane.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task { if !model.hasScanned { model.scan() } }
        .sheet(item: $model.pending) { plan in
            UninstallSheet(model: model, plan: plan)
        }
        .alert(resultTitle, isPresented: Binding(get: { model.lastResult != nil },
                                                 set: { if !$0 { model.lastResult = nil } }),
               presenting: model.lastResult) { _ in
            Button("OK") { model.lastResult = nil }
        } message: { Text(resultMessage($0)) }
    }

    // MARK: List

    private var listPane: some View {
        VStack(spacing: 6) {
            HStack {
                TextField(model.tab == .apps ? "Search apps" : "Search bundle IDs", text: $model.search)
                    .textFieldStyle(.roundedBorder)
                if model.tab == .apps {
                    Picker("Sort", selection: $model.sort) {
                        ForEach(UninstallerModel.Sort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            .padding(.horizontal, 10)

            switch model.tab {
            case .apps:
                List(selection: $model.selectedAppID) {
                    ForEach(model.visibleApps) { app in
                        AppRow(app: app, running: model.isRunning(app)).tag(app.id)
                    }
                }
                .overlay { if model.visibleApps.isEmpty { Text("No apps").foregroundStyle(.secondary) } }
            case .leftovers:
                List(selection: $model.selectedOrphanID) {
                    ForEach(model.visibleOrphans) { group in
                        HStack {
                            Image(systemName: "questionmark.app.dashed").font(.title2).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(group.key).lineLimit(1).truncationMode(.middle)
                                Text("\(group.leftovers.count) item\(group.leftovers.count == 1 ? "" : "s")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(ByteFormat.string(group.size)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .tag(group.id)
                    }
                }
                .overlay {
                    if model.visibleOrphans.isEmpty {
                        Text("No leftovers found").foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Detail

    @ViewBuilder private var detailPane: some View {
        switch model.tab {
        case .apps:
            if let app = model.selectedApp {
                AppDetail(model: model, app: app)
            } else {
                placeholder("Select an app to see everything it keeps on this Mac.")
            }
        case .leftovers:
            if let group = model.selectedOrphan {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Image(systemName: "questionmark.app.dashed").font(.system(size: 40)).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            // Bundle IDs can be one very long word: never let them size the window.
                            Text(group.key).font(.title3.bold()).lineLimit(1).truncationMode(.middle)
                                .help(group.key)
                            Text("No installed app uses this ID, so these are probably left over from an app you "
                                 + "deleted. Helpers and background tools can look like this too: check before removing.")
                                .font(.callout).foregroundStyle(.secondary).lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding()
                    LeftoverList(model: model, items: group.leftovers)
                    UninstallFooter(model: model, items: group.leftovers, title: "Remove Leftovers…",
                                    disabledReason: nil) { model.requestRemove(group) }
                }
            } else {
                placeholder("Nothing selected.")
            }
        }
    }

    private func placeholder(_ text: String) -> some View {
        VStack { Spacer(); Text(text).foregroundStyle(.secondary); Spacer() }.frame(maxWidth: .infinity)
    }

    private var resultTitle: String {
        guard let r = model.lastResult else { return "" }
        if r.dryRun { return "Dry run complete" }
        return r.failures.isEmpty ? "Uninstalled \(r.title)" : "Finished with errors"
    }

    private func resultMessage(_ r: UninstallResult) -> String {
        var text = (r.dryRun ? "Would remove " : "Removed ") + "\(r.removed.count) item\(r.removed.count == 1 ? "" : "s")"
            + " (\(ByteFormat.string(r.freedBytes)))."
        if !r.dryRun, r.useTrash, !r.removed.isEmpty { text += " They're in the Trash; empty it to get the space back." }
        if !r.failures.isEmpty {
            text += "\n\nFailed:\n" + r.failures.prefix(5).map { "• \($0.itemName): \($0.message)" }.joined(separator: "\n")
            if r.failures.count > 5 { text += "\n…and \(r.failures.count - 5) more (see the Log)" }
        }
        return text
    }
}

private struct AppRow: View {
    let app: InstalledApp
    let running: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(app.name).lineLimit(1)
                    if running { Circle().fill(.green).frame(width: 6, height: 6).help("Running") }
                }
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(ByteFormat.string(app.bundleSize)).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private var subtitle: String {
        let used = app.lastUsed.map { "used " + DateText.relative($0) } ?? "never opened"
        return [app.version, used].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct AppDetail: View {
    @ObservedObject var model: UninstallerModel
    let app: InstalledApp

    var body: some View {
        let items = model.details[app.id] ?? []
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(app.name).font(.title3.bold()).lineLimit(1)
                        if app.isAppStore {
                            Text("App Store").font(.caption2.weight(.semibold)).padding(.horizontal, 6)
                                .padding(.vertical, 1).background(.blue.opacity(0.15), in: Capsule()).foregroundStyle(.blue)
                        }
                    }
                    Text([app.version.map { "Version \($0)" }, app.bundleID].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        .lineLimit(1).truncationMode(.middle)
                    Text(AppSettings.abbreviate(app.url)).font(.caption).foregroundStyle(.tertiary)
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding()

            if model.isRunning(app) {
                Banner(style: .warning, title: "\(app.name) is running",
                       message: "Quit it before uninstalling, so it can't recreate its files.",
                       actionTitle: "Quit \(app.name)", action: { model.quit(app) })
                    .padding(.horizontal).padding(.bottom, 8)
            }

            if model.loading.contains(app.id) && items.isEmpty {
                VStack { Spacer(); ProgressView("Finding \(app.name)'s files…"); Spacer() }.frame(maxWidth: .infinity)
            } else {
                LeftoverList(model: model, items: items)
                UninstallFooter(model: model, items: items,
                                title: model.chosen(items).contains { $0.match == .bundle } ? "Uninstall…" : "Remove Selected…",
                                disabledReason: model.isRunning(app) ? "Quit \(app.name) first." : nil) {
                    model.requestUninstall(app)
                }
            }
        }
    }
}

/// The app's files grouped by where they are, each with a checkbox.
private struct LeftoverList: View {
    @ObservedObject var model: UninstallerModel
    let items: [Leftover]

    private var groups: [String] {
        var seen = Set<String>()
        return items.map(\.location).filter { seen.insert($0).inserted }
    }

    var body: some View {
        List {
            ForEach(groups, id: \.self) { location in
                let inGroup = items.filter { $0.location == location }
                Section {
                    ForEach(inGroup) { item in row(item) }
                } header: {
                    HStack {
                        Text(location).lineLimit(1)
                        if inGroup.contains(where: \.system) {
                            Image(systemName: "lock.fill").help("Needs your administrator password")
                        }
                        Spacer()
                        Text(ByteFormat.string(inGroup.reduce(0) { $0 + ($1.size ?? 0) })).monospacedDigit()
                    }
                }
            }
        }
    }

    private func row(_ item: Leftover) -> some View {
        HStack(alignment: .top) {
            Toggle("", isOn: Binding(get: { !model.excluded.contains(item.id) },
                                     set: { if $0 { model.excluded.remove(item.id) } else { model.excluded.insert(item.id) } }))
                .labelsHidden()
            VStack(alignment: .leading, spacing: 1) {
                Text(item.receiptID ?? item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text(item.receiptID == nil ? AppSettings.abbreviate(item.url) : "Installer receipt (pkgutil)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if let note = item.note { Text(note).font(.caption2).foregroundStyle(.tertiary).lineLimit(2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(matchLabel(item.match)).font(.caption2).foregroundStyle(.secondary)
                .help(matchHelp(item.match))
            if item.risk == .caution { RiskBadge(risk: .caution) }
            Text(item.size.map(ByteFormat.string) ?? "—").monospacedDigit().frame(minWidth: 70, alignment: .trailing)
        }
        .contextMenu {
            if item.receiptID == nil {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.url.path, forType: .string)
                }
            }
        }
    }

    private func matchLabel(_ m: Leftover.Match) -> String {
        switch m {
        case .bundle: return "App"
        case .bundleID: return "Bundle ID"
        case .name: return "Name"
        case .developer: return "Developer"
        case .receipt: return "Receipt"
        case .orphan: return "Leftover"
        }
    }

    private func matchHelp(_ m: Leftover.Match) -> String {
        switch m {
        case .bundle: return "The app itself."
        case .bundleID: return "Named after the app's bundle ID."
        case .name: return "Named after the app."
        case .developer: return "A container shared by the developer's apps."
        case .receipt: return "macOS's record that an installer package put files on the Mac."
        case .orphan: return "Named like an app's bundle ID, but no installed app uses it."
        }
    }
}

private struct UninstallFooter: View {
    @ObservedObject var model: UninstallerModel
    let items: [Leftover]
    let title: String
    let disabledReason: String?
    let action: () -> Void

    var body: some View {
        let chosen = model.chosen(items)
        let size = chosen.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
        let unmeasured = chosen.contains { $0.size == nil && $0.receiptID == nil }
        let system = chosen.filter(\.system).count
        VStack(spacing: 0) {
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(chosen.count) of \(items.count) selected · \(ByteFormat.string(size))\(unmeasured ? "+" : "")")
                        .monospacedDigit()
                    if system > 0 {
                        Label("\(system) system item\(system == 1 ? "" : "s") need your administrator password",
                              systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                    }
                    if let disabledReason {
                        Text(disabledReason).font(.caption).foregroundStyle(.orange)
                    }
                }
                Spacer()
                Button(title, action: action)
                    .buttonStyle(.borderedProminent).tint(.red)
                    .disabled(chosen.isEmpty || disabledReason != nil || model.isUninstalling)
            }
            .padding(12)
        }
    }
}

/// Confirms an uninstall: Move to Trash (default) or Delete Permanently (asks for Touch ID or the password).
private struct UninstallSheet: View {
    @ObservedObject var model: UninstallerModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let plan: UninstallPlan

    @State private var dryRun = true
    @State private var authenticating = false
    @State private var authError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text((dryRun ? "Simulate removing " : (plan.app != nil ? "Uninstall " : "Remove ")) + plan.title + "?")
                .font(.title2.bold())
            Text("\(plan.items.count) items, \(ByteFormat.string(plan.size)). "
                 + "Move to Trash keeps everything recoverable until you empty it; Delete Permanently frees the space now.")
                .foregroundStyle(.secondary)
            List(plan.items) { item in
                HStack {
                    if item.system { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
                    Text(item.receiptID.map { "Installer receipt \($0)" } ?? AppSettings.abbreviate(item.url))
                        .font(.caption.monospaced()).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    Text(item.size.map(ByteFormat.string) ?? "—").monospacedDigit()
                }
            }
            .frame(minHeight: 220)

            Toggle("Dry run (only log what would be removed)", isOn: $dryRun)
            if !dryRun && !plan.systemItems.isEmpty {
                Label("\(plan.systemItems.count) system item(s) outside your home folder: macOS will ask for your "
                      + "administrator password to remove them.", systemImage: "lock.fill")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !dryRun {
                Label("Delete Permanently can't be undone and asks for Touch ID or your password.", systemImage: "touchid")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let authError {
                Label(authError, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                if authenticating { ProgressView().controlSize(.small) }
                if dryRun {
                    Button("Simulate") { model.perform(plan, useTrash: settings.useTrash, dryRun: true) }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Delete Permanently…") { deletePermanently() }
                        .buttonStyle(.borderedProminent).tint(.red).disabled(authenticating)
                    Button("Move to Trash") { model.perform(plan, useTrash: true, dryRun: false) }
                        .buttonStyle(.borderedProminent).tint(.accentColor)
                        .keyboardShortcut(.defaultAction).disabled(authenticating)
                }
            }
        }
        .padding(20)
        .frame(width: 640, height: 560)
        .onAppear { dryRun = settings.dryRun }
    }

    private func deletePermanently() {
        authError = nil
        authenticating = true
        Task { @MainActor in
            let outcome = await Authenticator.confirm(
                reason: "permanently remove \(plan.title) (\(ByteFormat.string(plan.size)))")
            authenticating = false
            switch outcome {
            case .approved: model.perform(plan, useTrash: false, dryRun: false)
            case .cancelled: authError = "Not confirmed, so nothing was removed."
            case .unavailable(let message): authError = "Couldn't confirm your identity: \(message)"
            }
        }
    }
}
