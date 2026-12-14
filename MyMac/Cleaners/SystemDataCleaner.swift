import AppKit
import Foundation

/// Explains what macOS counts as "System Data" and offers the parts that are safe to remove:
/// app caches, logs, simulator runtimes and old device backups.
final class SystemDataCleaner: Cleaner, InsightProviding, @unchecked Sendable {
    let id = "system-data"
    let name = "System Data"
    let icon = "internaldrive"
    let description = "What macOS counts as System Data in Storage settings, and which parts are safe to remove."
    let riskLevel = RiskLevel.danger

    let env: CleanerEnvironment
    private let noticeBox = NoticeBox()
    private let insightBox = InsightBox()
    var notice: CleanerNotice? { noticeBox.notice }
    var insights: [StorageInsight] { insightBox.insights }

    init(env: CleanerEnvironment) { self.env = env }

    var userCaches: URL { env.path("Library/Caches") }
    var userLogs: URL { env.path("Library/Logs") }
    var appSupport: URL { env.path("Library/Application Support") }
    var deviceBackups: URL { appSupport.appendingPathComponent("MobileSync/Backup") }
    var simulatorDevices: URL { env.path("Library/Developer/CoreSimulator/Devices") }

    var validator: PathValidator {
        PathValidator(roots: [AllowedRoot(userCaches, .descendantsOnly),
                              AllowedRoot(userLogs, .descendantsOnly),
                              AllowedRoot(deviceBackups, .descendantsOnly),
                              // Only known cache folders in here; `clean` checks every path again.
                              AllowedRoot(appSupport, .descendantsOnly)])
    }

    // MARK: Scan

    func scan() async -> [CleanItem] {
        noticeBox.notice = nil
        let (running, runningNames) = await MainActor.run {
            let apps = NSWorkspace.shared.runningApplications
            return (Set(apps.compactMap(\.bundleIdentifier)), Set(apps.compactMap { $0.localizedName?.lowercased() }))
        }

        async let caches = scanCaches(running: running)
        async let runtimes = scanRuntimes()
        async let docker = dockerInsight()
        async let snapshots = snapshotInsight()
        async let appDataCaches = scanAppDataCaches(runningIDs: running, runningNames: runningNames)
        let logs = scanLogs()
        let backups = scanBackups()
        let appDataItems = await appDataCaches
        let appDataCacheBytes = appDataItems.reduce(Int64(0)) { $0 + $1.size }
        let support = folderInsight(appSupport, id: "appsupport", title: "App data (Application Support)",
            explanation: "Settings, databases and downloads that apps keep. Remove those from inside each app, "
                + "or uninstall apps you no longer use. "
                + (appDataItems.isEmpty ? "" : "The caches in here (\(ByteFormat.string(appDataCacheBytes))) are under Removable. ")
                + "Folders of macOS and Apple apps aren't measured.",
            handling: .manual, topChildren: 8)
        let devices = folderInsight(simulatorDevices, id: "simdevices", title: "Simulator devices",
            explanation: "Data of each iOS simulator. Erase or delete the ones you don't use in Xcode → "
                + "Window → Devices and Simulators.", handling: .manual)

        let (cacheItems, cacheInsight) = await caches
        let (runtimeItems, runtimeInsight) = await runtimes

        var insights = [cacheInsight, runtimeInsight, logs.1, backups.1, support, devices,
                        await docker, await snapshots, temporaryInsight(), swapInsight(),
                        systemLogsInsight(), purgeableInsight()].compactMap { $0 }
        insights.sort { ($0.size ?? -1) > ($1.size ?? -1) }
        insightBox.insights = insights

        noticeBox.notice = CleanerNotice(kind: .info, title: "About these numbers",
            message: "macOS works out System Data itself, so this breakdown won't add up exactly to the figure in "
                + "System Settings → General → Storage. Parts marked + couldn't be read fully without Full Disk Access.")
        return runtimeItems + cacheItems + appDataItems + logs.0 + backups.0
    }

    // MARK: App caches (~/Library/Caches)

