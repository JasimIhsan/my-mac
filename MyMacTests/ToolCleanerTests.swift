import XCTest
@testable import MyMac

final class ToolCleanerTests: XCTestCase {
    let fm = FileManager.default
    var base: URL!

    override func setUpWithError() throws {
        base = fm.temporaryDirectory.appendingPathComponent("ToolCleanerTests-\(UUID().uuidString)")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: base) }

    private func makeEnv(roots: [URL] = [], dryRun: Bool = true) -> CleanerEnvironment {
        CleanerEnvironment(shell: ShellRunner(log: { _ in }), log: { _ in },
                           settings: SettingsBox(.init(scanRoots: roots, stalenessDays: 30, dryRun: dryRun, useTrash: false)),
                           permissions: PermissionTracker(), home: base)
    }

    private func mkdir(_ path: String) throws {
        try fm.createDirectory(at: base.appendingPathComponent(path), withIntermediateDirectories: true)
    }
    private func touch(_ path: String, _ text: String = "x") throws {
        try Data(text.utf8).write(to: base.appendingPathComponent(path))
    }

    func testGradleVersionFromDistName() {
        XCTAssertEqual(AndroidCleaner.gradleVersion(fromDistName: "gradle-8.12-all"), "8.12")
        XCTAssertEqual(AndroidCleaner.gradleVersion(fromDistName: "gradle-7.6.4-bin"), "7.6.4")
        XCTAssertNil(AndroidCleaner.gradleVersion(fromDistName: "CACHEDIR.TAG"))
        XCTAssertNil(AndroidCleaner.gradleVersion(fromDistName: "gradle--bin"))
        XCTAssertNil(AndroidCleaner.gradleVersion(fromDistName: "gradle-8.12"))
    }

    func testIDECacheFolderNames() {
        XCTAssertEqual(IDECaches.split("IntelliJIdea2024.3")?.product, "IntelliJIdea")
        XCTAssertEqual(IDECaches.split("IntelliJIdea2024.3")?.version, "2024.3")
        XCTAssertEqual(IDECaches.split("AndroidStudio2024.2")?.product, "AndroidStudio")
        XCTAssertEqual(IDECaches.split("PyCharmCE2023.1")?.product, "PyCharmCE")
        XCTAssertNil(IDECaches.split("Chrome"))
        XCTAssertNil(IDECaches.split("2024.1"))
        XCTAssertNil(IDECaches.split("Rider2024.1-backup"))
    }

    func testVersionCompare() {
        XCTAssertTrue(VersionCompare.less("2024.3", "2025.1"))
        XCTAssertTrue(VersionCompare.less("8.9", "8.12"))
        XCTAssertFalse(VersionCompare.less("8.12", "8.12"))
    }

    func testIDECachesPreselectAllButNewestPerProduct() throws {
        for folder in ["JetBrains/WebStorm2024.3", "JetBrains/WebStorm2025.1", "JetBrains/IntelliJIdea2023.2", "JetBrains/notes"] {
            try mkdir(folder)
            try touch(folder + "/index.bin")
        }
        let items = IDECaches.items(in: base.appendingPathComponent("JetBrains"), cleanerID: "other",
                                    idPrefix: "t:", label: "JetBrains cache", env: makeEnv())
        let selected = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.preselected) })
        XCTAssertEqual(selected, ["WebStorm 2024.3": true, "WebStorm 2025.1": false, "IntelliJIdea 2023.2": false])
    }

    func testCargoFinderNeedsCargoToml() throws {
        try mkdir("rust-app/target/debug")
        try touch("rust-app/Cargo.toml")
        try mkdir("java-app/target/classes")          // Maven output, not Cargo: no Cargo.toml
        try mkdir("rust-app/sub/target")              // inside a project but no Cargo.toml next to it
        try mkdir("web/node_modules/pkg/target")      // never searched inside node_modules
        try touch("web/node_modules/pkg/Cargo.toml")
        let found = OtherToolsCleaner.cargoFinder.find(in: base).map(\.lastPathComponent.description)
        let projects = OtherToolsCleaner.cargoFinder.find(in: base).map { $0.deletingLastPathComponent().lastPathComponent }
        XCTAssertEqual(found, ["target"])
        XCTAssertEqual(projects, ["rust-app"])
    }

    func testAVDDisplayName() throws {
        try mkdir("Pixel_8_API_35.avd")
        try touch("Pixel_8_API_35.avd/config.ini", "hw.ramSize=2048\navd.ini.displayname = Pixel 8 API 35\n")
        XCTAssertEqual(AndroidCleaner.avdDisplayName(base.appendingPathComponent("Pixel_8_API_35.avd")), "Pixel 8 API 35")
        XCTAssertNil(AndroidCleaner.avdDisplayName(base.appendingPathComponent("Missing.avd")))
    }

    func testDeletePathsDeletesBothOrNothing() async throws {
        try mkdir("avd/Old.avd")
        try touch("avd/Old.ini")
        try touch("outside.txt")
        let env = makeEnv()
        let validator = PathValidator(roots: [AllowedRoot(base.appendingPathComponent("avd"), .descendantsOnly)], home: base.path)
        let avd = base.appendingPathComponent("avd/Old.avd"), ini = base.appendingPathComponent("avd/Old.ini")

        // One path outside the allowed root: nothing at all may be removed.
        let bad = CleanItem(id: "bad", cleanerID: "android", name: "bad", detail: "", size: 1, lastModified: nil,
                            risk: .caution, action: .deletePaths([avd, base.appendingPathComponent("outside.txt")]))
        let refused = await env.perform([bad], validator: validator, dryRun: false)
        XCTAssertEqual(refused.failures.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: avd.path))

        // Both inside: both removed (permanent delete in this test environment).
        let good = CleanItem(id: "good", cleanerID: "android", name: "good", detail: "", size: 1, lastModified: nil,
                             risk: .caution, action: .deletePaths([avd, ini]))
        let done = await env.perform([good], validator: validator, dryRun: false)
        XCTAssertTrue(done.failures.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: avd.path))
        XCTAssertFalse(fm.fileExists(atPath: ini.path))
        XCTAssertTrue(fm.fileExists(atPath: base.appendingPathComponent("outside.txt").path))
    }

    func testDryRunDeletesNothing() async throws {
        try mkdir("Code/app/target/debug")
        try touch("Code/app/Cargo.toml")
        let target = base.appendingPathComponent("Code/app/target")
        let env = makeEnv(roots: [base.appendingPathComponent("Code")])
        let item = CleanItem(id: OtherToolsCleaner.cargoPrefix + target.path, cleanerID: "other", name: "app",
                             detail: "", size: 10, lastModified: nil, risk: .safe, action: .delete(target))
        let result = try await OtherToolsCleaner(env: env).clean(items: [item], dryRun: true)
        XCTAssertEqual(result.freedBytes, 10)
        XCTAssertTrue(fm.fileExists(atPath: target.path))
    }
}
