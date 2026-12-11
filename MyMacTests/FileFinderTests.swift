import XCTest
@testable import MyMac

final class FileFinderTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("finder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = root.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func write(_ path: String, _ byte: UInt8, count: Int, lastByte: UInt8? = nil) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = Data(repeating: byte, count: count)
        if let lastByte { data[count - 1] = lastByte }
        try data.write(to: url)
        return url
    }

    private func scan() throws -> FileScanResult {
        try FileFinder.scan(roots: [root], smallestLarge: 200_000, smallestDuplicate: 1_000)
    }

    private func names(_ files: [FoundFile]) -> [String] { files.map(\.name).sorted() }

    func testFindsCopiesByContentNotByName() throws {
        try write("a.bin", 1, count: 100_000)
        try write("sub/renamed.bin", 1, count: 100_000)
        // Same size and same first 64 KB, different ending.
        try write("different.bin", 1, count: 100_000, lastByte: 2)
        try write("other.bin", 3, count: 50_000)

        let result = try scan()
        XCTAssertEqual(result.duplicates.count, 1)
        XCTAssertEqual(names(result.duplicates[0].files), ["a.bin", "renamed.bin"])
        XCTAssertTrue(result.large.isEmpty)
    }

    func testListsLargeFilesBiggestFirst() throws {
        try write("medium.bin", 1, count: 300_000)
        try write("big.bin", 2, count: 900_000)
        try write("small.bin", 3, count: 10_000)

        XCTAssertEqual(try scan().large.map(\.name), ["big.bin", "medium.bin"])
    }

    func testSkipsHiddenAndDependencyFoldersAndHardLinks() throws {
        let original = try write("a.bin", 1, count: 300_000)
        try write("node_modules/pkg/a.bin", 1, count: 300_000)
        try write(".hidden/a.bin", 1, count: 300_000)
        try FileManager.default.linkItem(at: original, to: root.appendingPathComponent("link.bin"))

        let result = try scan()
        XCTAssertEqual(result.large.count, 1)
        XCTAssertTrue(result.duplicates.isEmpty)
    }

    func testCopiesInsideAGitProjectAreNotDuplicates() throws {
        try write("project/.git/HEAD", 0, count: 10)
        try write("project/asset.bin", 1, count: 300_000)
        try write("asset.bin", 1, count: 300_000)

        let result = try scan()
        XCTAssertTrue(result.duplicates.isEmpty)
        XCTAssertEqual(result.large.filter(\.inRepository).count, 1)
    }

    func testTheLastCopyCanNeverBeSelected() throws {
        try write("a.bin", 1, count: 100_000)
        try write("b.bin", 1, count: 100_000)
        let result = try scan()
        let paths = result.duplicates[0].files.map(\.path)

        XCTAssertTrue(FileFinder.canSelect(paths[0], selected: [], duplicates: result.duplicates))
        XCTAssertFalse(FileFinder.canSelect(paths[1], selected: [paths[0]], duplicates: result.duplicates))
        XCTAssertTrue(FileFinder.removable(Set(paths), in: result).isEmpty)
    }

    func testNothingIsRemovedIfTheKeptCopyIsGone() throws {
        try write("a.bin", 1, count: 100_000)
        try write("b.bin", 1, count: 100_000)
        let result = try scan()
        let first = result.duplicates[0].files[0], second = result.duplicates[0].files[1]

        XCTAssertEqual(FileFinder.removable([first.path], in: result), [first])
        try FileManager.default.removeItem(atPath: second.path)
        XCTAssertTrue(FileFinder.removable([first.path], in: result).isEmpty)
    }

    func testAFileChangedSinceTheScanIsNotRemoved() throws {
        let url = try write("big.bin", 1, count: 300_000)
        let result = try scan()
        try write("big.bin", 1, count: 400_000)

        XCTAssertTrue(FileFinder.removable([url.path], in: result).isEmpty)
    }

    func testKeepsTheCopyOutsideDownloads() throws {
        try write("Downloads/a.bin", 1, count: 100_000)
        try write("Documents/a.bin", 1, count: 100_000)

        let keeper = try XCTUnwrap(try scan().duplicates.first?.suggestedKeeper)
        XCTAssertTrue(keeper.path.contains("/Documents/"))
    }
}
