import Darwin
import XCTest
@testable import MyMac

final class ProcessPolicyTests: XCTestCase {
    let me: UInt32 = 501
    lazy var context = ProcessPolicy.Context(currentUID: me, ownPID: 4000, ownAncestors: [3999, 3000], home: "/Users/dev")

    private func facts(_ name: String, path: String?, pid: Int32 = 1234, ppid: Int32 = 500, uid: UInt32? = nil,
                       app: Bool = false, apple: Bool = false) -> ProcessPolicy.Facts {
        ProcessPolicy.Facts(pid: pid, ppid: ppid, uid: uid ?? me, name: name, path: path, isRegularApp: app,
                            isAppleSigned: apple, appBundlePath: path.flatMap(LibProc.outermostAppBundle))
    }

    private func verdict(_ f: ProcessPolicy.Facts) -> ProcessPolicy.Verdict { ProcessPolicy.evaluate(f, in: context) }

    // MARK: Protected

    func testKernelLaunchdAndMyMacAreProtected() {
        XCTAssertTrue(verdict(facts("kernel_task", path: nil, pid: 0, uid: 0)).isProtected)
        XCTAssertTrue(verdict(facts("launchd", path: "/sbin/launchd", pid: 1, uid: 0)).isProtected)
        XCTAssertTrue(verdict(facts("My Mac", path: "/Applications/My Mac.app/Contents/MacOS/My Mac", pid: 4000, app: true)).isProtected)
        XCTAssertTrue(verdict(facts("Terminal", path: "/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal",
                                    pid: 3000, app: true)).isProtected, "My Mac's own parents are protected")
    }

    func testRootAndOtherUsersAreProtected() {
        XCTAssertTrue(verdict(facts("node", path: "/opt/homebrew/bin/node", uid: 0)).isProtected)
        XCTAssertTrue(verdict(facts("node", path: "/opt/homebrew/bin/node", uid: 502)).isProtected)
        XCTAssertTrue(verdict(facts("Slack", path: "/Applications/Slack.app/Contents/MacOS/Slack", uid: 0, app: true)).isProtected)
    }

    func testAlwaysProtectedNamesWinEvenFromAllowedPlaces() {
        for name in ["WindowServer", "loginwindow", "Finder", "Dock", "SystemUIServer", "ControlCenter", "cfprefsd"] {
            XCTAssertTrue(verdict(facts(name, path: "/Users/dev/bin/\(name)")).isProtected, name)
        }
        XCTAssertTrue(verdict(facts("Finder", path: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder",
                                    app: true, apple: true)).isProtected)
    }

    func testSystemFoldersAreProtected() {
        for path in ["/System/Library/PrivateFrameworks/X.framework/Versions/A/Resources/helperd",
                     "/usr/libexec/sharingd2", "/usr/sbin/somed", "/sbin/thing", "/bin/sleep",
                     "/usr/lib/xpc", "/Library/Apple/System/Library/thing", "/private/var/db/thing"] {
            XCTAssertTrue(verdict(facts((path as NSString).lastPathComponent, path: path)).isProtected, path)
        }
    }

    func testUnknownPathOrLocationIsProtected() {
        XCTAssertTrue(verdict(facts("mystery", path: nil)).isProtected, "unverifiable")
        XCTAssertTrue(verdict(facts("mystery", path: "/Volumes/USB/mystery")).isProtected)
        XCTAssertTrue(verdict(facts("mystery", path: "/tmp/mystery")).isProtected)
        XCTAssertTrue(verdict(facts("relative", path: "bin/relative")).isProtected)
    }

    func testAppleSignedBackgroundProgramsOutsideAppsAreProtected() {
        // An Apple-signed binary copied or renamed into the home folder is still treated as part of macOS.
        XCTAssertTrue(verdict(facts("renamed", path: "/Users/dev/Downloads/renamed", apple: true)).isProtected)
        XCTAssertTrue(verdict(facts("thing", path: "/usr/local/bin/thing", apple: true)).isProtected)
    }

    // MARK: Caution

