import AppKit
import Foundation
import UserNotifications

enum ResourceAlertKind: String, CaseIterable, Hashable, Sendable {
    case memory, cpu, pressure
}

/// Decides when memory, CPU or memory pressure count as "too high", with a little hysteresis so a reading
/// that hovers around the limit doesn't flash on and off.
struct ResourceAlertState: Equatable {
    /// Fractions: 0.9 = 90 %.
    var ramThreshold: Double
    var cpuThreshold: Double
    private(set) var active: Set<ResourceAlertKind> = []
    private var cpuStreak = 0

    /// CPU has to stay over its limit for this many samples in a row: a brief spike isn't a problem.
    static let cpuSamplesNeeded = 3
    static let hysteresis = 0.03
    /// kern.memorystatus_vm_pressure_level: 1 normal, 2 warning, 4 critical.
    static let criticalPressure = 4

    init(ramThreshold: Double, cpuThreshold: Double) {
        self.ramThreshold = ramThreshold
        self.cpuThreshold = cpuThreshold
    }

    /// Feeds one reading. Returns the alerts that just switched on.
    @discardableResult
    mutating func update(memoryFraction: Double, cpu: Double, pressure: Int) -> Set<ResourceAlertKind> {
        let before = active

        if memoryFraction >= ramThreshold { active.insert(.memory) }
        else if memoryFraction < ramThreshold - Self.hysteresis { active.remove(.memory) }

        cpuStreak = cpu >= cpuThreshold ? cpuStreak + 1 : 0
        if cpuStreak >= Self.cpuSamplesNeeded { active.insert(.cpu) }
        else if cpu < cpuThreshold - 0.05 { active.remove(.cpu) }

        if pressure >= Self.criticalPressure { active.insert(.pressure) }
        else if pressure < 2 { active.remove(.pressure) }

        return active.subtracting(before)
    }

    mutating func reset() { active = []; cpuStreak = 0 }
}

/// Delivers the warnings as macOS notifications.
protocol AlertNotifying: Sendable {
    func requestAuthorization() async -> Bool
    func authorizationStatus() async -> UNAuthorizationStatus
    func post(id: String, title: String, body: String) async
}

final class SystemAlertNotifier: NSObject, AlertNotifying, UNUserNotificationCenterDelegate, @unchecked Sendable {
    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    func install() { center.delegate = self }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func post(id: String, title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    // Show the banner even while My Mac is the frontmost app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // Clicking the banner brings My Mac forward (and reopens its window if it was closed).
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { NSWorkspace.shared.open(Bundle.main.bundleURL) }
        completionHandler()
    }
}

/// The menu bar icon while something is wrong: a red pill that pulses, with the reading in it.
enum MenuBarAlertImage {
    /// Two reds: the badge breathes between them, so it is always red.
    static let bright = NSColor(srgbRed: 1.0, green: 0.19, blue: 0.19, alpha: 1)
    static let deep = NSColor(srgbRed: 0.62, green: 0.06, blue: 0.08, alpha: 1)

    static func make(text: String, pulse: Bool) -> NSImage {
        let font = NSFont.systemFont(ofSize: 11, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let symbol = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .bold).applying(.init(paletteColors: [.white])))
        let iconWidth: CGFloat = symbol == nil ? 0 : 14
        let size = NSSize(width: ceil(textSize.width) + iconWidth + 16, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            (pulse ? Self.bright : Self.deep).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9).fill()
            var x: CGFloat = 8
            if let symbol {
                let s = symbol.size
                symbol.draw(in: NSRect(x: x, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
                x += iconWidth
            }
            (text as NSString).draw(at: NSPoint(x: x, y: (rect.height - textSize.height) / 2), withAttributes: attributes)
            return true
        }
        image.isTemplate = false
        return image
    }
}
