import XCTest
@testable import MyMac

final class UpdaterTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("UpdaterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func makeBundle(_ name: String, marker: String) throws -> URL {
        let app = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try marker.write(to: app.appendingPathComponent("Contents/marker"), atomically: true, encoding: .utf8)
        return app
    }

    private func runSwap(pid: Int32, new: URL, dest: URL, tries: Int = 150) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", UpdaterModel.swapScript, "test", String(pid), new.path, dest.path, "no-open", String(tries)]
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    func testSwapWaitsForTheAppThenReplacesIt() throws {
        let old = try makeBundle("Dest.app", marker: "old")
        let new = try makeBundle("New.app", marker: "new")
        // Stand-in for the running app: the script must wait until it has quit.
        let running = Process()
        running.executableURL = URL(fileURLWithPath: "/bin/sleep")
        running.arguments = ["1"]
        try running.run()
        let start = Date()
        XCTAssertEqual(try runSwap(pid: running.processIdentifier, new: new, dest: old), 0)
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 0.8, "replaced before the app quit")
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("Contents/marker")), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path + ".updating-old"))
    }

    func testNeverReplacesAnAppThatIsStillRunning() throws {
        let old = try makeBundle("Dest.app", marker: "old")
        let new = try makeBundle("New.app", marker: "new")
        let running = Process()
        running.executableURL = URL(fileURLWithPath: "/bin/sleep")
        running.arguments = ["30"]
        try running.run()
        defer { running.terminate() }
        XCTAssertEqual(try runSwap(pid: running.processIdentifier, new: new, dest: old, tries: 3), 2)
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("Contents/marker")), "old")
    }

    func testFailedCopyRestoresTheOldApp() throws {
        let old = try makeBundle("Dest.app", marker: "old")
        let missing = root.appendingPathComponent("DoesNotExist.app")
        XCTAssertNotEqual(try runSwap(pid: 999_999, new: missing, dest: old), 0)
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("Contents/marker")), "old")
    }

    func testRecognisesTheSourceFolder() {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        XCTAssertTrue(UpdaterModel.isSourceFolder(repo))
        XCTAssertFalse(UpdaterModel.isSourceFolder(root))
    }
}
