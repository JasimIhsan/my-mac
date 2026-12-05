import XCTest
@testable import MyMac

final class UninstallerTests: XCTestCase {
    private func app(_ id: String, name: String, team: String? = nil, keys: [String]? = nil) -> InstalledApp {
        InstalledApp(url: URL(fileURLWithPath: "/Applications/\(name).app"), name: name, bundleID: id, version: "1.0",
                     teamID: team, nameKeys: keys ?? [name.lowercased()], isAppStore: false)
    }

    func testBaseNameStripsExtensionsAndHostIDs() {
        XCTAssertEqual(AppUninstaller.baseName(of: "com.spotify.client.plist"), "com.spotify.client")
        XCTAssertEqual(AppUninstaller.baseName(of: "com.spotify.client.savedState"), "com.spotify.client")
        XCTAssertEqual(AppUninstaller.baseName(of: "com.spotify.client.binarycookies"), "com.spotify.client")
        XCTAssertEqual(AppUninstaller.baseName(of: "com.foo.App.2D1A6C4B-8E3F-4A6B-9C1D-0E2F3A4B5C6D.plist"), "com.foo.App")
        XCTAssertEqual(AppUninstaller.baseName(of: "Spotify"), "Spotify")
    }

    func testMatchesByBundleIDNameTeamAndCrashReports() {
        let spotify = app("com.spotify.client", name: "Spotify", team: "2FNC3A47ZF")
        func m(_ entry: String, _ location: String = "Application Support") -> Leftover.Match? {
            AppUninstaller.match(entry: entry, location: location, app: spotify)
        }
        XCTAssertEqual(m("com.spotify.client"), .bundleID)
        XCTAssertEqual(m("com.spotify.client.plist", "Preferences"), .bundleID)
        XCTAssertEqual(m("com.spotify.client.helper"), .bundleID)
        XCTAssertEqual(m("group.com.spotify.client", "Group Containers"), .bundleID)
        XCTAssertEqual(m("2FNC3A47ZF.com.spotify.client.share", "Group Containers"), .bundleID)
        XCTAssertEqual(m("2FNC3A47ZF.shared", "Group Containers"), .developer)
        XCTAssertEqual(m("Spotify"), .name)
        XCTAssertEqual(m("Spotify-2026-01-02-101010.ips", "Crash reports"), .name)
        XCTAssertNil(m("com.spotify.clientx"), "a longer ID is another app")
        XCTAssertNil(m("SpotifyTools"))
        XCTAssertNil(m("2FNC3A47ZF.shared", "Application Support"), "team prefix only counts for group containers")
    }

    func testOtherInstalledAppsKeepTheirFiles() {
        let base = app("com.foo.App", name: "Foo")
        let pro = app("com.foo.App.Pro", name: "Foo Pro")
        let twin = app("org.other.Foo", name: "Foo")   // same name, different app
        let location = LeftoverLocation(url: URL(fileURLWithPath: "/tmp/AS"), label: "Application Support", system: false)
        var index = LeftoverIndex()
        index.entries = [(location, ["com.foo.App", "com.foo.App.Pro", "com.foo.App.helper", "Foo", "com.apple.Foo"])]

        let found = Set(AppUninstaller.leftovers(for: base, in: index, allApps: [base, pro, twin], receipts: [])
            .filter { $0.match != .bundle }.map(\.url.lastPathComponent))
        XCTAssertEqual(found, ["com.foo.App", "com.foo.App.helper"],
                       "Pro's folder goes with Pro, and 'Foo' is ambiguous between two installed apps")

        let proFound = Set(AppUninstaller.leftovers(for: pro, in: index, allApps: [base, pro, twin], receipts: [])
            .filter { $0.match != .bundle }.map(\.url.lastPathComponent))
        XCTAssertEqual(proFound, ["com.foo.App.Pro"])
    }

