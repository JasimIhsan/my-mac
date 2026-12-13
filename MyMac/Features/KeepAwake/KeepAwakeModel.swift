import Foundation
import IOKit.pwr_mgt

/// The system calls that stop the Mac sleeping. Replaced in tests.
struct SleepBlocker {
    /// Returns an id to release later, or nil if macOS refused.
    var block: (_ keepDisplayOn: Bool) -> UInt32?
    var release: (UInt32) -> Void

    static let system = SleepBlocker(
        block: { keepDisplayOn in
            var id = IOPMAssertionID(0)
            let type = keepDisplayOn ? kIOPMAssertionTypePreventUserIdleDisplaySleep
                                     : kIOPMAssertionTypePreventUserIdleSystemSleep
            let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "My Mac: Keep Awake" as CFString, &id)
            return result == kIOReturnSuccess ? id : nil
        },
        release: { IOPMAssertionRelease($0) })
}

/// Keeps the Mac from sleeping, for a set time or until turned off. macOS releases it if the app quits.
@MainActor
final class KeepAwakeModel: ObservableObject {
    static let durations: [(label: String, minutes: Int?)] =
        [("15 min", 15), ("30 min", 30), ("1 hour", 60), ("2 hours", 120), ("5 hours", 300), ("No limit", nil)]

    @Published private(set) var isActive = false
    /// When it turns itself off; nil means no limit.
    @Published private(set) var endsAt: Date?
    /// The length last chosen, so turning it on again repeats it.
    @Published private(set) var minutes: Int?
    @Published private(set) var message: String?
    @Published var keepDisplayOn: Bool {
        didSet {
            defaults.set(keepDisplayOn, forKey: "awakeDisplay")
            if isActive { reblock() }
        }
    }
    @Published var startAtLaunch: Bool { didSet { defaults.set(startAtLaunch, forKey: "awakeAtLaunch") } }
    /// Turn off when running on battery at or below this charge.
    @Published var stopOnLowBattery: Bool { didSet { defaults.set(stopOnLowBattery, forKey: "awakeLowBattery") } }
    static let lowBattery = 20

    private let defaults: UserDefaults
    private let blocker: SleepBlocker
    private let battery: () -> BatteryInfo?
    private let now: () -> Date
    private var assertion: UInt32?
    private var watcher: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, blocker: SleepBlocker = .system,
         battery: @escaping () -> BatteryInfo? = PowerReader.battery, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.blocker = blocker
        self.battery = battery
        self.now = now
        keepDisplayOn = defaults.object(forKey: "awakeDisplay") as? Bool ?? true
        startAtLaunch = defaults.bool(forKey: "awakeAtLaunch")
        stopOnLowBattery = defaults.object(forKey: "awakeLowBattery") as? Bool ?? true
        minutes = defaults.object(forKey: "awakeMinutes") as? Int
    }

    func toggle() {
        if isActive { stop() } else { start(minutes: minutes) }
    }

    func start(minutes: Int?) {
        self.minutes = minutes
        defaults.set(minutes, forKey: "awakeMinutes")
        message = nil
        if isBatteryLow {
            stop()
            message = "Not turned on: the battery is at \(Self.lowBattery)% or less."
            return
        }
        endsAt = minutes.map { now().addingTimeInterval(Double($0) * 60) }
        reblock()
        guard isActive else { return }
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                self?.check()
            }
        }
    }

    func stop() {
        watcher?.cancel()
        watcher = nil
        if let assertion { blocker.release(assertion) }
        assertion = nil
        isActive = false
        endsAt = nil
    }

    /// Turns off when the time is up or the battery runs low.
    func check() {
        guard isActive else { return }
        if let endsAt, now() >= endsAt {
            stop()
        } else if isBatteryLow {
            stop()
            message = "Turned off because the battery reached \(Self.lowBattery)%."
        }
    }

    private var isBatteryLow: Bool {
        guard stopOnLowBattery, let reading = battery() else { return false }
        return !reading.onPower && reading.percent <= Self.lowBattery
    }

    private func reblock() {
        if let assertion { blocker.release(assertion) }
        assertion = blocker.block(keepDisplayOn)
        isActive = assertion != nil
        if !isActive {
            endsAt = nil
            message = "macOS didn't allow it. Try again."
        }
    }
}
