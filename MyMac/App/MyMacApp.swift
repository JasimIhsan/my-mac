import SwiftUI

@main
struct MyMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppViewModel()

    var body: some Scene {
        Window("My Mac", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.settings)
                .environmentObject(model.history)
                .frame(minWidth: 980, minHeight: 600)
                .task { model.launch() }
                .onReceive(NotificationCenter.default.publisher(for: BackgroundLaunch.didBecomeRegular)) { _ in
                    model.scanIfNeeded()
                }
        }
        .defaultSize(width: 1220, height: 800)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    model.updater.showSheet = true
                    model.updater.check()
                }
            }
            CommandGroup(after: .newItem) {
                Button("Rescan") { model.rescan() }.keyboardShortcut("r")
            }
        }

        Window("Log", id: "log") {
            LogView()
                .environmentObject(model.log)
                .frame(minWidth: 600, minHeight: 300)
        }

        Settings {
            SettingsView()
                .environmentObject(model.settings)
                .environmentObject(model)
        }

        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
                .environmentObject(model.settings)
        } label: {
            MenuBarIcon(activity: model.activity, git: model.git, model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar icon: the drive icon and active Git account normally, a pulsing red/orange pill with the reading when RAM or CPU is too high.
private struct MenuBarIcon: View {
    @ObservedObject var activity: ActivityModel
    @ObservedObject var git: GitAccountsModel
    let model: AppViewModel

    var body: some View {
        content
            // The window may never open (started at login), so the menu bar icon also starts the background work.
            .task { model.launch() }
    }

    @ViewBuilder private var content: some View {
        if let badge = activity.alertBadge {
            Image(nsImage: MenuBarAlertImage.make(text: badge, pulse: activity.pulse))
        } else {
            HStack(spacing: 4) {
                Image(systemName: "externaldrive.badge.checkmark")
                if let user = git.active?.user { Text(user) }
            }
        }
    }
}