    /// Cache folders other My Mac categories already handle.
    static let ownedElsewhere: [String: String] = [
        "Yarn": "npm / Yarn / pnpm", "Homebrew": "Other tools", "CocoaPods": "Other tools",
        "pip": "Other tools", "JetBrains": "Other tools",
    ]
    /// Caches of macOS itself; left alone.
    static let systemCacheNames: Set<String> = [
        "CloudKit", "GeoServices", "FamilyCircle", "familycircled", "PassKit", "SpeechModelCache",
        "TemporaryItems", "Metadata", "storeassetd", "SiriTTS", "AMSDataMigratorTool",
    ]
    /// Developer tool caches worth explaining.
    static let knownCaches: [String: (risk: RiskLevel, note: String)] = [
        "ms-playwright": (.caution, "Browsers used by Playwright tests. Get them back with npx playwright install."),
        "Cypress": (.caution, "The Cypress test runner. Get it back with npx cypress install."),
        "node-gyp": (.safe, "Node.js headers for building native modules; downloaded again when needed."),
        "go-build": (.safe, "Go build cache; rebuilt on the next go build."),
        "pnpm": (.safe, "pnpm metadata cache; downloaded again when needed."),
    ]
    /// Cache folders named after an app rather than its bundle identifier.
    static let folderBundleIDs: [String: String] = [
        "Google/Chrome": "com.google.Chrome", "BraveSoftware": "com.brave.Browser",
        "Firefox": "org.mozilla.firefox", "Microsoft Edge": "com.microsoft.edgemac",
        "Slack": "com.tinyspeck.slackmacgap", "Spotify": "com.spotify.client",
    ]
    static let minimumItemSize: Int64 = 5_000_000

    /// Folders of macOS and Apple's apps. They are never offered, and never even measured: reading them can
    /// make macOS ask for Contacts, Media Library or other permissions.
    static let appleFolderNames: Set<String> = [
        "AddressBook", "CallHistoryDB", "CallHistoryTransactions", "CloudDocs", "CrashReporter", "DiskImages",
        "FileProvider", "Knowledge", "MobileSync", "SyncServices", "iCloud", "AppStore", "Animoji", "Dock",
        "FaceTime", "Accounts", "icdd", "networkserviceproxy", "CoreParsec", "Mail", "Safari", "Photos",
        "Music", "TV", "Podcasts", "Books", "News", "Stocks", "Weather", "Maps", "Reminders", "Calendars",
        "Contacts", "Messages", "Notes", "Siri", "Spotlight", "Wallpaper", "ControlCenter", "NotificationCenter",
        "HomeKit", "identityservicesd", "AppleMediaServices", "ScreenTimeAgent", "Ubiquity", "PassKit",
        "WebKit", "AddressBookSourceSync", "Quick Look", "MediaAnalysis", "PhotoAnalysis",
    ]

    /// True for caches that belong to macOS (never offered for removal).
    static func isSystemCache(_ name: String) -> Bool {
        isAppleOwned(name) || systemCacheNames.contains(name) || name == Bundle.main.bundleIdentifier
    }

    static func isAppleOwned(_ name: String) -> Bool {
        name.hasPrefix("com.apple.") || name.hasPrefix("group.com.apple.") || appleFolderNames.contains(name)
    }

    /// Measures a folder's direct children, skipping Apple-owned ones. `skipped` counts what wasn't measured.
    private func measureSkippingApple(_ url: URL) -> (size: DirectorySize, skipped: Int) {
        let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        var total = DirectorySize()
        var skipped = 0
        for child in children {
            if Self.isAppleOwned(child.lastPathComponent) { skipped += 1; continue }
            let s = env.measure(child)
            total.bytes += s.bytes
            total.permissionDenied = total.permissionDenied || s.permissionDenied
        }
        return (total, skipped)
    }

    private struct CacheFolder {
        var url: URL
        var label: String       // "com.spotify.client" or "Google/Chrome"
        var size: DirectorySize
    }

