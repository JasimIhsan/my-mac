import Foundation

/// Gradle caches and wrapper downloads, Android SDK cache, Android Studio caches and emulators (AVDs).
final class AndroidCleaner: Cleaner, @unchecked Sendable {
    let id = "android"
    let name = "Android / Gradle"
    let icon = "cpu"
    let description = "Gradle caches and old Gradle versions, the Android SDK cache, old Android Studio caches and emulators (AVDs)."
    let riskLevel = RiskLevel.caution

    private let env: CleanerEnvironment
    private let noticeBox = NoticeBox()
    var notice: CleanerNotice? { noticeBox.notice }

    init(env: CleanerEnvironment) { self.env = env }

    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    var gradleHome: URL {
        environment["GRADLE_USER_HOME"].map { URL(fileURLWithPath: $0) } ?? env.path(".gradle")
    }
    var gradleCaches: URL { gradleHome.appendingPathComponent("caches") }
    var wrapperDists: URL { gradleHome.appendingPathComponent("wrapper/dists") }
    var androidCache: URL { env.path(".android/cache") }
    var avdHome: URL {
        environment["ANDROID_AVD_HOME"].map { URL(fileURLWithPath: $0) } ?? env.path(".android/avd")
    }
    var studioCaches: URL { env.path("Library/Caches/Google") }

    var validator: PathValidator {
        PathValidator(roots: [AllowedRoot(gradleCaches, .selfAndDescendants),
                              AllowedRoot(wrapperDists, .descendantsOnly),
                              AllowedRoot(androidCache, .selfAndDescendants),
                              AllowedRoot(avdHome, .descendantsOnly),
                              AllowedRoot(studioCaches, .descendantsOnly)])
    }

    func scan() async -> [CleanItem] {
        noticeBox.notice = nil
        async let daemonRunning = isGradleDaemonRunning()
        var items: [CleanItem] = []

        if SizeCalculator.exists(gradleCaches) {
            let size = env.measure(gradleCaches, .init(trackModificationDates: true))
            var item = CleanItem(id: "android.gradle-caches", cleanerID: id, name: "Gradle caches",
                                 detail: AppSettings.abbreviate(gradleCaches), size: size.bytes,
                                 lastModified: size.latestModification, risk: .safe,
                                 action: .delete(gradleCaches), preselected: true)
            item.note = "Dependencies and build outputs are downloaded or rebuilt on the next Gradle build."
            if await daemonRunning {
                item.preselected = false
                item.note = "A Gradle daemon is running and may be using these files. Stop it first "
                    + "(./gradlew --stop in your project, or quit Android Studio)."
            }
            items.append(item)
        }

        items += scanWrapperDists()

        if SizeCalculator.exists(androidCache) {
            let size = env.measure(androidCache, .init(trackModificationDates: true))
            if size.bytes > 0 {
                items.append(CleanItem(id: "android.sdk-cache", cleanerID: id, name: "Android SDK cache",
                                       detail: AppSettings.abbreviate(androidCache), size: size.bytes,
                                       lastModified: size.latestModification, risk: .safe,
                                       action: .delete(androidCache), preselected: true))
            }
        }

        items += IDECaches.items(in: studioCaches, cleanerID: id, idPrefix: "android.studio:",
                                 label: "Android Studio cache", env: env) { $0.hasPrefix("AndroidStudio") }
        items += scanAVDs()

        if items.isEmpty {
            noticeBox.notice = CleanerNotice(kind: .info, title: "Nothing to clean",
                message: "No Gradle caches, Android SDK cache, Android Studio caches or emulators were found.")
        }
        return items
    }

    private func isGradleDaemonRunning() async -> Bool {
        await env.shell.run("pgrep", ["-f", "GradleDaemon"], timeout: 10, quiet: true).exitCode == 0
    }

    /// "gradle-8.12-all" → "8.12"
    static func gradleVersion(fromDistName name: String) -> String? {
        guard name.hasPrefix("gradle-") else { return nil }
        var rest = name.dropFirst("gradle-".count)
        for suffix in ["-bin", "-all"] where rest.hasSuffix(suffix) {
            rest = rest.dropLast(suffix.count)
            return rest.isEmpty ? nil : String(rest)
        }
        return nil
    }