    func testReceiptsAndSharedDeveloperContainers() {
        let word = app("com.microsoft.Word", name: "Microsoft Word", team: "UBF8T346G9")
        let excel = app("com.microsoft.Excel", name: "Microsoft Excel", team: "UBF8T346G9")
        let groups = LeftoverLocation(url: URL(fileURLWithPath: "/tmp/GC"), label: "Group Containers", system: false,
                                      protected: true)
        var index = LeftoverIndex()
        index.entries = [(groups, ["UBF8T346G9.Office"])]
        let items = AppUninstaller.leftovers(for: word, in: index, allApps: [word, excel],
                                             receipts: ["com.microsoft.Word", "com.microsoft.Word.extras", "com.microsoft.Excel"])
        let office = items.first { $0.url.lastPathComponent == "UBF8T346G9.Office" }
        XCTAssertEqual(office?.risk, .caution)
        XCTAssertEqual(office?.preselected, false, "shared with Excel, so not ticked by default")
        XCTAssertEqual(Set(items.compactMap(\.receiptID)), ["com.microsoft.Word", "com.microsoft.Word.extras"])
    }

    func testDeveloperContainersAreNeverTickedByDefault() {
        let code = app("com.microsoft.VSCode", name: "Visual Studio Code", team: "UBF8T346G9")
        let chrome = app("com.google.Chrome", name: "Google Chrome", team: "EQHXZ8M8AV")
        let drive = app("com.google.drivefs", name: "Google Drive", team: "EQHXZ8M8AV")
        let groups = LeftoverLocation(url: URL(fileURLWithPath: "/tmp/GC"), label: "Group Containers", system: false,
                                      protected: true)
        var index = LeftoverIndex()
        index.entries = [(groups, ["UBF8T346G9.Office", "EQHXZ8M8AV.group.com.google.drivefs"])]

        let office = AppUninstaller.leftovers(for: code, in: index, allApps: [code], receipts: [])
            .first { $0.url.lastPathComponent == "UBF8T346G9.Office" }
        XCTAssertEqual(office?.preselected, false, "alone on this Mac, but Office may still use it")

        let chromeItems = AppUninstaller.leftovers(for: chrome, in: index, allApps: [chrome, drive], receipts: [])
        XCTAssertFalse(chromeItems.contains { $0.url.lastPathComponent.contains("drivefs") }, "Drive's, not Chrome's")
    }

    func testFindsLeftoversOfDeletedApps() {
        let installed = app("com.foo.App", name: "Foo")
        let prefs = LeftoverLocation(url: URL(fileURLWithPath: "/tmp/P"), label: "Preferences", system: false)
        let caches = LeftoverLocation(url: URL(fileURLWithPath: "/tmp/C"), label: "Caches", system: false)
        var index = LeftoverIndex()
        index.entries = [
            (prefs, ["com.gone.Editor.plist", "com.foo.App.plist", "com.apple.finder.plist", "loginwindow.plist",
                     "com.known.Tool.plist"]),
            (caches, ["com.gone.Editor", "com.gone.Editor.ShipIt", "com.foo.App.helper", "Gone Editor"]),
        ]
        let groups = AppUninstaller.orphans(in: index, apps: [installed]) { $0 == "com.known.tool" }
        XCTAssertEqual(groups.map(\.key), ["com.gone.Editor"])
        XCTAssertEqual(Set(groups.first?.leftovers.map(\.url.lastPathComponent) ?? []),
                       ["com.gone.Editor.plist", "com.gone.Editor", "com.gone.Editor.ShipIt"])
        XCTAssertTrue(groups.first?.leftovers.allSatisfy { $0.risk == .caution } ?? false)
    }

    func testBundleIDShape() {
        XCTAssertTrue(AppUninstaller.looksLikeBundleID("com.spotify.client"))
        XCTAssertTrue(AppUninstaller.looksLikeBundleID("io.beekeeperstudio.desktop"))
        XCTAssertFalse(AppUninstaller.looksLikeBundleID("Spotify"))
        XCTAssertFalse(AppUninstaller.looksLikeBundleID("com.spotify"))
        XCTAssertFalse(AppUninstaller.looksLikeBundleID("Google.Chrome.Thing"))
        XCTAssertFalse(AppUninstaller.looksLikeBundleID("2026.01.02"))
        XCTAssertFalse(AppUninstaller.looksLikeBundleID("com..x"))
    }

    func testAppleAppsAndMyMacAreProtected() {
        XCTAssertTrue(AppUninstaller.isProtectedApp(bundleID: "com.apple.Safari",
                                                    url: URL(fileURLWithPath: "/Applications/Safari.app")))
        XCTAssertTrue(AppUninstaller.isProtectedApp(bundleID: "com.example.thing",
                                                    url: URL(fileURLWithPath: "/System/Applications/X.app")))
        XCTAssertFalse(AppUninstaller.isProtectedApp(bundleID: "com.spotify.client",
                                                     url: URL(fileURLWithPath: "/Applications/Spotify.app")))
    }