    private func scanCaches(running: Set<String>) async -> ([CleanItem], StorageInsight?) {
        guard SizeCalculator.exists(userCaches) else { return ([], nil) }
        // Google keeps Chrome and Android Studio side by side; split it so each is handled on its own.
        var folders: [(URL, String)] = []
        var skippedSystem = 0
        for url in AndroidCleaner.directories(in: userCaches) {
            if Self.isSystemCache(url.lastPathComponent) { skippedSystem += 1; continue }
            if url.lastPathComponent == "Google" {
                for child in AndroidCleaner.directories(in: url) {
                    folders.append((child, "Google/" + child.lastPathComponent))
                }
            } else {
                folders.append((url, url.lastPathComponent))
            }
        }
        let env = self.env
        let measured = await Parallel.compactMap(folders) { url, label in
            CacheFolder(url: url, label: label, size: env.measure(url, .init(trackModificationDates: true)))
        }

        var items: [CleanItem] = []
        var small: [CacheFolder] = []
        for folder in measured where folder.size.bytes > 0 {
            guard let disposition = cacheDisposition(folder.label) else { continue }
            if case .otherCategory = disposition { continue }
            if folder.size.bytes < Self.minimumItemSize { small.append(folder); continue }
            items.append(cacheItem(folder, running: running))
        }
        if !small.isEmpty {
            let total = small.reduce(Int64(0)) { $0 + $1.size.bytes }
            var item = CleanItem(
                id: "sysdata.smallcaches", cleanerID: id, name: "\(small.count) small app caches",
                detail: "Under \(ByteFormat.string(Self.minimumItemSize)) each in ~/Library/Caches", size: total,
                lastModified: small.compactMap(\.size.latestModification).max(), risk: .safe,
                action: .deletePaths(small.map(\.url)), preselected: true)
            item.note = small.map(\.label).sorted().prefix(6).joined(separator: ", ") + (small.count > 6 ? "…" : "")
            items.append(item)
        }

        // Some apps keep two cache folders (e.g. com.brave.Browser and BraveSoftware): tell them apart.
        let nameCounts = Dictionary(grouping: items, by: \.name).mapValues(\.count)
        for i in items.indices where (nameCounts[items[i].name] ?? 0) > 1 {
            if case .delete(let url) = items[i].action { items[i].name += " (\(url.lastPathComponent))" }
        }

        let total = measured.reduce(Int64(0)) { $0 + $1.size.bytes }
        let children = measured.sorted { $0.size.bytes > $1.size.bytes }.prefix(8).map { folder in
            StorageInsight(id: "caches:" + folder.label, title: appName(for: folder.label) ?? folder.label,
                           explanation: AppSettings.abbreviate(folder.url), path: folder.url,
                           size: folder.size.bytes, sizeIsPartial: folder.size.permissionDenied,
                           handling: cacheDisposition(folder.label) ?? .automatic)
        }
        let insight = StorageInsight(
            id: "caches", title: "App caches",
            explanation: "Files apps keep to load faster. Apps rebuild them as needed, so removing them is safe. "
                + "Caches of macOS itself (\(skippedSystem) folders) are left alone and not measured.",
            path: userCaches, size: total,
            sizeIsPartial: skippedSystem > 0 || measured.contains { $0.size.permissionDenied },
            handling: .removableHere, children: Array(children))
        return (items.sorted { $0.size > $1.size }, insight)
    }

    /// nil = belongs to macOS; .otherCategory = another cleaner handles it; .removableHere = offered here.
    private func cacheDisposition(_ label: String) -> StorageInsight.Handling? {
        let top = String(label.split(separator: "/").first ?? Substring(label))
        if Self.isSystemCache(top) { return nil }
        if let owner = Self.ownedElsewhere[top] { return .otherCategory(owner) }
        if label.hasPrefix("Google/AndroidStudio") { return .otherCategory("Android / Gradle") }
        return .removableHere
    }

    private func cacheItem(_ folder: CacheFolder, running: Set<String>) -> CleanItem {
        let bundleID = Self.folderBundleIDs[folder.label] ?? (folder.label.contains(".") ? folder.label : nil)
        let appName = appName(for: folder.label)
        let isRunning = bundleID.map(running.contains) ?? false
        let known = Self.knownCaches[folder.label]
        var item = CleanItem(
            id: "sysdata.cache:" + folder.url.path, cleanerID: id,
            name: (appName ?? folder.label) + " cache", detail: AppSettings.abbreviate(folder.url),
            size: folder.size.bytes, lastModified: folder.size.latestModification,
            risk: known?.risk ?? .safe, action: .delete(folder.url))
        item.note = known?.note ?? "Rebuilt by the app as needed."
        if isRunning {
            item.risk = .caution
            item.note = "\(appName ?? folder.label) is running. Quit it before removing its cache."
        }
        item.preselected = item.risk == .safe
        return item
    }

    private func appName(for label: String) -> String? {
        let bundleID = Self.folderBundleIDs[label] ?? (label.contains(".") ? label : nil)
        guard let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return label.hasPrefix("Google/") ? "Google " + label.dropFirst(7) : nil
        }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: Logs

