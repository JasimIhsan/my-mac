import AppKit
import SwiftUI

/// The menu bar panel: three readings, one clean button and the switches you reach for.
/// Everything else is one click away in the window.
struct MenuBarView: View {
    @EnvironmentObject var model: AppViewModel
    @Environment(\.openWindow) private var openWindow
    /// The row whose list is showing. One at a time keeps the panel short.
    @State private var expanded: MenuList?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MenuReadings(activity: model.activity, storage: model.storage, open: open)
            MenuCleanRow(storage: model.storage)
            VStack(spacing: 0) {
                MenuAwakeRow(awake: model.awake, expanded: $expanded)
                MenuDivider()
                MenuLidRow(lid: model.lid, expanded: $expanded)
            }
            .menuGroup()
            VStack(spacing: 0) {
                MenuGitRow(git: model.git, expanded: $expanded) { open(.developer(.git)) }
                MenuDivider()
                MenuServicesRow(services: model.services, expanded: $expanded) { open(.developer(.services)) }
            }
            .menuGroup()
            HStack(spacing: 6) {
                Button("Open My Mac") { open(nil) }.buttonStyle(LinkButtonStyle())
                Spacer()
                SettingsButton { Image(systemName: "gearshape") }
                    .buttonStyle(GhostIconButtonStyle())
                    .help("Settings")
                Button { AppQuit.now() } label: { Image(systemName: "power") }
                    .buttonStyle(GhostIconButtonStyle())
                    .help("Quit My Mac")
                    .accessibilityLabel("Quit My Mac")
            }
            .padding(.horizontal, 4)
        }
        .padding(12)
        .frame(width: 300)
        .background(Theme.background)
        .onAppear { model.scanIfNeeded() }
    }

    /// Shows the main window, on a particular page if asked.
    private func open(_ destination: Destination?) {
        if let destination { model.navigator.go(destination) }
        BackgroundLaunch.becomeRegular()
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

private enum MenuList { case awake, lid, git, services }

private extension Binding where Value == MenuList? {
    func toggle(_ list: MenuList) {
        withAnimation(.easeOut(duration: 0.15)) { wrappedValue = wrappedValue == list ? nil : list }
    }
}

private struct MenuDivider: View {
    var body: some View { Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, 36) }
}

private extension View {
    func menuGroup() -> some View { card(padding: 0, radius: 10) }
}

/// Free disk space, memory and processor. Click one to see more.
private struct MenuReadings: View {
    @ObservedObject var activity: ActivityModel
    @ObservedObject var storage: StorageModel
    let open: (Destination) -> Void

    var body: some View {
        HStack(spacing: 8) {
            let disk = storage.disk
            reading("Disk free", disk.map { ByteFormat.string($0.available) } ?? "—",
                    fraction: disk?.usedFraction ?? 0,
                    color: (disk?.usedFraction ?? 0) > 0.9 ? Theme.danger : Theme.accent) { open(.cleanup(.storage)) }
            let level = activity.memory?.pressureLevel ?? 0
            reading("Memory", activity.memory.map { "\(Int($0.usedFraction * 100))%" } ?? "—",
                    fraction: activity.memory?.usedFraction ?? 0,
                    color: level >= 2 ? Theme.pressureColor(level) : Theme.accent) { open(.monitor(.overview)) }
            reading("Processor", "\(Int((activity.cpuTotal * 100).rounded()))%", fraction: activity.cpuTotal,
                    color: activity.cpuTotal > 0.8 ? Theme.caution : Theme.accent) { open(.monitor(.processes)) }
        }
        .liveActivity(activity)
        .onAppear { storage.refreshDisk() }
    }

