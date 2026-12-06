import Foundation

/// Capacity of the startup volume.
struct DiskUsage: Equatable, Sendable {
    var total: Int64
    /// What the Finder calls "available": free space plus space macOS would give back on demand.
    var available: Int64

    var used: Int64 { max(0, total - available) }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    static func read(at url: URL = URL(fileURLWithPath: "/")) -> DiskUsage? {
        guard let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                                         .volumeAvailableCapacityKey]),
              let total = v.volumeTotalCapacity else { return nil }
        let free = v.volumeAvailableCapacityForImportantUsage ?? Int64(v.volumeAvailableCapacity ?? 0)
        return DiskUsage(total: Int64(total), available: free)
    }
}

/// The plain categories the disk is split into. Each one is a handful of well-known folders.
enum StorageKind: String, CaseIterable, Identifiable, Sendable {
    case applications, documents, downloads, media, developer, appData, caches, docker, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .applications: return "Applications"
        case .documents: return "Documents & Desktop"
        case .downloads: return "Downloads"
        case .media: return "Photos, Music & Movies"
        case .developer: return "Developer"
        case .appData: return "App data"
        case .caches: return "Caches"
        case .docker: return "Docker & containers"
        case .system: return "System & other"
        }
    }

    var icon: String {
        switch self {
        case .applications: return "square.grid.2x2.fill"
        case .documents: return "doc.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .media: return "photo.fill"
        case .developer: return "hammer.fill"
        case .appData: return "externaldrive.fill"
        case .caches: return "bolt.horizontal.fill"
        case .docker: return "shippingbox.fill"
        case .system: return "gearshape.fill"
        }
    }

    var detail: String {
        switch self {
        case .applications: return "Apps in /Applications and ~/Applications."
        case .documents: return "Your Documents and Desktop folders."
        case .downloads: return "Everything in Downloads."
        case .media: return "Pictures (Photos library), Music and Movies."
        case .developer: return "~/Developer and Xcode's files (DerivedData, simulators, archives)."
        case .appData: return "What apps keep in Application Support: settings, databases, offline data."
        case .caches: return "Temporary files apps and tools rebuild on their own."
        case .docker: return "The virtual disk of Docker Desktop or OrbStack."
        case .system: return "macOS itself, system files, snapshots, logs and everything not listed above."
        }
    }

    /// Folders measured for this category, relative to the home folder or absolute.
    func folders(home: URL) -> [URL] {
        func h(_ p: String) -> URL { home.appendingPathComponent(p) }
        switch self {
        case .applications: return [URL(fileURLWithPath: "/Applications"), h("Applications")]
        case .documents: return [h("Documents"), h("Desktop")]
        case .downloads: return [h("Downloads")]
        case .media: return [h("Pictures"), h("Music"), h("Movies")]
        case .developer: return [h("Developer"), h("Library/Developer")]
        case .appData: return [h("Library/Application Support")]
        case .caches: return [h("Library/Caches"), h(".npm"), h(".cache"), h(".gradle/caches")]
        case .docker, .system: return []
        }
    }

    /// Folders where macOS asks the user before another app may read them.
    var needsFolderAccess: Bool { [.documents, .downloads, .media].contains(self) }
}

struct StorageCategory: Identifiable, Equatable, Sendable {
    let kind: StorageKind
    /// nil until measured.
    var size: Int64?
    /// Some folders couldn't be read, so the real size is larger.
    var partial = false
    var id: String { kind.rawValue }
}

enum StorageBreakdown {
    /// Measures every folder category. Runs the folders in parallel; the rest (Docker, system) is worked out by the caller.
    static func measure(home: URL, onResult: @escaping @Sendable (StorageKind, Int64, Bool) -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for kind in StorageKind.allCases where !kind.folders(home: home).isEmpty {
                group.addTask(priority: .utility) {
                    var total: Int64 = 0
                    var partial = false
                    for folder in kind.folders(home: home) where SizeCalculator.exists(folder) {
                        let flag = DeniedFlag()
                        let size = SizeCalculator.size(of: folder, onPermissionDenied: { _ in flag.set() })
                        total += size.bytes
                        partial = partial || flag.value || size.permissionDenied
                    }
                    onResult(kind, total, partial)
                }
            }
        }
    }

    /// What's left of the used space after the measured categories: macOS, system files and unlisted folders.
    static func remainder(used: Int64, measured: [Int64]) -> Int64 {
        max(0, used - measured.reduce(0, +))
    }

    private final class DeniedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        func set() { lock.lock(); flag = true; lock.unlock() }
        var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    }
}