    func testAppleAppsGetNormalQuitOnly() {
        let mail = verdict(facts("Mail", path: "/System/Applications/Mail.app/Contents/MacOS/Mail", app: true, apple: true))
        XCTAssertTrue(mail.canQuit)
        XCTAssertFalse(mail.canForceQuit)
    }

    func testHelpersShellsAndServicesNeedCare() {
        let helper = verdict(facts("Google Chrome Helper (Renderer)",
            path: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"))
        XCTAssertEqual(helper.canForceQuit, false)
        XCTAssertTrue(helper.canQuit)
        XCTAssertTrue(helper.reason?.contains("Google Chrome") == true)

        XCTAssertFalse(verdict(facts("zsh", path: "/opt/homebrew/bin/zsh")).canForceQuit)
        let pg = verdict(facts("postgres", path: "/opt/homebrew/Cellar/postgresql@16/16.4/bin/postgres", ppid: 1))
        XCTAssertTrue(pg.canQuit)
        XCTAssertFalse(pg.canForceQuit)
        XCTAssertTrue(pg.reason?.contains("Homebrew") == true)

        let docker = verdict(facts("com.docker.backend",
                                   path: "/Applications/Docker.app/Contents/MacOS/com.docker.backend"))
        XCTAssertTrue(docker.reason?.contains("Docker") == true)
        XCTAssertFalse(docker.canForceQuit)

        let python = verdict(facts("python3", path: "/usr/bin/python3"))
        XCTAssertTrue(python.canQuit)
        XCTAssertFalse(python.canForceQuit)
    }

    // MARK: Allowed

    func testOwnDevProcessesAndAppsAreAllowed() {
        XCTAssertEqual(verdict(facts("node", path: "/opt/homebrew/bin/node")), .allowed)
        XCTAssertEqual(verdict(facts("node", path: "/Users/dev/.nvm/versions/node/v22.0.0/bin/node")), .allowed)
        XCTAssertEqual(verdict(facts("server", path: "/Users/dev/Developer/api/target/debug/server")), .allowed)
        XCTAssertEqual(verdict(facts("java", path: "/Library/Java/JavaVirtualMachines/jdk-21.jdk/Contents/Home/bin/java")), .allowed)
        XCTAssertEqual(verdict(facts("Slack", path: "/Applications/Slack.app/Contents/MacOS/Slack", app: true)), .allowed)
        // A process that was reparented to launchd (nohup, a closed terminal) is still the user's own.
        XCTAssertEqual(verdict(facts("vite", path: "/Users/dev/project/node_modules/.bin/vite", ppid: 1)), .allowed)
    }

    func testHomebrewFormulaNames() {
        XCTAssertEqual(HomebrewService.formula(forPath: "/opt/homebrew/Cellar/redis/7.2.4/bin/redis-server"), "redis")
        XCTAssertEqual(HomebrewService.formula(forPath: "/opt/homebrew/opt/postgresql@16/bin/postgres"), "postgresql@16")
        XCTAssertEqual(HomebrewService.formula(forPath: "/usr/local/Cellar/mysql/8.0/bin/mysqld"), "mysql")
        XCTAssertNil(HomebrewService.formula(forPath: "/opt/homebrew/bin/node"))
    }

    func testOutermostAppBundle() {
        XCTAssertEqual(LibProc.outermostAppBundle("/Applications/Google Chrome.app/Contents/Frameworks/X.framework/Helpers/H.app/Contents/MacOS/H"),
                       "/Applications/Google Chrome.app")
        XCTAssertNil(LibProc.outermostAppBundle("/opt/homebrew/bin/node"))
    }
}

/// Stopping real processes: a child `sleep` started by the test.
@MainActor
final class ProcessStopperTests: XCTestCase {
    private func spawnSleep() throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep")
        p.arguments = ["30"]
        try p.run()
        return p
    }

    private func sample(_ pid: Int32) -> ProcessSample? {
        guard let info = LibProc.bsdInfo(pid) else { return nil }
        let path = LibProc.path(pid)
        var s = ProcessSample(pid: pid, ppid: info.ppid, uid: info.uid, name: info.name, path: path,
                              startMicros: info.startMicros, memory: nil, cpu: 0, threads: nil,
                              appBundlePath: nil, isRegularApp: false, isAppleSigned: false, verdict: .allowed)
        s.verdict = ProcessPolicy.evaluate(s.facts, in: .current())
        return s
    }

    func testRefusesToStopSystemPrograms() async throws {
        // /bin/sleep lives in a macOS folder: protected, even though the test started it.
        let child = try spawnSleep()
        defer { child.terminate() }
        let target = try XCTUnwrap(sample(child.processIdentifier))
        XCTAssertTrue(target.verdict.isProtected)
        let result = await ProcessStopper.stop(target, mode: .forceQuit)
        guard case .refused = result else { return XCTFail("Expected refusal, got \(result)") }
        XCTAssertTrue(child.isRunning)
    }

    func testReusedPIDIsNeverKilled() async throws {
        let child = try spawnSleep()
        defer { child.terminate() }
        var target = try XCTUnwrap(sample(child.processIdentifier))
        // Pretend the remembered process started at another time: the PID now belongs to "another program".
        target.startMicros -= 5_000_000
        target.verdict = .allowed
        let result = await ProcessStopper.stop(target, mode: .forceQuit)
        XCTAssertEqual(result, .alreadyGone)
        XCTAssertTrue(child.isRunning, "a process whose start time doesn't match must not be signalled")
    }

    func testStopsAnAllowedProcess() async throws {
        // A copy of sleep in a temporary folder under the home folder counts as the user's own program.
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/MyMacTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("my-dev-server")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: copy)
        // Re-sign it ad hoc so it's no longer Apple's: now it's "the user's own program".
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["-f", "-s", "-", copy.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()

        let p = Process()
        p.executableURL = copy
        p.arguments = ["30"]
        try p.run()
        defer { if p.isRunning { p.terminate() } }
        // Some environments (CI runners) kill a re-signed copy of a system binary on launch.
        // Then there is nothing to stop, so say so instead of failing.
        try await Task.sleep(nanoseconds: 300_000_000)
        try XCTSkipUnless(p.isRunning, "the re-signed copy exited at once (status \(p.terminationStatus), "
                          + "reason \(p.terminationReason.rawValue))")

        let target = try XCTUnwrap(sample(p.processIdentifier))
        // The copy is still Apple-signed, so the policy correctly treats it as a macOS component.
        if LibProc.isAppleSigned(copy.path) {
            XCTAssertTrue(ProcessPolicy.evaluate(ProcessPolicy.Facts(
                pid: target.pid, ppid: target.ppid, uid: target.uid, name: target.name, path: target.path,
                isRegularApp: false, isAppleSigned: true, appBundlePath: nil), in: .current()).isProtected)
            let result = await ProcessStopper.stop(target, mode: .quit)
            guard case .refused = result else { return XCTFail("Apple-signed copy must be refused, got \(result)") }
            return
        }
        let context = ProcessPolicy.Context.current()
        let details = "path=\(target.path ?? "nil") uid=\(target.uid) ppid=\(target.ppid) "
            + "home=\(context.home) currentUID=\(context.currentUID) ownPID=\(context.ownPID)"
        XCTAssertEqual(target.verdict, .allowed, details)
        let result = await ProcessStopper.stop(target, mode: .quit)
        XCTAssertEqual(result, .stopped, "stop result: \(result); \(details)")
    }
}

final class PortScannerTests: XCTestCase {
    func testParsesLsofFieldOutput() {
        let output = """
        p812
        cnode
        f23
        PTCP
        n*:3000
        f24
        PTCP
        n[::1]:3000
        p990
        cpostgres
        f7
        PTCP
        n127.0.0.1:5432
        f8
        PTCP
        n[::1]:5432
        p77
        cControlCenter
        f12
        PTCP
        n*:7000
        """
        let ports = PortScanner.parseLsof(output)
        XCTAssertEqual(ports.map(\.port), [3000, 5432, 7000])
        XCTAssertEqual(ports[0].command, "node")
        XCTAssertEqual(ports[0].addresses, ["*", "::1"])
        XCTAssertFalse(ports[0].isLocalOnly)
        XCTAssertTrue(ports[1].isLocalOnly)
        XCTAssertEqual(ports[1].pid, 990)
    }

