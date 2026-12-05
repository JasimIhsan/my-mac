import Foundation

/// Finds node_modules folders under the scan roots. Pre-selects projects nobody has touched for a while.
final class NodeModulesCleaner: Cleaner, @unchecked Sendable {
    let id = "node-modules"
    let name = "node_modules"
    let icon = "folder.badge.gearshape"
    let description = "Dependency folders in your projects. Restore one with npm/yarn/pnpm install."
    let riskLevel = RiskLevel.safe

    private let env: CleanerEnvironment
    private let noticeBox = NoticeBox()
    var notice: CleanerNotice? { noticeBox.notice }

    /// Folders never walked into while searching.
    static let skippedDirectoryNames: Set<String> = [
        "Library", ".Trash", ".git", ".hg", ".svn", "Pods", "DerivedData", ".build", "build", "dist",
        ".next", ".nuxt", ".cache", ".gradle", "target", "venv", ".venv", "__pycache__", "Applications",
    ]
    /// Files whose dates tell us when a project was last worked on.
    static let activityFiles = ["package.json", "package-lock.json", "yarn.lock", "pnpm-lock.yaml",
                                "bun.lockb", "bun.lock", ".git/HEAD", ".git/index"]
    static let maxDepth = 10

    init(env: CleanerEnvironment) { self.env = env }

    private var roots: [URL] { env.settings.snapshot.scanRoots }

    var validator: PathValidator {
        PathValidator(roots: roots.map { AllowedRoot($0, .descendantsOnly) })
    }

    func scan() async -> [CleanItem] {
        noticeBox.notice = nil
        let settings = env.settings.snapshot
        let existingRoots = settings.scanRoots.filter { SizeCalculator.exists($0) }
        guard !existingRoots.isEmpty else {
            noticeBox.notice = CleanerNotice(kind: .info, title: "No scan folders found",
                                             message: "Add folders that contain your projects in Settings.")
            return []
        }

        // Find candidates (skipping roots nested inside other roots, so nothing is listed twice).
        var found: [URL] = []
        var seen = Set<String>()
        for root in existingRoots {
            if Task.isCancelled { break }
            for url in findNodeModules(in: root) where seen.insert(url.path).inserted {
                found.append(url)
            }
        }

        let staleAfter = TimeInterval(settings.stalenessDays) * 86_400
        let now = Date()
        let iCloudRoots = Set(existingRoots.filter(Self.isICloud).map(\.path))

        // Measure in parallel, a few folders at a time.
        let items = await withTaskGroup(of: CleanItem?.self) { group -> [CleanItem] in
            var results: [CleanItem] = []
            var iterator = found.makeIterator()
            let width = 4
            func addNext() -> Bool {
                guard let url = iterator.next() else { return false }
                let skipEvicted = iCloudRoots.contains { PathValidator.isDescendant(url.path, of: $0) }
                group.addTask { [env, id] in
                    guard !Task.isCancelled else { return nil }
                    let size = env.measure(url, .init(skipEvictedICloudFiles: skipEvicted))
                    let project = url.deletingLastPathComponent()
                    let activity = Self.lastActivity(project: project, nodeModules: url)
                    let age = activity.map { now.timeIntervalSince($0) } ?? .infinity
                    var item = CleanItem(
                        id: "nm:" + url.path, cleanerID: id, name: project.lastPathComponent,
                        detail: AppSettings.abbreviate(project), size: size.bytes, lastModified: activity,
                        risk: .safe, action: .delete(url), preselected: age >= staleAfter)
                    if age < staleAfter { item.note = "Active project (worked on in the last \(settings.stalenessDays) days)" }
                    return item
                }
                return true
            }
            for _ in 0..<width where addNext() {}
            while let next = await group.next() {
                if let next { results.append(next) }
                _ = addNext()
            }
            return results
        }

        if items.isEmpty {
            noticeBox.notice = CleanerNotice(kind: .info, title: "No node_modules folders found",
                message: "Searched " + existingRoots.map(AppSettings.abbreviate).joined(separator: ", ") + ".")
        }
        return items.sorted { $0.size > $1.size }
    }

    /// Walks a root, returning top-level node_modules folders (never ones nested inside another).
    func findNodeModules(in root: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        let permissions = env.permissions
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants],
            errorHandler: { url, error in
                if SizeCalculator.isPermissionError(error) { permissions.record(url) }
                return true
            }) else { return [] }

        let rootDepth = root.pathComponents.count
        var found: [URL] = []
        for case let url as URL in enumerator {
            if Task.isCancelled { break }
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isDirectory == true,
                  v.isSymbolicLink != true else { continue }
            let name = url.lastPathComponent
            if name == "node_modules" {
                found.append(url)
                enumerator.skipDescendants() // never report nested node_modules
            } else if Self.skippedDirectoryNames.contains(name)
                        || (name.hasPrefix(".") && name != ".github")
                        || url.pathComponents.count - rootDepth >= Self.maxDepth {
                enumerator.skipDescendants()
            }
        }
        return found
    }

    /// Newest date among the project's manifest, lockfiles and git state; falls back to node_modules itself.
    static func lastActivity(project: URL, nodeModules: URL) -> Date? {
        let dates = activityFiles.compactMap { SizeCalculator.modificationDate(project.appendingPathComponent($0)) }
        return dates.max() ?? SizeCalculator.modificationDate(nodeModules)
    }

    static func isICloud(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
            || url.path.contains("/Library/Mobile Documents/")
    }

    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult {
        await env.perform(items, validator: validator, requiredName: "node_modules", dryRun: dryRun)
    }
}
