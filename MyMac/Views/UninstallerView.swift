import AppKit
import SwiftUI

/// Uninstall apps together with everything they left around the Mac, or clean up after apps already deleted.
struct UninstallerView: View {
    @ObservedObject var model: UninstallerModel
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Uninstaller",
                       subtitle: "Remove an app with all its data, caches, preferences and system files.",
                       icon: "xmark.app.fill", color: Theme.color(forCategory: "uninstaller")) {
                Button { model.scan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.isScanning)
            }
            Picker("", selection: $model.tab) {
                Text("Apps (\(model.apps.count))").tag(UninstallerModel.Tab.apps)
                Text("Leftovers of removed apps (\(model.orphans.count))").tag(UninstallerModel.Tab.leftovers)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .padding(.horizontal, 24).padding(.bottom, 12)

            if model.isScanning && !model.hasScanned {
                EmptyState(icon: "app", title: "Finding apps…", loading: true)
            } else {
                HStack(spacing: 12) {
                    listPane.frame(width: 300).panel()
                    detailPane.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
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
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    TextField(model.tab == .apps ? "Search apps" : "Search bundle IDs", text: $model.search)
                        .textFieldStyle(.plain).font(Theme.body)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.inset, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                if model.tab == .apps {
                    Menu {
                        Picker("Sort by", selection: $model.sort) {
                            ForEach(UninstallerModel.Sort.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .help("Sort by \(model.sort.rawValue)")
                }
            }
            .padding(.horizontal, 10).padding(.top, 10)

            switch model.tab {
            case .apps:
                List(selection: $model.selectedAppID) {
                    ForEach(model.visibleApps) { app in
                        AppRow(app: app, running: model.isRunning(app)).tag(app.id)
                    }
                }
                .scrollContentBackground(.hidden)
                .overlay { if model.visibleApps.isEmpty { EmptyState(icon: "app.dashed", title: "No apps") } }
            case .leftovers:
                List(selection: $model.selectedOrphanID) {
                    ForEach(model.visibleOrphans) { group in
                        HStack(spacing: 10) {
                            IconChip(systemName: "questionmark.app.dashed", color: Theme.textSecondary, size: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(group.key).font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1).truncationMode(.middle)
                                Text("\(group.leftovers.count) item\(group.leftovers.count == 1 ? "" : "s")")
                                    .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Text(ByteFormat.string(group.size)).font(Theme.number(11.5, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(.vertical, 2)
                        .tag(group.id)
                    }
                }
                .scrollContentBackground(.hidden)
                .overlay {
                    if model.visibleOrphans.isEmpty {
                        EmptyState(icon: "checkmark.seal", title: "No leftovers found")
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
                    HStack(spacing: 14) {
                        IconChip(systemName: "questionmark.app.dashed", color: Theme.caution, size: 48)
                        VStack(alignment: .leading, spacing: 3) {
                            // Bundle IDs can be one very long word: never let them size the window.
                            Text(group.key).font(.system(size: 16, weight: .bold)).lineLimit(1).truncationMode(.middle)
                                .help(group.key)
                            Text("No installed app uses this ID, so these are probably left over from an app you "
                                 + "deleted. Helpers and background tools can look like this too: check before removing.")
                                .font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16)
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
        EmptyState(icon: "app.badge.checkmark", title: text)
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
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(app.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    if running { Circle().fill(Theme.safe).frame(width: 6, height: 6).help("Running") }
                }
                Text(subtitle).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer()
            Text(ByteFormat.string(app.bundleSize)).font(Theme.number(11.5, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.vertical, 2)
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
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(app.name).font(.system(size: 18, weight: .bold)).lineLimit(1)
                        if app.isAppStore { Pill(text: "App Store", color: Theme.accent) }
                    }
                    Text([app.version.map { "Version \($0)" }, app.bundleID].compactMap { $0 }.joined(separator: " · "))
                        .font(Theme.caption).foregroundStyle(Theme.textSecondary).textSelection(.enabled)
                        .lineLimit(1).truncationMode(.middle)
                    Text(AppSettings.abbreviate(app.url)).font(Theme.caption).foregroundStyle(Theme.textTertiary)
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)

            if model.isRunning(app) {
                Banner(style: .warning, title: "\(app.name) is running",
                       message: "Quit it before uninstalling, so it can't recreate its files.",
                       actionTitle: "Quit \(app.name)", action: { model.quit(app) })
                    .padding(.horizontal, 16).padding(.bottom, 8)
            }

            if model.loading.contains(app.id) && items.isEmpty {
                EmptyState(icon: "magnifyingglass", title: "Finding \(app.name)'s files…", loading: true)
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
                    HStack(spacing: 5) {
                        Text(location.uppercased()).font(Theme.overline).tracking(0.5).lineLimit(1)
                        if inGroup.contains(where: \.system) {
                            Image(systemName: "lock.fill").font(.system(size: 9)).help("Needs your administrator password")
                        }
                        Spacer()
                        Text(ByteFormat.string(inGroup.reduce(0) { $0 + ($1.size ?? 0) }))
                            .font(Theme.number(11, weight: .semibold))
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func row(_ item: Leftover) -> some View {
        let included = !model.excluded.contains(item.id)
        return HStack(alignment: .center, spacing: 10) {
            CheckCircle(isOn: included) {
                if included { model.excluded.insert(item.id) } else { model.excluded.remove(item.id) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.receiptID ?? item.url.lastPathComponent).font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                Text(item.receiptID == nil ? AppSettings.abbreviate(item.url) : "Installer receipt (pkgutil)")
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1).truncationMode(.middle)
                if let note = item.note {
                    Text(note).font(.system(size: 10.5)).foregroundStyle(Theme.textTertiary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Pill(text: matchLabel(item.match), color: Theme.textSecondary).help(matchHelp(item.match))
            if item.risk == .caution { RiskBadge(risk: .caution) }
            Text(item.size.map(ByteFormat.string) ?? "—").font(Theme.number(12, weight: .semibold))
                .frame(minWidth: 70, alignment: .trailing)
        }
        .padding(.vertical, 2)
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
            Rectangle().fill(Theme.stroke).frame(height: 1)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(ByteFormat.string(size) + (unmeasured ? "+" : "")).font(Theme.number(16))
                        Text("\(chosen.count) of \(items.count) selected").font(Theme.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if system > 0 {
                        Label("\(system) system item\(system == 1 ? "" : "s") need your administrator password",
                              systemImage: "lock.fill").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                    }
                    if let disabledReason {
                        Text(disabledReason).font(Theme.caption).foregroundStyle(Theme.caution)
                    }
                }
                Spacer()
                if model.isUninstalling { ProgressView().controlSize(.small) }
                Button(title, action: action)
                    .buttonStyle(PrimaryButtonStyle(tint: Theme.danger))
                    .disabled(chosen.isEmpty || disabledReason != nil || model.isUninstalling)
            }
            .padding(14)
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
            HStack(alignment: .top, spacing: 14) {
                if let app = plan.app {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 44, height: 44)
                } else {
                    IconChip(systemName: "trash", color: Theme.danger, size: 44)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text((dryRun ? "Simulate removing " : (plan.app != nil ? "Uninstall " : "Remove ")) + plan.title + "?")
                        .font(.system(size: 18, weight: .bold)).lineLimit(2)
                    Text("\(plan.items.count) items. Move to Trash keeps everything recoverable until you empty it; "
                         + "Delete Permanently frees the space now.")
                        .font(Theme.body).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(ByteFormat.string(plan.size)).font(Theme.number(22)).foregroundStyle(Theme.accentGradient)
            }
            List(plan.items) { item in
                HStack {
                    if item.system { Image(systemName: "lock.fill").foregroundStyle(Theme.textSecondary) }
                    Text(item.receiptID.map { "Installer receipt \($0)" } ?? AppSettings.abbreviate(item.url))
                        .font(.system(size: 10.5, design: .monospaced)).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    Text(item.size.map(ByteFormat.string) ?? "—").font(Theme.number(12, weight: .medium))
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
            .frame(minHeight: 220)

            Toggle(isOn: $dryRun) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Dry run").font(Theme.headline)
                    Text("Only log what would be removed.").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
            }
            .toggleStyle(.switch)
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
                Label(authError, systemImage: "exclamationmark.triangle.fill").font(Theme.caption)
                    .foregroundStyle(Theme.danger)
            }

            HStack(spacing: 10) {
                Spacer()
                if authenticating { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                if dryRun {
                    Button("Simulate") { model.perform(plan, useTrash: settings.useTrash, dryRun: true) }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Delete Permanently…") { deletePermanently() }
                        .buttonStyle(PrimaryButtonStyle(tint: Theme.danger)).disabled(authenticating)
                    Button("Move to Trash") { model.perform(plan, useTrash: true, dryRun: false) }
                        .buttonStyle(PrimaryButtonStyle(tint: Theme.accent))
                        .keyboardShortcut(.defaultAction).disabled(authenticating)
                }
            }
        }
        .padding(20)
        .frame(width: 660, height: 580)
        .background(Theme.background)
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

private extension View {
    /// A rounded card that holds one pane of the Uninstaller.
    func panel() -> some View {
        background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.stroke))
    }
}