    private func reading(_ title: String, _ value: String, fraction: Double, color: Color,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                Text(value).font(Theme.number(14)).lineLimit(1).minimumScaleFactor(0.7)
                MeterBar(fraction: fraction, color: color, height: 3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(CardButtonStyle(padding: 9))
        .accessibilityLabel("\(title) \(value)")
    }
}

/// The one-click cache clean.
private struct MenuCleanRow: View {
    @EnvironmentObject var model: AppViewModel
    @ObservedObject var storage: StorageModel

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.headline).lineLimit(1)
                Text(detail).font(.system(size: 10.5)).foregroundStyle(detailColor).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.isScanning || model.isCleaning {
                ProgressView().controlSize(.small)
            } else {
                Button("Clean") { model.quickCleanCaches() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!model.canQuickClean)
                    .help("Deletes temporary files (caches) straight away. Apps create them again when needed.")
            }
        }
        .card(padding: 10, radius: 10)
    }

    private var title: String {
        if model.isCleaning { return "Cleaning…" }
        if model.isScanning { return "Scanning…" }
        return model.quickCleanBytes > 0 ? "\(ByteFormat.string(model.quickCleanBytes)) of temporary files"
                                         : "All clean"
    }

    private var detail: String {
        if let report = model.lastQuickClean, !model.isCleaning {
            return "Freed \(ByteFormat.string(report.freedBytes)) \(report.date.formatted(.relative(presentation: .named)))"
                + (report.failureCount > 0 ? " · \(report.failureCount) failed" : "")
        }
        return "Safe to delete, no review needed"
    }

    private var detailColor: Color {
        guard let report = model.lastQuickClean, !model.isCleaning else { return Theme.textSecondary }
        return report.failureCount > 0 ? Theme.caution : Theme.safe
    }
}

/// One line in a group: icon, name, an optional second line, and a control on the right.
private struct MenuRow<Control: View>: View {
    let icon: String
    let title: String
    var detail: String?
    var active = false
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Theme.caution : Theme.textSecondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                if let detail {
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 38)
    }
}

/// Shows the chosen length; opens the list of lengths.
private struct DurationButton: View {
    let minutes: Int?
    let list: MenuList
    @Binding var expanded: MenuList?

    var body: some View {
        Button { $expanded.toggle(list) } label: {
            DropdownLabel(text: KeepAwakeModel.durations.first { $0.minutes == minutes }?.label ?? "No limit",
                          expanded: expanded == list)
        }
        .buttonStyle(DropdownButtonStyle())
        .help("Choose how long")
    }
}

private struct DurationGrid: View {
    let selected: Int?
    let pick: (Int?) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
            ForEach(KeepAwakeModel.durations, id: \.label) { duration in
                Button { pick(duration.minutes) } label: {
                    Text(duration.label).frame(maxWidth: .infinity)
                }
                .buttonStyle(MenuOptionStyle(selected: selected == duration.minutes))
            }
        }
        .padding(.leading, 36).padding(.trailing, 10).padding(.bottom, 8)
    }
}

private struct MenuAwakeRow: View {
    @ObservedObject var awake: KeepAwakeModel
    @Binding var expanded: MenuList?

    private var detail: String? {
        if let message = awake.message { return message }
        guard awake.isActive else { return nil }
        guard let end = awake.endsAt else { return "Until you turn it off" }
        return "Until \(end.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        VStack(spacing: 0) {
            MenuRow(icon: awake.isActive ? "cup.and.saucer.fill" : "cup.and.saucer", title: "Keep awake",
                    detail: detail, active: awake.isActive) {
                DurationButton(minutes: awake.minutes, list: .awake, expanded: $expanded)
                MenuSwitch(label: "Keep awake", isOn: awake.isActive) { awake.toggle() }
            }
            if expanded == .awake {
                DurationGrid(selected: awake.minutes) { minutes in
                    awake.start(minutes: minutes)
                    $expanded.toggle(.awake)
                }
            }
        }
    }
}

private struct MenuLidRow: View {
    @ObservedObject var lid: ClosedLidModel
    @Binding var expanded: MenuList?

    private var detail: String? {
        if lid.leftOver { return "Sleep is still switched off" }
        if let message = lid.message { return message }
        guard lid.isOn else { return nil }
        guard let end = lid.endsAt else { return "Until you turn it off" }
        return "Until \(end.formatted(date: .omitted, time: .shortened))"
    }

    var body: some View {
        VStack(spacing: 0) {
            row
            if expanded == .lid {
                DurationGrid(selected: lid.minutes) { minutes in
                    lid.start(minutes: minutes)
                    $expanded.toggle(.lid)
                }
                .disabled(lid.isWorking)
            }
        }
        .task { await lid.refresh() }
    }

    private var row: some View {
        MenuRow(icon: "laptopcomputer", title: "Lid closed", detail: detail,
                active: lid.isOn || lid.leftOver) {
            if lid.isWorking { ProgressView().controlSize(.mini) }
            if lid.leftOver {
                Button("Restore") { Task { await lid.restoreSleep() } }
                    .buttonStyle(DropdownButtonStyle())
                    .disabled(lid.isWorking)
                    .help("Lets your Mac sleep normally again")
            } else {
                DurationButton(minutes: lid.minutes, list: .lid, expanded: $expanded)
                    .disabled(lid.isWorking)
            }
            MenuSwitch(label: "Stay awake with the lid closed", isOn: lid.isOn) { lid.toggle() }
                .disabled(lid.isWorking)
                .help(lid.passwordFree ? "Stay awake with the lid closed"
                                       : "Stay awake with the lid closed. Asks for your Mac password.")
        }
    }
}