    private func scanLogs() -> ([CleanItem], StorageInsight?) {
        guard SizeCalculator.exists(userLogs) else { return ([], nil) }
        let children = (try? FileManager.default.contentsOfDirectory(at: userLogs, includingPropertiesForKeys: nil,
                                                                      options: [.skipsHiddenFiles])) ?? []
        let size = env.measure(userLogs, .init(trackModificationDates: true))
        let insight = StorageInsight(id: "logs", title: "Logs and crash reports",
                                     explanation: "Log files and crash reports written by apps. Only useful when debugging a problem.",
                                     path: userLogs, size: size.bytes, sizeIsPartial: size.permissionDenied,
                                     handling: .removableHere)
        guard size.bytes > 0, !children.isEmpty else { return ([], insight) }
        let item = CleanItem(id: "sysdata.logs", cleanerID: id, name: "Logs and crash reports",
                             detail: AppSettings.abbreviate(userLogs) + " · \(children.count) items",
                             size: size.bytes, lastModified: size.latestModification, risk: .safe,
                             action: .deletePaths(children), preselected: true)
        return ([item], insight)
    }

    // MARK: Simulator runtimes

    struct Runtime: Equatable {
        var identifier: String
        var platform: String
        var version: String
        var build: String
        var variant: String?
        var size: Int64
        var lastUsed: Date?
        var deletable: Bool
        var state: String
    }

    /// Parses `xcrun simctl runtime list -j`.
    static func parseRuntimes(_ json: String) -> [Runtime] {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        return root.values.compactMap { r in
            guard let identifier = r["identifier"] as? String else { return nil }
            let platformID = r["platformIdentifier"] as? String ?? ""
            let platform = platformID.contains("watch") ? "watchOS"
                : platformID.contains("appletv") ? "tvOS"
                : platformID.contains("xr") ? "visionOS" : "iOS"
            // "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4" → variant "iPhone19-4"
            var variant: String?
            if let runtimeID = (r["runtimeIdentifier"] as? String)?.components(separatedBy: "SimRuntime.").last {
                let parts = runtimeID.split(separator: "-")
                let versionParts = (r["version"] as? String ?? "").split(separator: ".").count
                if parts.count > versionParts + 1 { variant = parts.dropFirst(versionParts + 1).joined(separator: "-") }
            }
            return Runtime(identifier: identifier, platform: platform, version: r["version"] as? String ?? "?",
                           build: r["build"] as? String ?? "", variant: variant,
                           size: (r["sizeBytes"] as? NSNumber)?.int64Value ?? 0,
                           lastUsed: (r["lastUsedAt"] as? String).flatMap(iso.date(from:)),
                           deletable: r["deletable"] as? Bool ?? true, state: r["state"] as? String ?? "")
        }
        .sorted { ($0.platform, $1.size) < ($1.platform, $0.size) }
    }

    private func scanRuntimes() async -> ([CleanItem], StorageInsight?) {
        guard ShellRunner.hasXcode, env.shell.which("xcrun") != nil else { return ([], nil) }
        let result = await env.shell.run("xcrun", ["simctl", "runtime", "list", "-j"], timeout: 60)
        let runtimes = result.succeeded ? Self.parseRuntimes(result.stdout) : []
        guard !runtimes.isEmpty else { return ([], nil) }

        let counts = Dictionary(grouping: runtimes) { "\($0.platform) \($0.version)" }.mapValues(\.count)
        let items = runtimes.map { r -> CleanItem in
            let key = "\(r.platform) \(r.version)"
            var item = CleanItem(
                id: "sysdata.runtime:" + r.identifier, cleanerID: id, name: "\(key) simulator runtime",
                detail: "Build \(r.build)" + (r.variant.map { " · for \($0) simulators" } ?? "") + " · \(r.state)",
                size: r.size, lastModified: r.lastUsed, risk: .caution,
                action: .shell(tool: "xcrun", args: ["simctl", "runtime", "delete", r.identifier],
                               fallbackDelete: nil, measure: nil))
            var note = r.lastUsed == nil ? "Never used. " : ""
            if (counts[key] ?? 0) > 1 { note += "Another \(key) runtime is also installed. " }
            note += "Xcode downloads it again (Settings → Components) when needed; simulators that use it stop working until then."
            item.note = note
            if !r.deletable { item.blockedReason = "macOS marks this runtime as not deletable." }
            return item
        }
        let insight = StorageInsight(
            id: "runtimes", title: "Simulator runtimes",
            explanation: "iOS, watchOS and other simulator systems that Xcode downloaded. macOS stores them in "
                + "/System/Library/AssetsV2, so they show up as System Data, not Developer.",
            path: nil, size: runtimes.reduce(0) { $0 + $1.size }, handling: .removableHere)
        return (items, insight)
    }

