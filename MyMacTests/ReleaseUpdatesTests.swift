import XCTest
@testable import MyMac

final class ReleaseUpdatesTests: XCTestCase {
    private func release(tag: String = "v0.1.42", assets: String? = nil, prerelease: Bool = false) -> Data {
        let list = assets ?? """
        [{"name": "MyMac-0.1.42.dmg", "size": 9000000,
          "browser_download_url": "https://github.com/o/r/releases/download/v0.1.42/MyMac-0.1.42.dmg"},
         {"name": "MyMac-0.1.42.dmg.sha256", "size": 90,
          "browser_download_url": "https://github.com/o/r/releases/download/v0.1.42/MyMac-0.1.42.dmg.sha256"}]
        """
        return Data("""
        {"tag_name": "\(tag)", "name": "My Mac 0.1.42", "body": "* Fix things", "draft": false,
         "prerelease": \(prerelease), "html_url": "https://github.com/o/r/releases/tag/\(tag)", "assets": \(list)}
        """.utf8)
    }

    func testReadsTheLatestRelease() throws {
        let info = try XCTUnwrap(ReleaseUpdates.parse(release()))
        XCTAssertEqual(info.version, "0.1.42")
        XCTAssertEqual(info.dmgSize, 9_000_000)
        XCTAssertEqual(info.dmgURL.lastPathComponent, "MyMac-0.1.42.dmg")
        XCTAssertEqual(info.checksumURL?.lastPathComponent, "MyMac-0.1.42.dmg.sha256")
        XCTAssertEqual(info.notes, "* Fix things")
    }

    func testIgnoresReleasesWithoutADiskImageOrFromElsewhere() throws {
        XCTAssertNil(try ReleaseUpdates.parse(release(assets: "[]")))
        XCTAssertNil(try ReleaseUpdates.parse(release(prerelease: true)))
        XCTAssertNil(try ReleaseUpdates.parse(release(assets: """
        [{"name": "MyMac.dmg", "size": 1, "browser_download_url": "http://github.com/o/r/MyMac.dmg"}]
        """)))
        XCTAssertNil(try ReleaseUpdates.parse(release(assets: """
        [{"name": "MyMac.dmg", "size": 1, "browser_download_url": "https://example.com/MyMac.dmg"}]
        """)))
    }

    func testOnlyTrustsGitHubDownloads() {
        XCTAssertTrue(ReleaseUpdates.isTrustedDownload(URL(string: "https://github.com/a/b.dmg")!))
        XCTAssertTrue(ReleaseUpdates.isTrustedDownload(URL(string: "https://objects.githubusercontent.com/x")!))
        XCTAssertFalse(ReleaseUpdates.isTrustedDownload(URL(string: "https://github.com.evil.io/x")!))
        XCTAssertFalse(ReleaseUpdates.isTrustedDownload(URL(string: "https://evilgithubusercontent.com/x")!))
    }

    func testRepositoryNameCantChangeTheAddress() {
        XCTAssertEqual(ReleaseUpdates.latestURL(repo: "JasimIhsan/my-mac")?.absoluteString,
                       "https://api.github.com/repos/JasimIhsan/my-mac/releases/latest")
        XCTAssertNil(ReleaseUpdates.latestURL(repo: "a/b/../../c"))
        XCTAssertNil(ReleaseUpdates.latestURL(repo: "a/b?x=1"))
        XCTAssertNil(ReleaseUpdates.latestURL(repo: ""))
    }

    func testComparesVersionsByNumber() {
        XCTAssertTrue(ReleaseUpdates.isNewer("0.1.42", than: "0.1.9"))
        XCTAssertTrue(ReleaseUpdates.isNewer("0.2.1", than: "0.1.99"))
        XCTAssertTrue(ReleaseUpdates.isNewer("1.0", than: "0.9.300"))
        XCTAssertFalse(ReleaseUpdates.isNewer("0.1.9", than: "0.1.42"))
        XCTAssertFalse(ReleaseUpdates.isNewer("0.1.42", than: "0.1.42"))
        XCTAssertFalse(ReleaseUpdates.isNewer("0.1", than: "0.1.0"))
        XCTAssertFalse(ReleaseUpdates.isNewer("garbage", than: "0.1.0"))
    }

    func testReadsTheChecksumFile() {
        let hex = String(repeating: "ab", count: 32)
        XCTAssertEqual(ReleaseUpdates.checksum(from: "\(hex)  MyMac-0.1.42.dmg\n"), hex)
        XCTAssertNil(ReleaseUpdates.checksum(from: "nothex  file"))
        XCTAssertNil(ReleaseUpdates.checksum(from: ""))
    }

    func testHashesFiles() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sha-\(UUID().uuidString)")
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try ReleaseUpdates.sha256(of: file),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testRefusesAnotherAppOrAnUnexpectedVersion() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("Fake-\(UUID().uuidString).app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app) }
        let plist: [String: Any] = ["CFBundleIdentifier": "com.example.MyMac", "CFBundleShortVersionString": "0.1.42",
                                    "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        XCTAssertThrowsError(try ReleaseUpdates.checkReplacement(app, bundleID: "com.other.App", version: "0.1.42",
                                                                 currentTeam: nil))
        XCTAssertThrowsError(try ReleaseUpdates.checkReplacement(app, bundleID: "com.example.MyMac", version: "0.1.43",
                                                                 currentTeam: nil))
        // Right name and version, but not signed at all.
        XCTAssertThrowsError(try ReleaseUpdates.checkReplacement(app, bundleID: "com.example.MyMac", version: "0.1.42",
                                                                 currentTeam: nil))
    }
}