    func testAppleScriptEscaping() {
        XCTAssertEqual(UninstallEngine.appleScriptEscape(#"rm -rf -- '/Library/a "b"\c'"#),
                       #"rm -rf -- '/Library/a \"b\"\\c'"#)
    }

    func testEngineDeletesOnlyInsideLeftoverLocations() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("UninstallerTests-\(UUID().uuidString)")
        let support = root.appendingPathComponent("Application Support")
        let outside = root.appendingPathComponent("Elsewhere/com.gone.Editor")
        let inside = support.appendingPathComponent("com.gone.Editor")
        for dir in [inside, outside] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }

        let location = LeftoverLocation(url: support, label: "Application Support", system: false)
        let engine = UninstallEngine(shell: ShellRunner(log: { _ in }), log: { _ in }, locations: [location])
        let plan = UninstallPlan(title: "test", app: nil, items: [
            Leftover(url: inside, location: location.label, match: .orphan, system: false, size: 10),
            Leftover(url: outside, location: location.label, match: .orphan, system: false, size: 10),
        ])

        let dry = await engine.run(plan, useTrash: false, dryRun: true)
        XCTAssertEqual(dry.removed.count, 1)
        XCTAssertEqual(dry.failures.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: inside.path), "dry run deletes nothing")

        let real = await engine.run(plan, useTrash: false, dryRun: false)
        XCTAssertEqual(real.removed.map(\.url), [inside])
        XCTAssertFalse(FileManager.default.fileExists(atPath: inside.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path), "outside the locations: refused")
    }
}

final class VendorFolderTests: XCTestCase {
    private func app(_ id: String, _ name: String) -> InstalledApp {
        InstalledApp(url: URL(fileURLWithPath: "/Applications/\(name).app"), name: name, bundleID: id, version: nil,
                     teamID: nil, nameKeys: [name.lowercased()], isAppStore: false)
    }

    func testVendorFolders() {
        let chrome = app("com.google.Chrome", "Google Chrome")
        let drive = app("com.google.drivefs", "Google Drive")
        let webstorm = app("com.jetbrains.WebStorm", "WebStorm")
        let brave = app("com.brave.Browser", "Brave Browser")
        XCTAssertTrue(AppUninstaller.matchesVendorFolder(vendor: "Google", child: "Chrome", app: chrome))
        XCTAssertFalse(AppUninstaller.matchesVendorFolder(vendor: "Google", child: "DriveFS", app: chrome))
        XCTAssertFalse(AppUninstaller.matchesVendorFolder(vendor: "Google", child: "GoogleUpdater", app: chrome))
        XCTAssertTrue(AppUninstaller.matchesVendorFolder(vendor: "Google", child: "DriveFS", app: drive))
        XCTAssertTrue(AppUninstaller.matchesVendorFolder(vendor: "JetBrains", child: "WebStorm2025.2", app: webstorm))
        XCTAssertFalse(AppUninstaller.matchesVendorFolder(vendor: "JetBrains", child: "WebStormBackup", app: webstorm))
        XCTAssertTrue(AppUninstaller.matchesVendorFolder(vendor: "BraveSoftware", child: "Brave-Browser", app: brave))
        XCTAssertFalse(AppUninstaller.matchesVendorFolder(vendor: "Microsoft", child: "Chrome", app: chrome))
    }

    func testLeftoversIncludeVendorFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Vendor-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["Google/Chrome", "Google/GoogleUpdater", "JetBrains/WebStorm2025.2"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let location = LeftoverLocation(url: root, label: "Application Support", system: false)
        let index = AppUninstaller.buildIndex([location])
        let chrome = app("com.google.Chrome", "Google Chrome")
        let found = AppUninstaller.leftovers(for: chrome, in: index, allApps: [chrome], receipts: [])
            .filter { $0.match != .bundle }.map { $0.url.path.replacingOccurrences(of: root.path + "/", with: "") }
        XCTAssertEqual(found, ["Google/Chrome"])
    }
}
