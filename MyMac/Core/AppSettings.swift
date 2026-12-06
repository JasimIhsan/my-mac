import Foundation

/// A copy of the settings that background cleaners can read safely.
struct SettingsSnapshot: Sendable {
    var scanRoots: [URL]
    var stalenessDays: Int
    var dryRun: Bool
    var useTrash: Bool
}

final class SettingsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: SettingsSnapshot
    init(_ value: SettingsSnapshot) { self.value = value }
    var snapshot: SettingsSnapshot {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let defaultRoots = ["~/Developer", "~/Projects", "~/Documents"]
    static let defaultStalenessDays = 30

    private enum Key {
        static let roots = "scanRoots", staleness = "stalenessDays", dryRun = "dryRun", trash = "useTrash"
    }

    private let defaults: UserDefaults
    let box: SettingsBox

    @Published var scanRoots: [String] { didSet { persist() } }
    @Published var stalenessDays: Int { didSet { persist() } }
    @Published var dryRun: Bool { didSet { persist() } }
    @Published var useTrash: Bool { didSet { persist() } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [Key.dryRun: false, Key.trash: true, Key.staleness: Self.defaultStalenessDays])
        scanRoots = defaults.stringArray(forKey: Key.roots) ?? Self.defaultRoots
        stalenessDays = max(1, defaults.integer(forKey: Key.staleness))
        dryRun = defaults.bool(forKey: Key.dryRun)
        useTrash = defaults.bool(forKey: Key.trash)
        box = SettingsBox(SettingsSnapshot(scanRoots: [], stalenessDays: 30, dryRun: true, useTrash: true))
        box.snapshot = snapshot
    }

    var snapshot: SettingsSnapshot {
        SettingsSnapshot(scanRoots: scanRoots.map(Self.expand), stalenessDays: stalenessDays,
                         dryRun: dryRun, useTrash: useTrash)
    }

    private func persist() {
        defaults.set(scanRoots, forKey: Key.roots)
        defaults.set(stalenessDays, forKey: Key.staleness)
        defaults.set(dryRun, forKey: Key.dryRun)
        defaults.set(useTrash, forKey: Key.trash)
        box.snapshot = snapshot
    }

    nonisolated static func expand(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
    }

    nonisolated static func abbreviate(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
