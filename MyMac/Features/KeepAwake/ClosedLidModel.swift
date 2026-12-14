import Foundation

/// The "stay awake with the lid closed" switch.
@MainActor
final class ClosedLidModel: ObservableObject {
    @Published private(set) var isOn = false
    /// Waiting for the password, or for sleep to come back.
    @Published private(set) var isWorking = false
    @Published private(set) var endsAt: Date?
    /// Sleep is switched off, but not by this run of the app.
    @Published private(set) var leftOver = false
    @Published private(set) var message: String?
    /// The sudo rule is installed, so switching doesn't ask for a password.
    @Published private(set) var passwordFree = FileManager.default.fileExists(atPath: ClosedLid.ruleFile)
    /// How long the next turn-on lasts; nil means until turned off.
    @Published var minutes: Int? { didSet { defaults.set(minutes ?? 0, forKey: "lidMinutes") } }

    private let shell: ShellRunner
    private let defaults: UserDefaults
    private var flag: URL?
    private var watcher: Task<Void, Never>?

    init(shell: ShellRunner, defaults: UserDefaults = .standard) {
        self.shell = shell
        self.defaults = defaults
        let saved = defaults.object(forKey: "lidMinutes") as? Int ?? 120
        minutes = saved > 0 ? saved : nil
    }

    func toggle() {
        Task { if isOn { await turnOff() } else { await turnOn() } }
    }

    /// Turns it on for this long, restarting it if it's already on.
    func start(minutes: Int?) {
        guard !isWorking else { return }
        self.minutes = minutes
        Task {
            if isOn { await turnOff() }
            await turnOn()
        }
    }

    private func turnOn() async {
        guard !isWorking, !isOn else { return }
        isWorking = true
        defer { isWorking = false }
        message = nil

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mymac-lid-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
            message = "Couldn't create a temporary file."
            return
        }
        let seconds = minutes.map { $0 * 60 }
        func command(passwordless: Bool) -> String {
            ClosedLid.startCommand(flag: file.path, appPID: ProcessInfo.processInfo.processIdentifier,
                                   seconds: seconds, passwordless: passwordless)
        }
        var started: ShellResult?
        if passwordFree {
            let quick = await shell.run("/bin/sh", ["-c", command(passwordless: true)], timeout: 20)
            if quick.succeeded { started = quick }
        }
        // No rule, or it no longer works: ask for the password.
        let result: ShellResult
        if let started {
            result = started
        } else {
            result = await runAsAdmin(command(passwordless: false),
                                      reason: "My Mac wants to keep your Mac awake with the lid closed.")
        }
        guard result.succeeded else {
            try? FileManager.default.removeItem(at: file)
            message = result.stderr.contains("-128") ? "Cancelled. Lid-closed mode is off."
                                                     : "Couldn't turn it on.\(AppEnvironment.logHint)"
            return
        }
        flag = file
        isOn = true
        leftOver = false
        endsAt = seconds.map { Date().addingTimeInterval(Double($0)) }
        watch()
    }

    /// Deleting the flag tells the helper to restore sleep, so no password is needed.
    private func turnOff() async {
        guard !isWorking, isOn else { return }
        isWorking = true
        defer { isWorking = false }
        if let flag { try? FileManager.default.removeItem(at: flag) }
        // Wait for the helper to exit too, so it can't undo a quick turn-on that follows.
        for _ in 0..<20 {
            if await !sleepDisabled(), await !helperIsRunning() { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        finish()
        // The helper didn't do it, so restore directly.
        if await sleepDisabled() { await restoreDirectly() }
        leftOver = await sleepDisabled()
        message = leftOver ? "Sleep is still switched off." : nil
    }

    private func watch() {
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let disabled = await self.sleepDisabled()
                if disabled, !self.isWorking, await !self.helperIsRunning() {
                    self.finish()
                    self.leftOver = true
                    self.message = "The helper stopped, so sleep is still switched off."
                    return
                }
                if !disabled, !self.isWorking {
                    let timeUp = self.endsAt.map { Date() >= $0 } ?? false
                    self.finish()
                    self.message = timeUp ? "Time's up. Your Mac sleeps normally again."
                        : "Turned off: the battery reached \(ClosedLid.lowBattery)%, or something else restored sleep."
                    return
                }
            }
        }
    }

    private func finish() {
        watcher?.cancel()
        watcher = nil
        flag = nil
        isOn = false
        endsAt = nil
    }

    /// Notices sleep left switched off, for example after a forced restart.
    func refresh() async {
        passwordFree = FileManager.default.fileExists(atPath: ClosedLid.ruleFile)
        guard !isOn else { return }
        leftOver = await sleepDisabled()
    }

    func restoreSleep() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        await restoreDirectly()
        leftOver = await sleepDisabled()
        message = leftOver ? "Sleep is still switched off." : nil
    }

    private func restoreDirectly() async {
        if passwordFree,
           await shell.run("sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", "0"], timeout: 10).succeeded {
            return
        }
        _ = await runAsAdmin(ClosedLid.restoreCommand, reason: "My Mac wants to let your Mac sleep normally again.")
    }

    /// Installs the sudo rule. Asks for the password this one time.
    func allowWithoutPassword() async {
        guard !isWorking else { return }
        guard let rule = ClosedLid.sudoRule(user: NSUserName()) else {
            message = "This can't be set up for your user name."
            return
        }
        isWorking = true
        defer { isWorking = false }
        message = nil
        let result = await runAsAdmin(ClosedLid.installRuleCommand(rule),
                                      reason: "My Mac wants to switch lid sleep on and off without asking again.")
        passwordFree = FileManager.default.fileExists(atPath: ClosedLid.ruleFile)
        guard result.succeeded else {
            message = result.stderr.contains("-128") ? "Cancelled. Nothing was changed."
                                                     : "Couldn't set it up.\(AppEnvironment.logHint)"
            return
        }
        // Listing a command with -n only succeeds if sudo actually reads the rule.
        let check = await shell.run("sudo", ["-n", "-l", "/usr/bin/pmset", "-a", "disablesleep", "0"], timeout: 10)
        if !check.succeeded { message = "Set up, but macOS isn't using it, so you'll still be asked." }
    }

    /// Only while off: a running helper may need the rule to restore sleep.
    func requirePasswordAgain() async {
        guard !isWorking, !isOn else { return }
        isWorking = true
        defer { isWorking = false }
        let result = await runAsAdmin(ClosedLid.removeRuleCommand,
                                      reason: "My Mac wants to remove its password-free lid sleep rule.")
        passwordFree = FileManager.default.fileExists(atPath: ClosedLid.ruleFile)
        message = result.succeeded ? nil : "Nothing was changed."
    }

    /// The helper's command line contains the flag file's name.
    private func helperIsRunning() async -> Bool {
        guard let name = flag?.lastPathComponent else { return false }
        // pgrep exits with 1 only when nothing matches; any other failure shouldn't count against the helper.
        return await shell.run("pgrep", ["-f", name], timeout: 10, quiet: true).exitCode != 1
    }

    private func sleepDisabled() async -> Bool {
        ClosedLid.isSleepDisabled(await shell.run("pmset", ["-g"], timeout: 10, quiet: true).stdout)
    }

    /// macOS asks for the password in its own dialog; the app never sees it.
    private func runAsAdmin(_ command: String, reason: String) async -> ShellResult {
        await shell.run("osascript", [
            "-e", "on run argv",
            "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
            "-e", "end run",
            command, reason,
        ], timeout: 180)
    }
}