    func testSkipsConnectedUDPAndWildcards() {
        let output = """
        p55
        cSlack
        f30
        PUDP
        n10.0.0.2:50123->1.1.1.1:443
        f31
        PUDP
        n*:*
        f32
        PUDP
        n*:5353
        """
        let ports = PortScanner.parseLsof(output)
        XCTAssertEqual(ports.map(\.port), [5353])
        XCTAssertEqual(ports.first?.proto, .udp)
    }

    func testDockerPublishedPorts() {
        XCTAssertEqual(PortScanner.publishedPorts("0.0.0.0:5432->5432/tcp, :::5432->5432/tcp"), [5432])
        XCTAssertEqual(PortScanner.publishedPorts("0.0.0.0:8000-8002->8000-8002/tcp"), [8000, 8001, 8002])
        XCTAssertEqual(PortScanner.publishedPorts("6379/tcp"), [])
        let containers = PortScanner.parseDockerPs("abc123\tdb\tpostgres:16\t0.0.0.0:5432->5432/tcp\nffe\tworker\tapp:latest\t\n")
        XCTAssertEqual(containers.count, 2)
        XCTAssertEqual(containers[0].name, "db")
        XCTAssertEqual(containers[0].hostPorts, [5432])
        XCTAssertTrue(containers[1].hostPorts.isEmpty)
    }