    private func scanWrapperDists() -> [CleanItem] {
        let dists = Self.directories(in: wrapperDists).compactMap { url -> (URL, String)? in
            Self.gradleVersion(fromDistName: url.lastPathComponent).map { (url, $0) }
        }
        // Keep the newest version of each major release unselected: projects most likely still use it.
        let newestPerMajor = Dictionary(grouping: dists) { $0.1.split(separator: ".").first.map(String.init) ?? $0.1 }
            .compactMapValues { group in group.max { VersionCompare.less($0.1, $1.1) }?.0 }
        let keep = Set(newestPerMajor.values)

        return dists.map { url, version in
            let size = env.measure(url)
            var item = CleanItem(id: "android.wrapper:" + url.path, cleanerID: id, name: "Gradle \(version)",
                                 detail: "Gradle wrapper · " + url.lastPathComponent, size: size.bytes,
                                 lastModified: SizeCalculator.modificationDate(url), risk: .safe,
                                 action: .delete(url), preselected: !keep.contains(url))
            item.note = keep.contains(url)
                ? "Newest Gradle \(version.split(separator: ".").first ?? "") download; projects probably still use it."
                : "A project that uses this version downloads it again on its next build."
            return item
        }
        .sorted { $0.size > $1.size }
    }

    private func scanAVDs() -> [CleanItem] {
        Self.directories(in: avdHome).filter { $0.pathExtension == "avd" }.map { avd in
            let base = avd.deletingPathExtension().lastPathComponent
            let ini = avdHome.appendingPathComponent(base + ".ini")
            let size = env.measure(avd, .init(trackModificationDates: true))
            let display = Self.avdDisplayName(avd) ?? base.replacingOccurrences(of: "_", with: " ")
            var item = CleanItem(
                id: "android.avd:" + avd.path, cleanerID: id, name: display,
                detail: "Emulator · " + AppSettings.abbreviate(avd), size: size.bytes,
                lastModified: size.latestModification, risk: .caution,
                action: SizeCalculator.exists(ini) ? .deletePaths([avd, ini]) : .delete(avd))
            item.note = "Deletes the emulator and everything on it. Create it again in Android Studio's Device Manager."
            return item
        }
    }

    /// Reads `avd.ini.displayname` from the emulator's config.ini.
    static func avdDisplayName(_ avd: URL) -> String? {
        guard let text = try? String(contentsOf: avd.appendingPathComponent("config.ini"), encoding: .utf8) else { return nil }
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == "avd.ini.displayname", !parts[1].isEmpty { return parts[1] }
        }
        return nil
    }

    static func directories(in url: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    }

    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult {
        await env.perform(items, validator: validator, dryRun: dryRun)
    }
}

/// Per-version IDE cache folders like "IntelliJIdea2024.3" or "AndroidStudio2024.2".
enum IDECaches {
    /// "WebStorm2025.1" → ("WebStorm", "2025.1"); nil when the name doesn't end in a version.
    static func split(_ folder: String) -> (product: String, version: String)? {
        guard let start = folder.firstIndex(where: \.isNumber), start != folder.startIndex else { return nil }
        let version = folder[start...]
        guard version.allSatisfy({ $0.isNumber || $0 == "." }), version.first?.isNumber == true else { return nil }
        return (String(folder[..<start]), String(version))
    }

    /// One item per version folder; every version except the newest of each product is pre-selected.
    static func items(in parent: URL, cleanerID: String, idPrefix: String, label: String,
                      env: CleanerEnvironment, include: (String) -> Bool = { _ in true }) -> [CleanItem] {
        let folders = AndroidCleaner.directories(in: parent).compactMap { url -> (URL, String, String)? in
            guard include(url.lastPathComponent), let parts = split(url.lastPathComponent) else { return nil }
            return (url, parts.product, parts.version)
        }
        let newest = Set(Dictionary(grouping: folders, by: \.1)
            .compactMapValues { $0.max { VersionCompare.less($0.2, $1.2) }?.0 }.values)

        return folders.map { url, product, version in
            let size = env.measure(url, .init(trackModificationDates: true))
            let isNewest = newest.contains(url)
            var item = CleanItem(
                id: idPrefix + url.path, cleanerID: cleanerID, name: "\(product) \(version)",
                detail: "\(label) · " + AppSettings.abbreviate(url), size: size.bytes,
                lastModified: size.latestModification ?? SizeCalculator.modificationDate(url),
                risk: .safe, action: .delete(url), preselected: !isNewest)
            item.note = isNewest
                ? "Newest installed version: the IDE rebuilds its indexes after cleaning, so the next start is slow."
                : "Caches of an older IDE version."
            return item
        }
        .sorted { $0.size > $1.size }
    }
}
