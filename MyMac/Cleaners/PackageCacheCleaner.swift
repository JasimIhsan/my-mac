import Foundation

/// npm, Yarn and pnpm download caches. Uses each tool's own clean command when it's installed,
/// otherwise deletes the cache folder.
final class PackageCacheCleaner: Cleaner, @unchecked Sendable {
    let id = "package-caches"
    let name = "npm / Yarn / pnpm"
    let icon = "archivebox"
    let description = "Package manager download caches. Everything here is downloaded again when needed."
    let riskLevel = RiskLevel.safe

    private let env: CleanerEnvironment
    private let noticeBox = NoticeBox()
    var notice: CleanerNotice? { noticeBox.notice }

    init(env: CleanerEnvironment) { self.env = env }

    var npmCache: URL { env.path(".npm/_cacache") }
    var yarnClassicCache: URL { env.path("Library/Caches/Yarn") }
    var yarnBerryCache: URL { env.path(".yarn/berry/cache") }
    var defaultPnpmStore: URL { env.path("Library/pnpm/store") }

    private var pnpmStore: URL?

    var validator: PathValidator {
        var roots = [AllowedRoot(env.path(".npm"), .descendantsOnly),
                     AllowedRoot(yarnClassicCache, .selfAndDescendants),
                     AllowedRoot(yarnBerryCache, .selfAndDescendants),
                     AllowedRoot(defaultPnpmStore, .selfAndDescendants)]
        if let pnpmStore { roots.append(AllowedRoot(pnpmStore, .selfAndDescendants)) }
        return PathValidator(roots: roots)
    }

    func scan() async -> [CleanItem] {
        noticeBox.notice = nil
        var items: [CleanItem] = []

        if SizeCalculator.exists(npmCache) {
            let size = env.measure(npmCache, .init(trackModificationDates: true))
            items.append(CleanItem(
                id: "npm", cleanerID: id, name: "npm cache", detail: AppSettings.abbreviate(npmCache),
                size: size.bytes, lastModified: size.latestModification, risk: .safe,
                action: .shell(tool: "npm", args: ["cache", "clean", "--force"], fallbackDelete: npmCache, measure: npmCache),
                preselected: true))
        }

        if SizeCalculator.exists(yarnClassicCache) {
            let size = env.measure(yarnClassicCache, .init(trackModificationDates: true))
            // `yarn cache clean` only cleans this folder when the installed yarn is v1.
            let version = await env.shell.run("yarn", ["--version"], timeout: 15, quiet: true)
            let isClassic = version.succeeded && version.stdout.hasPrefix("1.")
            items.append(CleanItem(
                id: "yarn-classic", cleanerID: id, name: "Yarn cache", detail: AppSettings.abbreviate(yarnClassicCache),
                size: size.bytes, lastModified: size.latestModification, risk: .safe,
                action: isClassic
                    ? .shell(tool: "yarn", args: ["cache", "clean"], fallbackDelete: yarnClassicCache, measure: yarnClassicCache)
                    : .delete(yarnClassicCache),
                preselected: true))
        }

        if SizeCalculator.exists(yarnBerryCache) {
            let size = env.measure(yarnBerryCache, .init(trackModificationDates: true))
            items.append(CleanItem(
                id: "yarn-berry", cleanerID: id, name: "Yarn Berry global cache", detail: AppSettings.abbreviate(yarnBerryCache),
                size: size.bytes, lastModified: size.latestModification, risk: .safe,
                action: .delete(yarnBerryCache), preselected: true))
        }

        let store = await resolvePnpmStore()
        pnpmStore = store
        if let store, SizeCalculator.exists(store) {
            let size = env.measure(store, .init(trackHardLinks: true, trackModificationDates: true))
            var item = CleanItem(
                id: "pnpm", cleanerID: id, name: "pnpm store", detail: AppSettings.abbreviate(store),
                size: size.bytes, lastModified: size.latestModification, risk: .safe,
                action: .shell(tool: "pnpm", args: ["store", "prune"], fallbackDelete: store, measure: store),
                preselected: true)
            if size.hardLinkedBytes > 0 {
                item.sizeIsApproximate = true
                item.note = "\(ByteFormat.string(size.hardLinkedBytes)) is hard-linked into projects' node_modules, "
                    + "so only about \(ByteFormat.string(size.exclusiveBytes)) is freed now. "
                    + "`pnpm store prune` removes only packages no project uses."
            }
            items.append(item)
        }

        if items.isEmpty {
            noticeBox.notice = CleanerNotice(kind: .info, title: "No package caches found",
                                             message: "Looked in ~/.npm, ~/Library/Caches/Yarn, ~/.yarn/berry and the pnpm store.")
        }
        return items
    }

    private func resolvePnpmStore() async -> URL? {
        if env.shell.which("pnpm") != nil {
            let r = await env.shell.run("pnpm", ["store", "path"], timeout: 20, quiet: true)
            let path = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            // `pnpm store path` returns the versioned folder (…/store/v3); we measure the store root.
            if r.succeeded, path.hasPrefix("/") {
                var url = URL(fileURLWithPath: path)
                if url.lastPathComponent.hasPrefix("v"), Int(url.lastPathComponent.dropFirst()) != nil {
                    url.deleteLastPathComponent()
                }
                // Only trust it inside the home folder.
                if PathValidator.isDescendant(url.path, of: env.home.path) { return url }
            }
        }
        return SizeCalculator.exists(defaultPnpmStore) ? defaultPnpmStore : nil
    }

    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult {
        await env.perform(items, validator: validator, dryRun: dryRun)
    }
}
