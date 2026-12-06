import SwiftUI

@main
struct MyMacApp: App {
    @StateObject private var model = AppViewModel()

    var body: some Scene {
        Window("My Mac", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.settings)
                .environmentObject(model.history)
                .frame(minWidth: 980, minHeight: 600)
                .task {
                    // Scan on launch, but not when the app is only hosting unit tests.
                    let underTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
                    if !underTests, model.states.values.allSatisfy({ !$0.hasScanned }) { model.rescan() }
                    if !underTests {
                        model.updater.check()
                        model.activity.start()
                    }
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
            MenuBarIcon(activity: model.activity)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar icon: the drive icon normally, a pulsing red/orange pill with the reading when RAM or CPU is too high.
private struct MenuBarIcon: View {
    @ObservedObject var activity: ActivityModel

    var body: some View {
        if let badge = activity.alertBadge {
            Image(nsImage: MenuBarAlertImage.make(text: badge, pulse: activity.pulse))
        } else {
            Image(systemName: "externaldrive.badge.checkmark")
        }
    }
}
