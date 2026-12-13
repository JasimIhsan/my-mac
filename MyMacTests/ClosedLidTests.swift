import XCTest
@testable import MyMac

/// Runs the real watchdog script, without root, against a stand-in for pmset.
final class ClosedLidTests: XCTestCase {
    private var folder: URL!
    private var flag: URL { folder.appendingPathComponent("flag with space") }
    private var log: URL { folder.appendingPathComponent("log") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lid-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: flag.path, contents: nil)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func start(battery: String = "Now drawing from 'AC Power' 100%", seconds: Int? = nil,
                       appPID: Int32 = ProcessInfo.processInfo.processIdentifier) throws -> Process {
        let pmset = folder.appendingPathComponent("pmset")
        try """
        #!/bin/sh
        if [ "$1" = "-g" ]; then echo "\(battery.replacingOccurrences(of: "\"", with: ""))"; else echo "$@" >> '\(log.path)'; fi
        """.write(to: pmset, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pmset.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", ClosedLid.watchdogScript(flag: flag.path, appPID: appPID, seconds: seconds,
                                                           pmset: pmset.path, interval: 1)]
        try process.run()
        return process
    }

    private func assertRestores(_ process: Process, file: StaticString = #filePath, line: UInt = #line) {
        let done = expectation(description: "watchdog exits")
        DispatchQueue.global().async { process.waitUntilExit(); done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(try? String(contentsOf: log, encoding: .utf8), "-a disablesleep 0\n", file: file, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: flag.path), file: file, line: line)
    }

    func testRestoresSleepWhenTheFlagIsRemoved() throws {
        let process = try start()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(process.isRunning)
        try FileManager.default.removeItem(at: flag)
        assertRestores(process)
    }

    func testRestoresSleepWhenTheAppIsGone() throws {
        let app = Process()
        app.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try app.run()
        app.waitUntilExit()
        assertRestores(try start(appPID: app.processIdentifier))
    }

    func testRestoresSleepWhenTheTimeIsUp() throws {
        assertRestores(try start(seconds: 1))
    }

    func testRestoresSleepOnLowBattery() throws {
        assertRestores(try start(battery: "Now drawing from 'Battery Power' -InternalBattery-0 18%; discharging"))
    }

    func testRestoresSleepWhenTerminated() throws {
        let process = try start()
        Thread.sleep(forTimeInterval: 0.5)
        process.terminate()
        assertRestores(process)
    }

    func testStartCommandLeavesTheHelperRunningAfterItReturns() throws {
        let pmset = folder.appendingPathComponent("pmset")
        try """
        #!/bin/sh
        if [ "$1" = "-g" ]; then echo "AC Power"; else echo "$@" >> '\(log.path)'; fi
        """.write(to: pmset, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: pmset.path)
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/bin/sh")
        command.arguments = ["-c", ClosedLid.startCommand(flag: flag.path, appPID: ProcessInfo.processInfo.processIdentifier,
                                                          seconds: nil, pmset: pmset.path)]
        try command.run()
        command.waitUntilExit()
        XCTAssertEqual(command.terminationStatus, 0)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "-a disablesleep 1\n")

        try FileManager.default.removeItem(at: flag)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, (try? String(contentsOf: log, encoding: .utf8))?.contains("disablesleep 0") != true {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "-a disablesleep 1\n-a disablesleep 0\n")
    }

    func testSudoRuleAllowsOnlyTheTwoSleepCommandsAndPassesVisudo() throws {
        let rule = try XCTUnwrap(ClosedLid.sudoRule(user: "jane.doe"))
        XCTAssertEqual(rule, "jane.doe ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, "
                       + "/usr/bin/pmset -a disablesleep 1")
        let file = folder.appendingPathComponent("rule")
        try (rule + "\n").write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try exitCode("/usr/sbin/visudo", ["-cf", file.path]), 0)
        XCTAssertEqual(try exitCode("/bin/sh", ["-n", "-c", ClosedLid.installRuleCommand(rule)]), 0)
    }

    func testRefusesUserNamesThatCouldChangeTheRule() {
        for name in ["", "a b", "x ALL=(ALL) ALL", "a,b", "a\nb", "%admin", "-x"] {
            XCTAssertNil(ClosedLid.sudoRule(user: name), name)
        }
    }

    func testOnlyThePasswordlessHelperUsesSudo() {
        let withPassword = ClosedLid.startCommand(flag: "/tmp/f", appPID: 1, seconds: nil)
        let without = ClosedLid.startCommand(flag: "/tmp/f", appPID: 1, seconds: nil, passwordless: true)
        XCTAssertFalse(withPassword.contains("sudo"))
        XCTAssertTrue(without.hasPrefix("/usr/bin/sudo -n /usr/bin/pmset -a disablesleep 1 || exit 1"))
        XCTAssertTrue(without.contains("/usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0"))
        XCTAssertFalse(without.contains("sudo -n /usr/bin/pmset -g"))
    }

    private func exitCode(_ tool: String, _ arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func testReadsWhetherSleepIsDisabled() {
        XCTAssertTrue(ClosedLid.isSleepDisabled("System-wide power settings:\n SleepDisabled\t\t1\n sleep 1"))
        XCTAssertFalse(ClosedLid.isSleepDisabled(" SleepDisabled\t\t0\n"))
        XCTAssertFalse(ClosedLid.isSleepDisabled(" sleep 1\n"))
    }
}
