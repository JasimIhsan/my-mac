import XCTest
@testable import MyMac

final class AppDataCacheTests: XCTestCase {
    var support: URL!

    override func setUpWithError() throws {
        support = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppDataCacheTests-\(UUID().uuidString)/Application Support")
        for path in [
            // Electron app: profile at the top, plus a partition.
            "Code/Cache", "Code/Code Cache", "Code/GPUCache", "Code/User/workspaceStorage",
            "Code/CachedData", "Code/CachedExtensionVSIXs", "Code/Partitions/vscode-browser/Cache",
            "Code/Partitions/vscode-browser/Code Cache", "Code/Partitions/vscode-browser/Service Worker/CacheStorage",
            "Code/Partitions/vscode-browser/Local Storage",
            // Profile one level deeper, and a big folder that must not be entered.
            "Figma/DesktopProfile/v38/Cache", "Figma/DesktopProfile/v38/Code Cache",
            "Claude/vm_bundles/x/Cache", "Claude/vm_bundles/x/GPUCache",
            // Known non-Chromium cache.
            "Spotify/PersistentCache", "Spotify/Users",
            // A lone "Cache" folder is not enough to count as a cache.
            "SomeApp/Cache", "SomeApp/Database",
        ] {
            try FileManager.default.createDirectory(at: support.appendingPathComponent(path),
                                                    withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: support.deletingLastPathComponent())
    }

    private func found(_ app: String) -> Set<String> {
        let base = support.appendingPathComponent(app).path + "/"
        return Set(SystemDataCleaner.appDataCacheFolders(in: support.appendingPathComponent(app))
            .map { $0.path.replacingOccurrences(of: base, with: "") })
    }

    func testFindsElectronCachesButNotData() {
        XCTAssertEqual(found("Code"), [
            "Cache", "Code Cache", "GPUCache", "CachedData", "CachedExtensionVSIXs",
            "Partitions/vscode-browser/Cache", "Partitions/vscode-browser/Code Cache",
            "Partitions/vscode-browser/Service Worker/CacheStorage",
        ])
        XCTAssertEqual(found("Figma"), ["DesktopProfile/v38/Cache", "DesktopProfile/v38/Code Cache"])
    }

    func testSkipsBigDataFoldersAndLoneCacheFolders() {
        XCTAssertTrue(found("Claude").isEmpty, "vm_bundles must never be entered")
        XCTAssertTrue(found("SomeApp").isEmpty)
        XCTAssertEqual(found("Spotify"), ["PersistentCache"])
    }

    func testDeleteGuardAllowsOnlyKnownCacheFolders() {
        func ok(_ path: String) -> Bool {
            SystemDataCleaner.isAppDataCachePath(support.appendingPathComponent(path), appSupport: support)
        }
        XCTAssertTrue(ok("Code/Cache"))
        XCTAssertTrue(ok("Code/Partitions/vscode-browser/Code Cache"))
        XCTAssertTrue(ok("Spotify/PersistentCache"))
        XCTAssertFalse(ok("Code/User"))
        XCTAssertFalse(ok("Code"))
        XCTAssertFalse(ok("Cache"), "a folder directly in Application Support isn't an app's cache")
        XCTAssertFalse(ok("com.apple.Music/Cache"))
        XCTAssertFalse(ok("MobileSync/Backup/Cache"))
        XCTAssertFalse(ok("Code/../Claude/vm_bundles"))
        XCTAssertFalse(SystemDataCleaner.isAppDataCachePath(URL(fileURLWithPath: "/tmp/Cache"), appSupport: support))
    }
}
