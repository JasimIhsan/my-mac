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

    /// Files whose dates tell us when a project was last worked on.
    static let activityFiles = ["package.json", "package-lock.json", "yarn.lock", "pnpm-lock.yaml",
                                "bun.lockb", "bun.lock", ".git/HEAD", ".git/index"]
    static let finder = ProjectFolderFinder(folderName: "node_modules", extraSkips: ["target"])

    init(env: CleanerEnvironment) { self.env = env }

    var validator: PathValidator {
        PathValidator(roots: env.settings.snapshot.scanRoots.map { AllowedRoot($0, .descendantsOnly) })
    }

    func scan() async -> [CleanItem] {
        noticeBox.notice = nil
        let settings = env.settings.snapshot
        let roots = settings.scanRoots.filter { SizeCalculator.exists($0) }
        guard !roots.isEmpty else {
            noticeBox.notice = CleanerNotice(kind: .info, title: "No scan folders found",
                                             message: "Add folders that contain your projects in Settings.")
            return []
        }

        let found = findAll(in: roots)
        let staleAfter = TimeInterval(settings.stalenessDays) * 86_400
        let now = Date()
        let iCloudRoots = roots.filter(ProjectActivity.isICloud).map(\.path)
        let env = self.env, id = self.id

        let items = await Parallel.compactMap(found) { url -> CleanItem? in
            let skipEvicted = iCloudRoots.contains { PathValidator.isDescendant(url.path, of: $0) }
            let size = env.measure(url, .init(skipEvictedICloudFiles: skipEvicted))
            let project = url.deletingLastPathComponent()
            let activity = ProjectActivity.lastActivity(project: project, files: Self.activityFiles, fallback: url)
            let age = activity.map { now.timeIntervalSince($0) } ?? .infinity
            var item = CleanItem(
                id: "nm:" + url.path, cleanerID: id, name: project.lastPathComponent,
                detail: AppSettings.abbreviate(project), size: size.bytes, lastModified: activity,
                risk: .safe, action: .delete(url), preselected: age >= staleAfter)
            if age < staleAfter { item.note = "Active project (worked on in the last \(settings.stalenessDays) days)" }
            return item
        }

        if items.isEmpty {
            noticeBox.notice = CleanerNotice(kind: .info, title: "No node_modules folders found",
                message: "Searched " + roots.map(AppSettings.abbreviate).joined(separator: ", ") + ".")
        }
        return items.sorted { $0.size > $1.size }
    }

    /// Searches several roots, listing each folder once even when roots overlap.
    private func findAll(in roots: [URL]) -> [URL] {
        var seen = Set<String>()
        return roots.flatMap { findNodeModules(in: $0) }.filter { seen.insert($0.path).inserted }
    }

    /// Top-level node_modules folders under `root` (never ones nested inside another).
    func findNodeModules(in root: URL) -> [URL] {
        Self.finder.find(in: root, permissions: env.permissions)
    }

    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult {
        await env.perform(items, validator: validator, requiredName: "node_modules", dryRun: dryRun)
    }
}
