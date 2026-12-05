import Foundation

/// Android Studio / Gradle caches.
/// TODO: implement.
///  - ~/.gradle/caches (.safe); warn first if a Gradle daemon is running, since it holds files open
///  - ~/.gradle/wrapper/dists: keep the newest distribution per major version (.safe)
///  - ~/.android/cache (.safe)
///  - ~/.android/avd/*.avd + matching *.ini (.caution): list with last-modified, preselect none
final class AndroidCleaner: Cleaner, @unchecked Sendable {
    let id = "android"
    let name = "Android / Gradle"
    let icon = "cpu"
    let description = "Gradle caches, Android SDK caches and old emulators (AVDs)."
    let riskLevel = RiskLevel.caution
    var isImplemented: Bool { false }
    var notice: CleanerNotice? {
        CleanerNotice(kind: .info, title: "Coming soon", message: "This cleaner isn't implemented yet.")
    }

    private let env: CleanerEnvironment
    init(env: CleanerEnvironment) { self.env = env }

    func scan() async -> [CleanItem] {
        // TODO: measure ~/.gradle/caches, ~/.android/cache and each AVD.
        []
    }

    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult {
        // TODO: validator roots: ~/.gradle (descendantsOnly), ~/.android/cache (self), ~/.android/avd (descendantsOnly).
        throw CleanerError.notImplemented
    }
}

/// Homebrew, CocoaPods, pip, Cargo, Flutter/Dart and JetBrains.
/// TODO: implement.
///  - Homebrew: size of `brew --cache`; clean with `brew cleanup -s` (.safe)
///  - CocoaPods: ~/Library/Caches/CocoaPods; `pod cache clean --all` with delete fallback (.safe)
///  - pip: `pip3 cache dir` → size; `pip3 cache purge` with delete fallback (.safe)
///  - Cargo: `target/` folders next to a Cargo.toml under the scan roots, like node_modules (.safe)
///  - Flutter/Dart: ~/.pub-cache (.caution: global packages live there too); `dart pub cache clean`
///  - JetBrains: ~/Library/Caches/JetBrains/<product><version>; preselect versions that aren't the newest (.safe)
final class OtherToolsCleaner: Cleaner, @unchecked Sendable {
    let id = "other"
    let name = "Other tools"
    let icon = "wrench.and.screwdriver"
    let description = "Homebrew, CocoaPods, pip, Cargo target folders, Flutter/Dart pub cache and JetBrains caches."
    let riskLevel = RiskLevel.caution
    var isImplemented: Bool { false }
    var notice: CleanerNotice? {
        CleanerNotice(kind: .info, title: "Coming soon", message: "This cleaner isn't implemented yet.")
    }

    private let env: CleanerEnvironment
    init(env: CleanerEnvironment) { self.env = env }

    func scan() async -> [CleanItem] {
        // TODO: one item per tool found (see the list above).
        []
    }

    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult {
        throw CleanerError.notImplemented
    }
}
