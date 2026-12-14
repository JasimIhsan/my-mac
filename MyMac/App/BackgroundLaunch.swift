import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// "Open at login": registers My Mac as a login item.
@MainActor
final class LoginItem: ObservableObject {
    @Published private(set) var status: SMAppService.Status = .notRegistered
    @Published private(set) var errorMessage: String?

    init() { refresh() }

    var isOn: Bool { status == .enabled || status == .requiresApproval }
    var needsApproval: Bool { status == .requiresApproval }

    func refresh() { status = SMAppService.mainApp.status }

    func set(_ on: Bool) {
        errorMessage = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            errorMessage = UserMessage.failure(on ? "turn on Open at Login" : "turn off Open at Login", error: error).displayText
        }
        refresh()
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// When macOS starts My Mac at login it should sit quietly in the menu bar: no window, no Dock icon.
/// Opening it from the menu bar (or the Dock) brings both back.
enum BackgroundLaunch {
    /// True from a quiet start until the user first opens the app. The disk scan waits for that,
    /// so logging in isn't slowed down by it.
    @MainActor private(set) static var isQuiet = false
    /// Set once launching has finished and `isQuiet` can be trusted. The menu bar icon appears before that.
    @MainActor static var isDecided = false

    @MainActor static func waitUntilDecided() async {
        while !isDecided, !Task.isCancelled { try? await Task.sleep(nanoseconds: 50_000_000) }
    }
    /// Posted when the user brings a quietly started app forward.
    static let didBecomeRegular = Notification.Name("MyMacDidBecomeRegular")

    /// Set `MYMAC_START_HIDDEN=1` to behave as if started at login (for testing).
    static var shouldStartHidden: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil { return false }
        if env["MYMAC_START_HIDDEN"] == "1" { return true }
        // macOS marks a login-item launch in the "open application" Apple event.
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventID == AEEventID(kAEOpenApplication),
           event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            return true
        }
        // Fallback: registered as a login item and started within two minutes of this login session.
        return SMAppService.mainApp.status == .enabled && startedJustAfterLogin()
    }

    static func startedJustAfterLogin(window: TimeInterval = 120) -> Bool {
        let uid = getuid()
        guard let own = LibProc.bsdInfo(getpid()),
              let session = LibProc.allPIDs().compactMap({ LibProc.bsdInfo($0) })
                  .first(where: { $0.name == "loginwindow" && $0.uid == uid }) else { return false }
        let delta = Double(own.startMicros) / 1_000_000 - Double(session.startMicros) / 1_000_000
        return delta >= 0 && delta < window
    }

    /// Hides the Dock icon and closes the window SwiftUI opens at launch.
    @MainActor static func hide() {
        isQuiet = true
        NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in
            // The window appears a moment after launch; keep closing it until the app has settled.
            for _ in 0..<30 {
                for window in NSApp.windows where window.styleMask.contains(.titled) && window.isVisible {
                    window.close()
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    /// Brings back the Dock icon so the window can be used normally.
    @MainActor static func becomeRegular() {
        isQuiet = false
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NotificationCenter.default.post(name: didBecomeRegular, object: nil)
    }
}

/// My Mac stays in the menu bar until Quit is chosen there.
@MainActor
enum AppQuit {
    private(set) static var allowed = false

    static func now() {
        allowed = true
        NSApp.terminate(nil)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// ⌘Q and the Dock's Quit only close the windows. Logout, restart and shutdown still quit.
    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if AppQuit.allowed || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return .terminateNow
        }
        let reason = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))
        if reason != nil { return .terminateNow }
        for window in NSApp.windows where window.styleMask.contains(.titled) && window.isVisible {
            window.close()
        }
        NSApp.setActivationPolicy(.accessory)
        return .terminateCancel
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if BackgroundLaunch.shouldStartHidden { BackgroundLaunch.hide() }
        BackgroundLaunch.isDecided = true
    }

    // Clicking the Dock icon, a notification or the app in Finder while it runs in the background.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { BackgroundLaunch.becomeRegular() }
        return true
    }
}
