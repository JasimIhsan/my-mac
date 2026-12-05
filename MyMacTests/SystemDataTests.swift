import XCTest
@testable import MyMac

final class SystemDataTests: XCTestCase {
    // Trimmed real output of `xcrun simctl runtime list -j`.
    let runtimeJSON = """
    {
      "3D9FABA4-4261-4737-87B4-E3B79407EE05" : {
        "build" : "24B91016s", "deletable" : true, "identifier" : "3D9FABA4-4261-4737-87B4-E3B79407EE05",
        "platformIdentifier" : "com.apple.platform.iphonesimulator",
        "runtimeIdentifier" : "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4",
        "sizeBytes" : 8338867041, "state" : "Ready", "version" : "27.2"
      },
      "EFCB3C4F-7736-4162-8E4E-ED233DC2E37D" : {
        "build" : "24B8117", "deletable" : true, "identifier" : "EFCB3C4F-7736-4162-8E4E-ED233DC2E37D",
        "lastUsedAt" : "2026-12-02T01:01:51Z",
        "platformIdentifier" : "com.apple.platform.iphonesimulator",
        "runtimeIdentifier" : "com.apple.CoreSimulator.SimRuntime.iOS-27-2",
        "sizeBytes" : 8315434484, "state" : "Ready", "version" : "27.2"
      },
      "AAAA" : {
        "build" : "23R1", "deletable" : false, "identifier" : "AAAA",
        "platformIdentifier" : "com.apple.platform.watchsimulator",
        "runtimeIdentifier" : "com.apple.CoreSimulator.SimRuntime.watchOS-11-0",
        "sizeBytes" : 4000000000, "state" : "Ready", "version" : "11.0"
      }
    }
    """

    func testParsesRuntimes() throws {
        let runtimes = SystemDataCleaner.parseRuntimes(runtimeJSON)
        XCTAssertEqual(runtimes.count, 3)

        let variant = try XCTUnwrap(runtimes.first { $0.identifier.hasPrefix("3D9F") })
        XCTAssertEqual(variant.platform, "iOS")
        XCTAssertEqual(variant.version, "27.2")
        XCTAssertEqual(variant.variant, "iPhone19-4")
        XCTAssertEqual(variant.size, 8_338_867_041)
        XCTAssertNil(variant.lastUsed)

        let plain = try XCTUnwrap(runtimes.first { $0.identifier.hasPrefix("EFCB") })
        XCTAssertNil(plain.variant)
        XCTAssertNotNil(plain.lastUsed)

        let watch = try XCTUnwrap(runtimes.first { $0.identifier == "AAAA" })
        XCTAssertEqual(watch.platform, "watchOS")
        XCTAssertFalse(watch.deletable)
    }

    func testRuntimeParserRejectsGarbage() {
        XCTAssertTrue(SystemDataCleaner.parseRuntimes("").isEmpty)
        XCTAssertTrue(SystemDataCleaner.parseRuntimes("xcrun: error: unable to find utility").isEmpty)
    }

    func testMacOSCachesAreNeverOffered() {
        XCTAssertTrue(SystemDataCleaner.isSystemCache("com.apple.Safari"))
        XCTAssertTrue(SystemDataCleaner.isSystemCache("CloudKit"))
        XCTAssertTrue(SystemDataCleaner.isSystemCache("GeoServices"))
        XCTAssertFalse(SystemDataCleaner.isSystemCache("com.spotify.client"))
        XCTAssertFalse(SystemDataCleaner.isSystemCache("ms-playwright"))
    }

    func testAppleFoldersAreNeverMeasured() {
        XCTAssertTrue(SystemDataCleaner.isAppleOwned("AddressBook"))
        XCTAssertTrue(SystemDataCleaner.isAppleOwned("Knowledge"))
        XCTAssertTrue(SystemDataCleaner.isAppleOwned("com.apple.Music"))
        XCTAssertTrue(SystemDataCleaner.isAppleOwned("group.com.apple.notes"))
        XCTAssertFalse(SystemDataCleaner.isAppleOwned("Claude"))
        XCTAssertFalse(SystemDataCleaner.isAppleOwned("com.raycast.macos"))
    }

    func testDarwinUserCacheDirResolves() {
        let path = SystemDataCleaner.confstrPath(_CS_DARWIN_USER_CACHE_DIR)
        XCTAssertNotNil(path)
        XCTAssertTrue(path?.hasPrefix("/") ?? false)
    }
}
