import Foundation
import SwiftUI

/// Free and used space on the startup disk, split into a few plain categories.
@MainActor
final class StorageModel: ObservableObject {
    @Published private(set) var disk: DiskUsage?
    @Published private(set) var categories: [StorageCategory] = StorageKind.allCases.map { StorageCategory(kind: $0) }
    @Published private(set) var isMeasuring = false
    @Published private(set) var measuredAt: Date?
    @Published private(set) var volumeName = "Macintosh HD"

    private var task: Task<Void, Never>?
    private let home: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
        refreshDisk()
    }

    func refreshDisk() {
        disk = DiskUsage.read()
        if let name = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeNameKey]).volumeName { volumeName = name }
        recomputeSystem()
    }

    /// Measures the folders in the background. `dockerBytes` comes from the Docker/System Data scan.
    func measure(dockerBytes: Int64?) {
        guard !isMeasuring else { return }
        isMeasuring = true
        refreshDisk()
        setDocker(dockerBytes)
        let home = home
        task = Task {
            await StorageBreakdown.measure(home: home) { kind, size, partial in
                Task { @MainActor in self.set(kind, size: size, partial: partial) }
            }
            // Let the last results land before closing out.
            try? await Task.sleep(nanoseconds: 200_000_000)
            isMeasuring = false
            measuredAt = Date()
            refreshDisk()
        }
    }

    func setDocker(_ bytes: Int64?) {
        set(.docker, size: bytes ?? 0, partial: false)
    }

    func size(of kind: StorageKind) -> Int64? { categories.first { $0.kind == kind }?.size }

    private func set(_ kind: StorageKind, size: Int64, partial: Bool) {
        guard let i = categories.firstIndex(where: { $0.kind == kind }) else { return }
        categories[i].size = size
        categories[i].partial = partial
        recomputeSystem()
    }

    /// The rest of the used space once every measured category is taken out.
    private func recomputeSystem() {
        guard let disk, let i = categories.firstIndex(where: { $0.kind == .system }) else { return }
        let others = categories.filter { $0.kind != .system }
        // Wait until every folder has a number; before that the remainder would be misleading.
        guard others.allSatisfy({ $0.size != nil }) else { categories[i].size = nil; return }
        categories[i].size = StorageBreakdown.remainder(used: disk.used, measured: others.compactMap(\.size))
    }
}
