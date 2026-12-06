import XCTest
@testable import MyMac

final class QuickCleanTests: XCTestCase {
    private func item(_ id: String, risk: RiskLevel = .safe, preselected: Bool = true,
                      blocked: String? = nil, safety: SafetyStatus? = nil) -> CleanItem {
        var i = CleanItem(id: id, cleanerID: "x", name: id, detail: "", size: 100, lastModified: nil, risk: risk,
                          action: .delete(URL(fileURLWithPath: "/tmp/x")), preselected: preselected)
        i.blockedReason = blocked
        i.safety = safety
        return i
    }

    func testAcceptsKnownSafeCaches() {
        for id in ["npm", "pnpm", "other.brew", "xcode.simcaches", "android.sdk-cache",
                   "sysdata.cache:/Users/me/Library/Caches/com.foo", "sysdata.appdata:/x", "xcode.dd:/x/DerivedData/App-abc"] {
            XCTAssertTrue(QuickClean.isEligible(item(id)), id)
        }
    }

    func testRejectsEverythingThatIsNotAPlainCache() {
        for id in ["docker.volumes", "node_modules:/p/node_modules", "sysdata.logs", "sysdata.backup:/b",
                   "sysdata.runtime:ios", "xcode.archive:/a", "xcode.ds:/d", "xcode.unavailable-sims",
                   "other.pub", "android.wrapper:/w", "cargo:/t"] {
            XCTAssertFalse(QuickClean.isEligible(item(id)), id)
        }
    }

    func testRejectsCautionBlockedAndBusyItems() {
        XCTAssertFalse(QuickClean.isEligible(item("sysdata.cache:/x", risk: .caution)))
        XCTAssertFalse(QuickClean.isEligible(item("sysdata.cache:/x", risk: .danger)))
        XCTAssertFalse(QuickClean.isEligible(item("sysdata.cache:/x", blocked: "in use")))
        XCTAssertFalse(QuickClean.isEligible(item("sysdata.cache:/x", safety: .unsafe("in use"))))
        // A busy Gradle daemon makes the cleaner un-select the item.
        XCTAssertFalse(QuickClean.isEligible(item("android.gradle-caches", preselected: false)))
        XCTAssertTrue(QuickClean.isEligible(item("android.gradle-caches")))
    }

    func testListIsSortedBiggestFirst() {
        var small = item("npm"); small.size = 10
        var big = item("pnpm"); big.size = 500
        XCTAssertEqual(QuickClean.items(in: [small, big, item("sysdata.logs")]).map(\.id), ["pnpm", "npm"])
    }
}

final class StorageBreakdownTests: XCTestCase {
    func testRemainderIsUsedMinusMeasured() {
        XCTAssertEqual(StorageBreakdown.remainder(used: 1000, measured: [100, 250, 50]), 600)
        XCTAssertEqual(StorageBreakdown.remainder(used: 100, measured: [300]), 0)
    }

    func testDiskUsageMath() {
        let d = DiskUsage(total: 1000, available: 250)
        XCTAssertEqual(d.used, 750)
        XCTAssertEqual(d.usedFraction, 0.75, accuracy: 0.0001)
        XCTAssertEqual(DiskUsage(total: 0, available: 0).usedFraction, 0)
    }

    func testReadsTheStartupDisk() throws {
        let disk = try XCTUnwrap(DiskUsage.read())
        XCTAssertGreaterThan(disk.total, 0)
        XCTAssertLessThanOrEqual(disk.available, disk.total)
    }

    func testMeasuresFoldersAndSkipsMissingOnes() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("storage-\(UUID().uuidString)")
        let downloads = home.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try Data(count: 200_000).write(to: downloads.appendingPathComponent("a.bin"))
        defer { try? FileManager.default.removeItem(at: home) }

        let box = ResultBox()
        await StorageBreakdown.measure(home: home) { kind, size, _ in box.add(kind, size) }
        let results = box.values
        XCTAssertGreaterThanOrEqual(results[.downloads] ?? 0, 200_000)
        XCTAssertEqual(results[.documents], 0)
        XCTAssertEqual(results[.caches], 0)
    }

    func testEveryCategoryHasATitleAndIcon() {
        for kind in StorageKind.allCases {
            XCTAssertFalse(kind.title.isEmpty)
            XCTAssertFalse(kind.icon.isEmpty)
            XCTAssertFalse(kind.detail.isEmpty)
        }
        // Folder categories never overlap each other.
        let home = URL(fileURLWithPath: "/Users/me")
        let all = StorageKind.allCases.flatMap { $0.folders(home: home).map(\.path) }
        XCTAssertEqual(all.count, Set(all).count)
    }
}

private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var dict: [StorageKind: Int64] = [:]
    func add(_ kind: StorageKind, _ size: Int64) { lock.lock(); dict[kind] = size; lock.unlock() }
    var values: [StorageKind: Int64] { lock.lock(); defer { lock.unlock() }; return dict }
}
