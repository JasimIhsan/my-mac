import Foundation

/// Homebrew, CocoaPods, pip, Cargo target folders, the Dart/Flutter pub cache and JetBrains IDE caches.
final class OtherToolsCleaner: Cleaner, @unchecked Sendable {
    let id = "other"
    let name = "Other tools"
    let icon = "wrench.and.screwdriver"
    let description = "Homebrew, CocoaPods, pip, Cargo target folders, the Dart/Flutter pub cache and JetBrains caches."
    let riskLevel = RiskLevel.caution

    private let env: CleanerEnvironment
    private let noticeBox = NoticeBox()
    var notice: CleanerNotice? { noticeBox.notice }

    static let cargoPrefix = "other.cargo:"
    static let cargoActivityFiles = ["Cargo.toml", "Cargo.lock", ".git/HEAD", ".git/index"]
    static let cargoFinder = ProjectFolderFinder(folderName: "target", markerFiles: ["Cargo.toml"],
                                                 extraSkips: ["node_modules"])

    /// Folders resolved during the last scan (they come from the tools themselves).
    private let resolved = ResolvedPaths()

    init(env: CleanerEnvironment) { self.env = env }

    var cocoaPodsCache: URL { env.path("Library/Caches/CocoaPods") }
    var defaultPipCache: URL { env.path("Library/Caches/pip") }
    var defaultBrewCache: URL { env.path("Library/Caches/Homebrew") }
    var pubCache: URL {
        ProcessInfo.processInfo.environment["PUB_CACHE"].map { URL(fileURLWithPath: $0) } ?? env.path(".pub-cache")
    }
    var jetBrainsCaches: URL { env.path("Library/Caches/JetBrains") }

    /// Roots for everything except Cargo folders (those are checked against the scan roots).
    var toolValidator: PathValidator {
        var roots = [AllowedRoot(cocoaPodsCache, .selfAndDescendants),
                     AllowedRoot(defaultPipCache, .selfAndDescendants),
                     AllowedRoot(pubCache, .selfAndDescendants),
                     AllowedRoot(jetBrainsCaches, .descendantsOnly)]
        if let pip = resolved.pip { roots.append(AllowedRoot(pip, .selfAndDescendants)) }
        return PathValidator(roots: roots)
    }

    var cargoValidator: PathValidator {
        PathValidator(roots: env.settings.snapshot.scanRoots.map { AllowedRoot($0, .descendantsOnly) })
    }

    func scan() async -> [CleanItem] {
        noticeBox.notice = nil
        async let brew = homebrewItem()
        async let pip = pipItem()
        async let cargo = cargoItems()
        var items: [CleanItem] = []
        if let pods = cocoaPodsItem() { items.append(pods) }
        if let pub = pubCacheItem() { items.append(pub) }
        items += IDECaches.items(in: jetBrainsCaches, cleanerID: id, idPrefix: "other.jetbrains:",
                                 label: "JetBrains cache", env: env)
        if let brew = await brew { items.insert(brew, at: 0) }
        if let pip = await pip { items.append(pip) }
        items += await cargo

        if items.isEmpty {
            noticeBox.notice = CleanerNotice(kind: .info, title: "Nothing to clean",
                message: "No Homebrew, CocoaPods, pip, pub or JetBrains caches, and no Cargo target folders, were found.")
        }
        return items
    }

    // MARK: Homebrew

    private func homebrewItem() async -> CleanItem? {
        guard env.shell.which("brew") != nil else { return nil }
        let r = await env.shell.run("brew", ["--cache"], timeout: 30, quiet: true)
        let cache = homePath(r.succeeded ? r.stdout : "") ?? defaultBrewCache
        guard SizeCalculator.exists(cache) else { return nil }
        let size = env.measure(cache, .init(trackModificationDates: true))
        var item = CleanItem(
            id: "other.brew", cleanerID: id, name: "Homebrew", detail: AppSettings.abbreviate(cache),
            size: size.bytes, lastModified: size.latestModification, risk: .safe,
            action: .shell(tool: "brew", args: ["cleanup", "-s"], fallbackDelete: nil, measure: cache),
            preselected: true)
        item.note = "Runs brew cleanup -s: clears downloads and also removes outdated versions of installed formulae."
        return item
    }

    // MARK: CocoaPods