    // MARK: Device backups

    private func scanBackups() -> ([CleanItem], StorageInsight?) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: deviceBackups.path) else { return ([], nil) }
        let backups: [URL]
        do {
            backups = try fm.contentsOfDirectory(at: deviceBackups, includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsHiddenFiles])
        } catch {
            env.permissions.record(deviceBackups)
            return ([], StorageInsight(id: "backups", title: "iPhone and iPad backups",
                                       explanation: "Local device backups. Grant Full Disk Access to see and manage them.",
                                       path: deviceBackups, size: nil, sizeIsPartial: true, handling: .removableHere))
        }
        let items = backups.map { url -> CleanItem in
            let info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist"))
            let device = info?["Device Name"] as? String ?? info?["Display Name"] as? String ?? url.lastPathComponent
            let product = info?["Product Type"] as? String
            let date = info?["Last Backup Date"] as? Date ?? SizeCalculator.modificationDate(url)
            var item = CleanItem(id: "sysdata.backup:" + url.path, cleanerID: id, name: "Backup of \(device)",
                                 detail: (product.map { "\($0) · " } ?? "") + "Device backup",
                                 size: env.measure(url).bytes, lastModified: date, risk: .danger, action: .delete(url))
            item.note = "Only remove it if the device is backed up elsewhere (iCloud or a newer backup)."
            return item
        }
        let insight = StorageInsight(id: "backups", title: "iPhone and iPad backups",
                                     explanation: "Local backups made by Finder. Old ones can be removed if the device is backed up elsewhere.",
                                     path: deviceBackups, size: items.reduce(0) { $0 + $1.size }, handling: .removableHere)
        return (items, insight)
    }

    // MARK: Information only

    private func folderInsight(_ url: URL, id: String, title: String, explanation: String,
                               handling: StorageInsight.Handling, topChildren: Int = 0) -> StorageInsight? {
        guard SizeCalculator.exists(url) else { return nil }
        var total = DirectorySize()
        var children: [StorageInsight] = []
        if topChildren > 0 {
            for child in AndroidCleaner.directories(in: url) {
                if Self.isAppleOwned(child.lastPathComponent) { total.permissionDenied = true; continue }
                let s = env.measure(child)
                total.bytes += s.bytes
                total.permissionDenied = total.permissionDenied || s.permissionDenied
                children.append(StorageInsight(id: id + ":" + child.lastPathComponent, title: child.lastPathComponent,
                                               explanation: AppSettings.abbreviate(child), path: child, size: s.bytes,
                                               sizeIsPartial: s.permissionDenied, handling: handling))
            }
            children = Array(children.sorted { ($0.size ?? 0) > ($1.size ?? 0) }.prefix(topChildren))
        } else {
            total = env.measure(url)
        }
        return StorageInsight(id: id, title: title, explanation: explanation, path: url, size: total.bytes,
                              sizeIsPartial: total.permissionDenied, handling: handling, children: children)
    }

    private func dockerInsight() async -> StorageInsight? {
        guard env.shell.which("docker") != nil else { return nil }
        let info = await env.shell.run("docker", ["info", "--format", "{{.OperatingSystem}}"], timeout: 20, quiet: true)
        guard info.succeeded else { return nil }
        let engine = info.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let table = await env.shell.run("docker", ["system", "df"], timeout: 60, quiet: true)
        let rows = (try? DockerParser.parseSummaryTable(table.stdout)) ?? []
        // The disk image lives in an app container; reading it would trigger a privacy prompt, so estimate instead.
        return StorageInsight(
            id: "docker", title: "\(engine.isEmpty ? "Docker" : engine) virtual disk",
            explanation: "Images, containers, volumes and build cache live in the container engine's disk image. "
                + "Clean them in the Docker category; the disk image may not shrink right away.",
            path: nil, size: rows.isEmpty ? nil : rows.reduce(0) { $0 + $1.size }, sizeIsEstimate: true,
            handling: .otherCategory("Docker"))
    }

    private func snapshotInsight() async -> StorageInsight? {
        let result = await env.shell.run("tmutil", ["listlocalsnapshots", "/"], timeout: 30, quiet: true)
        let count = result.stdout.split(whereSeparator: \.isNewline).filter { $0.contains("com.apple.TimeMachine") }.count
        guard count > 0 else { return nil }
        return StorageInsight(
            id: "snapshots", title: "Time Machine local snapshots",
            explanation: "\(count) snapshot\(count == 1 ? "" : "s") kept on this disk between backups. macOS deletes them "
                + "when it needs space; to remove them now run: tmutil deletelocalsnapshots /",
            path: nil, size: nil, handling: .automatic)
    }

    private func temporaryInsight() -> StorageInsight? {
        var urls = [URL(fileURLWithPath: NSTemporaryDirectory())]
        if let cacheDir = Self.confstrPath(_CS_DARWIN_USER_CACHE_DIR) { urls.append(URL(fileURLWithPath: cacheDir)) }
        var total = DirectorySize()
        var skipped = 0
        for url in urls {
            let (s, n) = measureSkippingApple(url)
            total.bytes += s.bytes
            total.permissionDenied = total.permissionDenied || s.permissionDenied || n > 0
            skipped += n
        }
        return StorageInsight(id: "temp", title: "Temporary files",
                              explanation: "Your temporary and per-user cache folders in /private/var/folders. "
                                + "macOS clears them over time and at restart. Its own folders (\(skipped)) aren't measured.",
                              path: urls.first?.deletingLastPathComponent(), size: total.bytes,
                              sizeIsPartial: total.permissionDenied, handling: .automatic)
    }

    private func swapInsight() -> StorageInsight? {
        let vm = URL(fileURLWithPath: "/private/var/vm")
        let size = env.measure(vm)
        guard size.bytes > 0 else { return nil }
        return StorageInsight(id: "vm", title: "Swap and sleep image",
                              explanation: "Memory macOS writes to disk when RAM is full or the Mac sleeps. "
                                + "Its size follows memory use; a restart shrinks it.",
                              path: vm, size: size.bytes, handling: .automatic)
    }

    private func systemLogsInsight() -> StorageInsight? {
        var total = DirectorySize()
        for path in ["/Library/Caches", "/Library/Logs", "/private/var/log"] {
            let s = env.measure(URL(fileURLWithPath: path))
            total.bytes += s.bytes
            total.permissionDenied = total.permissionDenied || s.permissionDenied
        }
        return StorageInsight(id: "systemfiles", title: "System caches and logs",
                              explanation: "Shared caches and logs in /Library and /private/var. macOS rotates and "
                                + "cleans them itself; removing them needs an administrator.",
                              path: URL(fileURLWithPath: "/Library/Caches"), size: total.bytes,
                              sizeIsPartial: total.permissionDenied, handling: .automatic)
    }

    private func purgeableInsight() -> StorageInsight? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let important = v.volumeAvailableCapacityForImportantUsage, let available = v.volumeAvailableCapacity
        else { return nil }
        let purgeable = important - Int64(available)
        guard purgeable > 0 else { return nil }
        return StorageInsight(id: "purgeable", title: "Purgeable space",
                              explanation: "Space macOS can free on its own when needed (local snapshots, iCloud copies, "
                                + "caches). It's already counted as free for new files.",
                              path: nil, size: purgeable, sizeIsEstimate: true, handling: .automatic)
    }

    static func confstrPath(_ name: Int32) -> String? {
        let length = confstr(name, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(name, &buffer, length) > 0 else { return nil }
        return String(cString: buffer)
    }

    // MARK: Clean

    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult {
        // Application Support holds real app data: there, only known cache folders may go.
        var allowed: [CleanItem] = []
        var refused: [CleanFailure] = []
        for item in items {
            let paths: [URL]
            switch item.action {
            case .delete(let url): paths = [url]
            case .deletePaths(let urls): paths = urls
            case .shell: paths = []
            }
            let bad = paths.first { url in
                PathValidator.isDescendant(url.standardizedFileURL.path, of: appSupport.standardizedFileURL.path)
                    && !PathValidator.isDescendant(url.standardizedFileURL.path, of: deviceBackups.standardizedFileURL.path)
                    && !Self.isAppDataCachePath(url, appSupport: appSupport)
            }
            if let bad {
                env.logError("Refused to delete \(bad.path): not a known cache folder")
                refused.append(CleanFailure(itemName: item.name, message: "Not a known cache folder: \(bad.lastPathComponent)"))
            } else {
                allowed.append(item)
            }
        }
        var result = await env.perform(allowed, validator: validator, dryRun: dryRun)
        result.failures += refused
        return result
    }
}