    func testExplainsMacOSPorts() {
        XCTAssertTrue(PortScanner.systemNote(port: 5000, command: "ControlCenter")?.contains("AirPlay") == true)
        XCTAssertNil(PortScanner.systemNote(port: 3000, command: "node"))
    }
}

final class ActivityMathTests: XCTestCase {
    func testCPUPercent() {
        // 0.5 s of CPU time over 1 s is 50% of one core; 2 s over 1 s is 200% (two cores busy).
        XCTAssertEqual(ProcessSampler.cpuPercent(previousNanos: 1_000_000_000, currentNanos: 1_500_000_000, elapsedNanos: 1e9), 50, accuracy: 0.001)
        XCTAssertEqual(ProcessSampler.cpuPercent(previousNanos: 0, currentNanos: 2_000_000_000, elapsedNanos: 1e9), 200, accuracy: 0.001)
        XCTAssertEqual(ProcessSampler.cpuPercent(previousNanos: 5, currentNanos: 4, elapsedNanos: 1e9), 0)
    }

    func testCoreUsage() {
        let usage = SystemReadings.coreUsage(previous: [(100, 1000), (0, 0)], current: [(600, 2000), (0, 0)])
        XCTAssertEqual(usage[0], 0.5, accuracy: 0.0001)
        XCTAssertEqual(usage[1], 0)
    }

    func testGroupsHelpersUnderTheirApp() {
        func p(_ pid: Int32, _ path: String, app: Bool = false, mem: Int64) -> ProcessSample {
            ProcessSample(pid: pid, ppid: 1, uid: 501, name: (path as NSString).lastPathComponent, path: path, startMicros: 1,
                          memory: mem, cpu: 1, threads: 1, appBundlePath: LibProc.outermostAppBundle(path),
                          isRegularApp: app, isAppleSigned: false, verdict: .allowed)
        }
        let groups = ProcessGroup.make([
            p(1, "/Applications/Chrome.app/Contents/MacOS/Chrome", app: true, mem: 100),
            p(2, "/Applications/Chrome.app/Contents/Frameworks/H.app/Contents/MacOS/Helper", mem: 50),
            p(3, "/opt/homebrew/bin/node", mem: 10),
        ])
        let chrome = groups.first { $0.appBundlePath == "/Applications/Chrome.app" }
        XCTAssertEqual(chrome?.processes.count, 2)
        XCTAssertEqual(chrome?.memory, 150)
        XCTAssertEqual(chrome?.main?.pid, 1)
        XCTAssertEqual(groups.count, 2)
    }