    private func cocoaPodsItem() -> CleanItem? {
        guard SizeCalculator.exists(cocoaPodsCache) else { return nil }
        let size = env.measure(cocoaPodsCache, .init(trackModificationDates: true))
        guard size.bytes > 0 else { return nil }
        return CleanItem(
            id: "other.cocoapods", cleanerID: id, name: "CocoaPods cache", detail: AppSettings.abbreviate(cocoaPodsCache),
            size: size.bytes, lastModified: size.latestModification, risk: .safe,
            action: .shell(tool: "pod", args: ["cache", "clean", "--all"], fallbackDelete: cocoaPodsCache, measure: cocoaPodsCache),
            preselected: true)
    }

    // MARK: pip

    private func pipItem() async -> CleanItem? {
        var cache = defaultPipCache
        if env.shell.which("pip3") != nil {
            let r = await env.shell.run("pip3", ["cache", "dir"], timeout: 30, quiet: true)
            if r.succeeded, let path = homePath(r.stdout) { cache = path }
        }
        resolved.pip = cache
        guard SizeCalculator.exists(cache) else { return nil }
        let size = env.measure(cache, .init(trackModificationDates: true))
        guard size.bytes > 0 else { return nil }
        return CleanItem(
            id: "other.pip", cleanerID: id, name: "pip cache", detail: AppSettings.abbreviate(cache),
            size: size.bytes, lastModified: size.latestModification, risk: .safe,
            action: .shell(tool: "pip3", args: ["cache", "purge"], fallbackDelete: cache, measure: cache),
            preselected: true)
    }

    // MARK: Dart / Flutter

    private func pubCacheItem() -> CleanItem? {
        guard SizeCalculator.exists(pubCache) else { return nil }
        let size = env.measure(pubCache, .init(trackModificationDates: true))
        guard size.bytes > 0 else { return nil }
        var item = CleanItem(
            id: "other.pub", cleanerID: id, name: "Dart / Flutter pub cache", detail: AppSettings.abbreviate(pubCache),
            size: size.bytes, lastModified: size.latestModification, risk: .caution,
            action: .shell(tool: "dart", args: ["pub", "cache", "clean", "--force"],
                           fallbackDelete: pubCache.appendingPathComponent("hosted"), measure: pubCache))
        item.note = "Also removes globally activated tools (dart pub global activate). "
            + "Projects fetch their packages again with flutter pub get."
        return item
    }

    // MARK: Cargo

    private func cargoItems() async -> [CleanItem] {
        let settings = env.settings.snapshot
        let roots = settings.scanRoots.filter { SizeCalculator.exists($0) }
        var seen = Set<String>()
        let found = roots.flatMap { Self.cargoFinder.find(in: $0, permissions: env.permissions) }
            .filter { seen.insert($0.path).inserted }
        let staleAfter = TimeInterval(settings.stalenessDays) * 86_400
        let now = Date()
        let env = self.env, id = self.id

        return await Parallel.compactMap(found) { url -> CleanItem? in
            let size = env.measure(url)
            guard size.bytes > 0 else { return nil }
            let project = url.deletingLastPathComponent()
            let activity = ProjectActivity.lastActivity(project: project, files: Self.cargoActivityFiles, fallback: url)
            let age = activity.map { now.timeIntervalSince($0) } ?? .infinity
            var item = CleanItem(
                id: Self.cargoPrefix + url.path, cleanerID: id, name: project.lastPathComponent,
                detail: "Cargo target · " + AppSettings.abbreviate(project), size: size.bytes,
                lastModified: activity, risk: .safe, action: .delete(url), preselected: age >= staleAfter)
            item.note = age < staleAfter
                ? "Active project (worked on in the last \(settings.stalenessDays) days)"
                : "Rebuilt by the next cargo build."
            return item
        }
        .sorted { $0.size > $1.size }
    }

    // MARK: Cleaning

    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult {
        let cargo = items.filter { $0.id.hasPrefix(Self.cargoPrefix) }
        let others = items.filter { !$0.id.hasPrefix(Self.cargoPrefix) }
        var result = await env.perform(others, validator: toolValidator, dryRun: dryRun)
        result.merge(await env.perform(cargo, validator: cargoValidator, requiredName: "target", dryRun: dryRun))
        return result
    }

    /// A tool-reported folder, trusted only when it is inside the home folder.
    private func homePath(_ output: String) -> URL? {
        let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.hasPrefix("/"), !path.contains("\n"),
              PathValidator.isDescendant(path, of: env.home.path) else { return nil }
        return URL(fileURLWithPath: path)
    }
}

private final class ResolvedPaths: @unchecked Sendable {
    private let lock = NSLock()
    private var _pip: URL?
    var pip: URL? {
        get { lock.lock(); defer { lock.unlock() }; return _pip }
        set { lock.lock(); _pip = newValue; lock.unlock() }
    }
}
