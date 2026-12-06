import Foundation

/// The caches that are safe to remove without looking at them one by one.
///
/// Only whole-cache items from the existing cleaners qualify, and only when the cleaner itself judged them Safe
/// and selected them (an app that is running, or a Gradle daemon that's busy, is held back). Nothing here is
/// user data: the apps and tools rebuild every one of these on their own. Docker, `node_modules`, simulators,
/// backups, logs, archives and anything marked Caution or Danger are never part of it.
enum QuickClean {
    /// Exact item ids.
    static let ids: Set<String> = [
        "npm", "yarn-classic", "yarn-berry", "pnpm",
        "other.brew", "other.cocoapods", "other.pip",
        "xcode.simcaches", "android.gradle-caches", "android.sdk-cache",
        "sysdata.smallcaches", "sysdata.appdata.small",
    ]
    /// Item ids that continue with a path: a per-app cache folder, Xcode's DerivedData, an app's own cache folders.
    static let prefixes = ["sysdata.cache:", "sysdata.appdata:", "xcode.dd:"]

    static func isEligible(_ item: CleanItem) -> Bool {
        guard item.risk == .safe, item.isCleanable, item.safety?.isSafe ?? true else { return false }
        guard ids.contains(item.id) || prefixes.contains(where: item.id.hasPrefix) else { return false }
        // The cleaner decides when a "safe" cache is still in use (a running Gradle daemon).
        return item.preselected || item.id == "sysdata.appdata.small"
    }

    static func items(in all: [CleanItem]) -> [CleanItem] {
        all.filter(isEligible).sorted { $0.size > $1.size }
    }
}