    func testReadsThisMac() {
        let memory = SystemReadings.memory()
        XCTAssertGreaterThan(memory.total, 0)
        XCTAssertGreaterThan(memory.used, 0)
        XCTAssertFalse(SystemReadings.cpuTicks().isEmpty)
        let me = LibProc.bsdInfo(getpid())
        XCTAssertEqual(me?.uid, getuid())
        XCTAssertNotNil(LibProc.usage(getpid()))
    }
}

final class ActivityHistoryTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ActivityHistory-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func testStoresQueriesAndPrunes() {
        let store = ActivityHistoryStore(directory: dir)
        XCTAssertTrue(store.isOpen)
        let now = Date()
        for i in 0..<12 {
            store.insert(.init(date: now.addingTimeInterval(Double(-i * 10)), used: Int64(8 + i) * 1_000_000_000,
                               compressed: 0, swap: 0, total: 16_000_000_000, pressure: i == 3 ? 2 : 1, cpu: 0.25))
        }
        store.insert(.init(date: now.addingTimeInterval(-10 * 86_400), used: 1, compressed: 0, swap: 0, total: 1, pressure: 1, cpu: 0))

        let series = store.systemSeries(from: now.addingTimeInterval(-3600), to: now, bucket: 60)
        XCTAssertFalse(series.isEmpty)
        XCTAssertTrue(series.contains { $0.pressure == 2 }, "pressure keeps the peak of each bucket")

        let minute = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 60) * 60)
        store.insert(minute: minute, rows: [
            .init(key: "/Applications/Chrome.app", name: "Chrome", avgMemory: 3_000, peakMemory: 4_000, avgCPU: 20, peakCPU: 50),
            .init(key: "proc:node", name: "node", avgMemory: 1_000, peakMemory: 1_500, avgCPU: 90, peakCPU: 120),
        ])
        let top = store.topConsumers(from: now.addingTimeInterval(-3600), to: now.addingTimeInterval(60))
        XCTAssertEqual(top.first?.name, "Chrome")
        XCTAssertEqual(store.topConsumers(from: now.addingTimeInterval(-3600), to: now.addingTimeInterval(60), byCPU: true).first?.name, "node")
        XCTAssertEqual(store.processes(near: now)?.rows.count, 2)

        store.prune(keepingDays: 7, now: now)
        XCTAssertTrue(store.systemSeries(from: now.addingTimeInterval(-30 * 86_400), to: now.addingTimeInterval(-8 * 86_400), bucket: 60).isEmpty)
        XCTAssertFalse(store.systemSeries(from: now.addingTimeInterval(-3600), to: now, bucket: 60).isEmpty)
    }

    func testMinuteAccumulatorKeepsTopUsers() {
        var acc = MinuteAccumulator()
        let base = Date(timeIntervalSince1970: 1_800_000_000)   // on a minute boundary
        XCTAssertNil(acc.add(date: base, groups: [(key: "a", name: "A", memory: 100, cpu: 10),
                                                  (key: "b", name: "B", memory: 300, cpu: 1)]))
        XCTAssertNil(acc.add(date: base.addingTimeInterval(30), groups: [(key: "a", name: "A", memory: 200, cpu: 30)]))
        let finished = acc.add(date: base.addingTimeInterval(61), groups: [(key: "c", name: "C", memory: 1, cpu: 0)])
        XCTAssertEqual(finished?.minute, base)
        let rows = finished?.rows ?? []
        let a = rows.first { $0.key == "a" }
        XCTAssertEqual(a?.avgMemory, 150)
        XCTAssertEqual(a?.peakMemory, 200)
        XCTAssertEqual(a?.avgCPU ?? 0, 20, accuracy: 0.001)
        // Only one row per key, even when it's in both the memory and CPU top lists.
        XCTAssertEqual(Set(rows.map(\.key)).count, rows.count)

        var small = MinuteAccumulator()
        _ = small.add(date: base, groups: (0..<50).map { (key: "k\($0)", name: "K", memory: Int64($0), cpu: Double($0)) })
        XCTAssertEqual(small.summary(keepTop: 5).count, 5, "top 5 by memory and by CPU are the same five here")
    }
}
