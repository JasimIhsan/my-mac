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
                .environmentObject(model.navigator)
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
                Button("Scan Again") { model.rescan() }.keyboardShortcut("r")
            }
            CommandGroup(before: .sidebar) {
                ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { index, item in
                    // Only the first nine have a number key.
                    if index < 9 {
                        Button(item.title) { model.navigator.select(item) }
                            .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                    } else {
                        Button(item.title) { model.navigator.select(item) }
                    }
                }
                Divider()
            }
        }

        // The Log shows raw commands and their output. It isn't in the Window menu; developer builds open it
        // from the toolbar, and release builds have no way to open it.
        Window("Log", id: "log") {
            LogView()
                .environmentObject(model.log)
                .frame(minWidth: 600, minHeight: 300)
        }
        .commandsRemoved()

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
            MenuBarIcon(activity: model.activity, model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar icon. It stays the same laptop whatever is switched on, and changes only to warn,
/// with a pulsing red pill showing the reading, when RAM or CPU is too high.
private struct MenuBarIcon: View {
    @ObservedObject var activity: ActivityModel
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
            Image(systemName: "laptopcomputer").accessibilityLabel("My Mac")
        }
    }
}