/// The active GitHub account; opens a list to switch to another.
private struct MenuGitRow: View {
    @ObservedObject var git: GitAccountsModel
    @Binding var expanded: MenuList?
    let manage: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button { $expanded.toggle(.git) } label: {
                MenuRow(icon: "person.crop.circle", title: "Git account", detail: git.errorMessage) {
                    if git.isSwitching { ProgressView().controlSize(.mini) }
                    Text(git.active?.user ?? "None").font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary).lineLimit(1).truncationMode(.middle)
                    DisclosureChevron(expanded: expanded == .git)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded == .git {
                VStack(alignment: .leading, spacing: 2) {
                    if git.accounts.isEmpty {
                        Text(git.ghInstalled ? "No accounts yet." : "The GitHub CLI (gh) isn't installed.").font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(git.accounts) { account in
                        Button { Task { await git.switchTo(account) } } label: {
                            HStack(spacing: 6) {
                                Text(account.host == "github.com" ? account.user : "\(account.user) · \(account.host)")
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                if account.isActive {
                                    Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold))
                                }
                            }
                        }
                        .buttonStyle(MenuOptionStyle(selected: account.isActive))
                        .disabled(git.isSwitching)
                    }
                    Button("Manage Accounts…", action: manage).buttonStyle(LinkButtonStyle())
                        .padding(.top, 4).padding(.leading, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 28).padding(.trailing, 10).padding(.bottom, 8)
            }
        }
        .onAppear { git.reload() }
    }
}

/// How many services are running; opens to a short list with start and stop buttons.
private struct MenuServicesRow: View {
    @ObservedObject var services: ServicesModel
    @Binding var expanded: MenuList?
    let manage: () -> Void

    private var rowCount: Int { services.brew.count + services.groups.count }

    var body: some View {
        VStack(spacing: 0) {
            Button { $expanded.toggle(.services) } label: {
                MenuRow(icon: "server.rack", title: "Services") {
                    Text("\(services.runningCount) running").font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                    DisclosureChevron(expanded: expanded == .services)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded == .services {
                VStack(alignment: .leading, spacing: 4) {
                    if rowCount == 0 {
                        Text(services.isRefreshing ? "Looking…" : "No services found.")
                            .font(.system(size: 10.5)).foregroundStyle(Theme.textSecondary)
                    } else {
                        ScrollView {
                            VStack(spacing: 4) {
                                ForEach(services.brew) { s in
                                    row(s.name, running: s.isRunning, busy: services.busy.contains(s.id),
                                        locked: s.needsAdmin) {
                                        Task { await services.perform(s.isRunning ? .stop : .start, on: s) }
                                    }
                                }
                                ForEach(services.groups) { g in
                                    row(g.name, running: g.isRunning, busy: services.busy.contains(g.id), locked: false) {
                                        Task { await services.perform(g.isRunning ? .stop : .start, on: g) }
                                    }
                                }
                            }
                        }
                        // Tall enough for a few rows; the rest scrolls, so the panel stays on screen.
                        .frame(height: min(CGFloat(rowCount) * 24, 144))
                    }
                    if let message = services.errorMessage {
                        Text(message).font(.system(size: 10.5)).foregroundStyle(Theme.danger).lineLimit(3)
                    }
                    Button("Manage Services…", action: manage).buttonStyle(LinkButtonStyle())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 36).padding(.trailing, 10).padding(.bottom, 8)
            }
        }
        .onAppear { Task { await services.refresh() } }
    }

    private func row(_ name: String, running: Bool, busy: Bool, locked: Bool, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 7) {
            Circle().fill(running ? Theme.safe : Theme.textTertiary).frame(width: 6, height: 6)
            Text(name).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
            Spacer()
            if busy {
                ProgressView().controlSize(.mini).frame(width: 20, height: 20)
            } else {
                Button(action: toggle) {
                    Image(systemName: locked ? "lock.fill" : running ? "stop.fill" : "play.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(locked ? Theme.textTertiary : running ? Theme.danger : Theme.safe)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(locked)
                .help(locked ? "Runs as root" : running ? "Stop \(name)" : "Start \(name)")
            }
        }
        .frame(height: 20)
    }
}
