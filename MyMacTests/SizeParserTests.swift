import XCTest
@testable import MyMac

final class SizeParserTests: XCTestCase {
    func testDecimalUnitsAsDockerPrintsThem() {
        XCTAssertEqual(SizeParser.parse("0B"), 0)
        XCTAssertEqual(SizeParser.parse("89B"), 89)
        XCTAssertEqual(SizeParser.parse("2.481kB"), 2_481)
        XCTAssertEqual(SizeParser.parse("8.657MB"), 8_657_000)
        XCTAssertEqual(SizeParser.parse("11.79GB"), 11_790_000_000)
        XCTAssertEqual(SizeParser.parse("1TB"), 1_000_000_000_000)
    }

    func testBinaryUnits() {
        XCTAssertEqual(SizeParser.parse("1KiB"), 1024)
        XCTAssertEqual(SizeParser.parse("1.5MiB"), 1_572_864)
        XCTAssertEqual(SizeParser.parse("2 GiB"), 2_147_483_648)
    }

    func testReclaimableColumnWithPercentage() {
        XCTAssertEqual(SizeParser.parse("2.799GB (23%)"), 2_799_000_000)
        XCTAssertEqual(SizeParser.parse("6.248GB"), 6_248_000_000)
    }

    func testWhitespaceCaseAndBareNumbers() {
        XCTAssertEqual(SizeParser.parse("  512 mb "), 512_000_000)
        XCTAssertEqual(SizeParser.parse("1024"), 1024)
        XCTAssertEqual(SizeParser.parse("1,024B"), 1024)
    }

    func testRejectsGarbage() {
        XCTAssertNil(SizeParser.parse(""))
        XCTAssertNil(SizeParser.parse("N/A"))
        XCTAssertNil(SizeParser.parse("lots"))
        XCTAssertNil(SizeParser.parse("12 parsecs"))
        XCTAssertNil(SizeParser.parse("-5MB"))
    }
}

final class DockerParserTests: XCTestCase {
    // Trimmed real output of `docker system df -v --format '{{json .}}'` (Docker 29).
    let verboseJSON = """
    {"Images":[\
    {"Containers":"1","CreatedAt":"2026-12-04 11:12:32 +0530 IST","Digest":"","ID":"sha256:f84ebc2a1d7904acd613e72b0b04c081d3911bc7f67749e7c5fe89c48423ec29","Repository":"backend-api","SharedSize":"8.657MB","Size":"412MB","Tag":"latest","UniqueSize":"403.7MB"},\
    {"Containers":"0","CreatedAt":"2026-12-01 13:52:32 +0530 IST","Digest":"","ID":"sha256:122c8ddf3d66471694be387b5b218326916be47bb3ede0a4f119b9cb3fc572fc","Repository":"\\u003cnone\\u003e","SharedSize":"247.9MB","Size":"248MB","Tag":"\\u003cnone\\u003e","UniqueSize":"2.477kB"}],\
    "Containers":[\
    {"ID":"e6d475ca9290","Image":"backend-api","Names":"api","Size":"182kB","State":"running","Status":"Up 31 hours","CreatedAt":"2026-12-04 15:39:58 +0530 IST"},\
    {"ID":"aa11bb22cc33","Image":"redis","Names":"old-redis","Size":"0B","State":"exited","Status":"Exited (0) 2 days ago","CreatedAt":"2026-12-02 10:00:00 +0530 IST"}],\
    "Volumes":[\
    {"Labels":"com.docker.volume.anonymous=","Links":"0","Name":"66e74104e072","Size":"89B"},\
    {"Labels":"","Links":"1","Name":"pgdata","Size":"1.2GB"}],\
    "BuildCache":[\
    {"ID":"a","InUse":"false","Shared":"false","Size":"1GB","LastUsedAt":"2026-12-01 08:22:17.565265053 +0000 UTC"},\
    {"ID":"b","InUse":"true","Shared":"false","Size":"5GB"},\
    {"ID":"c","InUse":"false","Shared":"true","Size":"2GB"}]}
    """

