import AppKit
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var model: AppViewModel
    @State private var selectedRoot: String?

    var body: some View {
        TabView {
            page { general }.tabItem { Label("General", systemImage: "gearshape") }
            page { cleaning }.tabItem { Label("Cleaning", systemImage: "sparkles") }
            page { Section { ActivitySettings(activity: model.activity) } }
                .tabItem { Label("Monitor", systemImage: "waveform.path.ecg") }
        }
        .frame(width: 540, height: 500)
    }

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Form(content: content).formStyle(.grouped)
    }

    @ViewBuilder private var general: some View {
        Section("Startup") {
            LoginItemSettings(loginItem: model.loginItem)
        }

        Section("App updates") {
            if UpdaterModel.channel == .release {
                LabeledContent("Version") { Text(UpdaterModel.version) }
                Toggle("Check for updates when My Mac opens", isOn: Binding(
                    get: { model.updater.checksAutomatically },
                    set: { model.updater.checksAutomatically = $0 }))
                Text("New versions come from GitHub Releases. Checking sends no information about you or your Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Check for Updates…") {
                        model.updater.showSheet = true
                        model.updater.check()
                    }
                }
            } else {
                sourceUpdates
            }
        }
    }

    @ViewBuilder private var sourceUpdates: some View {
            LabeledContent("Source folder") {
                Text(model.updater.sourceURL.map(AppSettings.abbreviate) ?? "Not set")
                    .lineLimit(1).truncationMode(.middle)
            }
            Text("Update builds My Mac from this folder and installs the new version. "
                 + "Installed: \(UpdaterModel.version) (\(model.updater.installedDescription)).")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Change…") {
                    if let url = UpdaterModel.pickSourceFolder() {
                        model.updater.sourceURL = url
                        model.updater.check()
                    }
                }
                Spacer()
                Button("Check for Updates…") {
                    model.updater.showSheet = true
                    model.updater.check()
                }
            }
    }

    @ViewBuilder private var cleaning: some View {
        Section("When you delete files") {
            Picker("Deleted files", selection: $settings.useTrash) {
                Text("Move to Trash").tag(true)
                Text("Delete permanently").tag(false)
            }
            .pickerStyle(.radioGroup)
            Text("Tool commands (docker, npm cache clean, xcrun simctl…) always remove things directly.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section("Old projects") {
            Stepper(value: $settings.stalenessDays, in: 1...365) {
                Text("Suggest node_modules untouched for \(settings.stalenessDays)+ days")
            }
            Text("A project counts as touched when its package.json, lockfile or git state changes.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section("Folders to scan for projects") {
            List(selection: $selectedRoot) {
                ForEach(settings.scanRoots, id: \.self) { root in
                    HStack {
                        Image(systemName: "folder")
                        Text(root)
                        Spacer()
                        if !FileManager.default.fileExists(atPath: AppSettings.expand(root).path) {
                            Text("Not found").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(root)
                }
            }
            .frame(height: 120)
            HStack {
                Button("Add Folder…", action: addFolder)
                Button("Remove") {
                    settings.scanRoots.removeAll { $0 == selectedRoot }
                    selectedRoot = nil
                }
                .disabled(selectedRoot == nil)
                Spacer()
                Button("Reset to Defaults") { settings.scanRoots = AppSettings.defaultRoots }
            }
            HStack {
                Spacer()
                Button("Scan Now") { model.rescan() }
            }
        }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let path = AppSettings.abbreviate(url)
            // The whole home folder or the disk root would make the node_modules scan very slow.
            guard url.path != "/", url.path != FileManager.default.homeDirectoryForCurrentUser.path else { continue }
            if !settings.scanRoots.contains(path) { settings.scanRoots.append(path) }
        }
    }
}

private struct ActivitySettings: View {
    @ObservedObject var activity: ActivityModel
    @State private var confirmClear = false
    @State private var size: Int64 = 0

    var body: some View {
        Toggle("Warn when RAM or CPU is too high", isOn: $activity.alertsEnabled)
        Text("The menu bar icon turns into a pulsing red badge, and macOS shows a notification.")
            .font(.caption).foregroundStyle(.secondary)
        if activity.alertsEnabled {
            PercentField(title: "Warn when RAM is at or above", value: $activity.ramThresholdPercent, range: 50...99)
            PercentField(title: "Warn when CPU stays at or above", value: $activity.cpuThresholdPercent, range: 50...100)
            Text("Memory pressure turning critical also triggers a warning. CPU has to stay high for a few seconds, so short spikes are ignored.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Show notifications", isOn: $activity.notificationsEnabled)
            if activity.notificationsEnabled { NotificationStatus(activity: activity) }
        }
        Divider()
        Toggle("Record RAM and CPU history", isOn: $activity.recordHistory)
        Text("Every 10 seconds while My Mac is open (including from the menu bar). Stored only on this Mac.")
            .font(.caption).foregroundStyle(.secondary)
        Stepper(value: $activity.historyDays, in: 1...30) {
            Text("Keep history for \(activity.historyDays) day\(activity.historyDays == 1 ? "" : "s")")
        }
        HStack {
            Text("History file: \(ByteFormat.string(size))").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("Clear History…") { confirmClear = true }
        }
        .onAppear { size = activity.store.fileSize() }
        .confirmationDialog("Clear the RAM and CPU history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) {
                activity.clearHistory()
                size = 0
            }
        }
    }
}

private struct NotificationStatus: View {
    @ObservedObject var activity: ActivityModel
    @State private var status: UNAuthorizationStatus = .notDetermined

    var body: some View {
        HStack {
            Text(message).font(.caption).foregroundStyle(status == .denied ? Color.orange : Color.secondary)
            Spacer()
            if status == .denied {
                Button("Open Notification Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else {
                Button("Send Test") { activity.sendTestNotification() }
            }
        }
        .task { status = await activity.notificationStatus() }
    }

    private var message: String {
        switch status {
        case .denied: return "Notifications are off for My Mac in System Settings."
        case .notDetermined: return "macOS will ask to allow notifications."
        default: return "Notifications are on."
        }
    }
}

/// A number you type, kept inside its range. The value is applied when you press Return or leave the field.
private struct PercentField: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { if !$0 { commit() } }
            Text("%").foregroundStyle(.secondary)
        }
        .onAppear { text = String(value) }
        .help("\(range.lowerBound) to \(range.upperBound)")
    }

    private func commit() {
        let digits = text.filter(\.isNumber)
        let number = Int(digits) ?? value
        value = min(range.upperBound, max(range.lowerBound, number))
        text = String(value)
    }
}

private struct LoginItemSettings: View {
    @ObservedObject var loginItem: LoginItem

    var body: some View {
        Toggle("Open My Mac at login", isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
        Text("Starts quietly in the menu bar: no window and no Dock icon. Warnings, history and Quick Clean keep working. "
             + "Click the menu bar icon, then Open My Mac, for the full window.")
            .font(.caption).foregroundStyle(.secondary)
        if loginItem.needsApproval {
            HStack {
                Text("macOS needs your approval in Login Items.").font(.caption).foregroundStyle(.orange)
                Spacer()
                Button("Open Login Items") { loginItem.openSystemSettings() }
            }
        }
        if let message = loginItem.errorMessage {
            Text(message).font(.caption).foregroundStyle(.red)
        }
    }
}