    func testParsesVerboseJSON() throws {
        let usage = try DockerParser.parseVerboseJSON(verboseJSON)
        XCTAssertEqual(usage.images.count, 2)
        XCTAssertEqual(usage.images[0].displayName, "backend-api:latest")
        XCTAssertEqual(usage.images[0].uniqueSize, 403_700_000)
        XCTAssertEqual(usage.images[0].containers, 1)
        XCTAssertTrue(usage.images[1].isDangling)
        XCTAssertEqual(usage.images[1].shortID, "122c8ddf3d66")
        XCTAssertNotNil(usage.images[0].createdAt)

        XCTAssertEqual(usage.containers.map(\.isRunning), [true, false])
        XCTAssertEqual(usage.volumes.map(\.links), [0, 1])
        XCTAssertTrue(usage.volumes[0].isAnonymous)
        XCTAssertEqual(usage.volumes[1].size, 1_200_000_000)
        // Only build cache that is neither in use nor shared counts as reclaimable.
        XCTAssertEqual(usage.buildCacheReclaimable, 1_000_000_000)
        XCTAssertNotNil(usage.buildCache[0].lastUsed)
    }

    func testRejectsNonDockerJSON() {
        XCTAssertThrowsError(try DockerParser.parseVerboseJSON("Cannot connect to the Docker daemon"))
        XCTAssertThrowsError(try DockerParser.parseVerboseJSON("{\"hello\": 1}"))
    }

    func testParsesSummaryTable() throws {
        let table = """
        TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
        Images          31        20        11.79GB   2.799GB (23%)
        Containers      23        5         35.13MB   34.16MB (97%)
        Local Volumes   42        10        3GB       1.823GB (60%)
        Build Cache     69        0         7.42GB    6.248GB
        """
        let rows = try DockerParser.parseSummaryTable(table)
        XCTAssertEqual(rows.map(\.type), ["Images", "Containers", "Local Volumes", "Build Cache"])
        XCTAssertEqual(rows[0].total, 31)
        XCTAssertEqual(rows[0].active, 20)
        XCTAssertEqual(rows[0].reclaimable, 2_799_000_000)
        XCTAssertEqual(rows[2].size, 3_000_000_000)
        XCTAssertEqual(rows[3].reclaimable, 6_248_000_000)
    }

    func testSummaryTableRejectsGarbage() {
        XCTAssertThrowsError(try DockerParser.parseSummaryTable("TYPE TOTAL\nnothing here"))
    }

    func testItemsMarkInUseResourcesUnsafe() throws {
        let usage = try DockerParser.parseVerboseJSON(verboseJSON)
        let env = CleanerEnvironment(shell: ShellRunner(log: { _ in }), log: { _ in },
                                     settings: SettingsBox(.init(scanRoots: [], stalenessDays: 30, dryRun: true, useTrash: true)),
                                     permissions: PermissionTracker())
        let items = DockerCleaner(env: env).items(from: usage)

        let usedImage = try XCTUnwrap(items.first { $0.name == "backend-api:latest" })
        XCTAssertFalse(usedImage.isCleanable)
        XCTAssertEqual(usedImage.safety?.isSafe, false)

        let dangling = try XCTUnwrap(items.first { $0.name.hasPrefix("<untagged>") })
        XCTAssertTrue(dangling.isCleanable)
        XCTAssertEqual(dangling.risk, .safe)
        XCTAssertTrue(dangling.preselected)

        XCTAssertFalse(try XCTUnwrap(items.first { $0.name == "api" }).isCleanable)
        XCTAssertTrue(try XCTUnwrap(items.first { $0.name == "old-redis" }).isCleanable)

        let mounted = try XCTUnwrap(items.first { $0.name == "pgdata" })
        XCTAssertFalse(mounted.isCleanable)
        let unusedVolume = try XCTUnwrap(items.first { $0.name.hasPrefix("Anonymous volume") })
        XCTAssertEqual(unusedVolume.risk, .danger)
        XCTAssertFalse(unusedVolume.preselected)

        XCTAssertEqual(items.first { $0.name == "Build cache" }?.size, 1_000_000_000)
    }
}

final class XcodeVersionSortTests: XCTestCase {
    func testDeviceSupportVersionOrdering() {
        XCTAssertTrue(XcodeCleaner.compareVersions("17.4 (21E213)", "17.10 (21X1)"))
        XCTAssertTrue(XcodeCleaner.compareVersions("16.7.2", "17.0"))
        XCTAssertFalse(XcodeCleaner.compareVersions("18.0", "18.0"))
    }
}
