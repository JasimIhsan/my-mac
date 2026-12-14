import Foundation

/// Looks for newer versions of the developer tools on this Mac and updates them one at a time.
@MainActor
final class UpdatesModel: ObservableObject {
    @Published private(set) var packages: [OutdatedPackage] = []
    @Published private(set) var versions: [ToolVersion] = []
    @Published private(set) var isChecking = false
    @Published private(set) var checkedAt: Date?
    /// Sources that couldn't be checked.
    @Published private(set) var problems: [String] = []
    /// The package being updated now, and the ones waiting.
    @Published private(set) var updating: String?
    @Published private(set) var queued: Set<String> = []
    @Published private(set) var failures: [String: String] = [:]
    /// Package managers that could be checked (Homebrew, npm, rustup), and the ones that aren't installed.
    @Published private(set) var available: [String] = []
    @Published private(set) var missing: [String] = []

    private let shell: ShellRunner
    private var queue: [OutdatedPackage] = []

    init(shell: ShellRunner) { self.shell = shell }

    var isBusy: Bool { isChecking || updating != nil }

    func check() async {
        guard !isBusy else { return }
        isChecking = true
        defer { isChecking = false }
        problems = []
        failures = [:]
        let managers = ["brew", "npm", "rustup"]
        available = managers.filter { shell.which($0) != nil }
        missing = managers.filter { !available.contains($0) }
        async let brew = checkBrew()
        async let npm = checkNpm()
        async let rust = checkRust()
        async let installed = readVersions()
        let found = await (brew, npm, rust)
        versions = await installed
        packages = found.0 + found.1 + found.2
        checkedAt = Date()
    }

    private func checkBrew() async -> [OutdatedPackage] {
        guard shell.which("brew") != nil else { return [] }
        // Fetches the latest package list; without it "outdated" only knows what it saw last time.
        let refreshed = await shell.run("brew", ["update", "--quiet"], timeout: 300)
        let result = await shell.run("brew", ["outdated", "--json=v2"], timeout: 180, quiet: !AppEnvironment.isDeveloperBuild)
        guard let found = ToolUpdatesParser.brew(result.stdout) else {
            problems.append(result.failureMessage("check Homebrew for updates", tool: "brew").displayText)
            return []
        }
        if !refreshed.succeeded { problems.append("Couldn't refresh Homebrew's package list, so results may be old.") }
        return found
    }

    private func checkNpm() async -> [OutdatedPackage] {
        guard shell.which("npm") != nil else { return [] }
        // npm exits with 1 when something is outdated, so the output decides.
        let result = await shell.run("npm", ["outdated", "-g", "--json"], timeout: 120, quiet: true)
        guard !result.timedOut, result.exitCode == 0 || result.exitCode == 1,
              let found = ToolUpdatesParser.npm(result.stdout) else {
            problems.append(result.failureMessage("check global npm packages", tool: "npm").displayText)
            return []
        }
        return found
    }

    private func checkRust() async -> [OutdatedPackage] {
        guard shell.which("rustup") != nil else { return [] }
        // Some rustup versions exit non-zero when there is an update.
        let result = await shell.run("rustup", ["check"], timeout: 60, quiet: true)
        let found = ToolUpdatesParser.rustup(result.stdout)
        if found.isEmpty && !result.succeeded && result.stdout.isEmpty { problems.append(result.failureMessage("check Rust for updates", tool: "rustup").displayText) }
        return found
    }

    private func readVersions() async -> [ToolVersion] {
        let tools: [(String, String, [String])] = [
            ("Node.js", "node", ["--version"]), ("npm", "npm", ["--version"]), ("Bun", "bun", ["--version"]),
            ("Python", "python3", ["--version"]), ("Ruby", "ruby", ["--version"]), ("Rust", "rustc", ["--version"]),
            ("Go", "go", ["version"]), ("Java", "java", ["-version"]),
        ]
        var found: [ToolVersion] = []
        for (name, tool, arguments) in tools where shell.which(tool) != nil {
            let result = await shell.run(tool, arguments, timeout: 20, quiet: true)
            // Java prints its version to stderr.
            if result.succeeded, let version = ToolUpdatesParser.version(in: result.stdout + result.stderr) {
                found.append(ToolVersion(name: name, version: version))
            }
        }
        return found
    }

    /// Adds packages to the update queue. They run one at a time because Homebrew can't run twice at once.
    func update(_ list: [OutdatedPackage]) {
        guard !isChecking else { return }
        let new = list.filter { !$0.pinned && $0.id != updating && !queued.contains($0.id) }
        guard !new.isEmpty else { return }
        queue += new
        queued.formUnion(new.map(\.id))
        new.forEach { failures[$0.id] = nil }
        if updating == nil { Task { await runQueue() } }
    }

    private func runQueue() async {
        while !queue.isEmpty {
            let package = queue.removeFirst()
            queued.remove(package.id)
            updating = package.id
            let command = package.updateCommand
            // Long timeout: stopping an install half way can leave it broken.
            let result = await shell.run(command.tool, command.arguments, timeout: 3600)
            if result.succeeded {
                packages.removeAll { $0.id == package.id }
            } else {
                failures[package.id] = result.failureMessage("update \(package.name)", tool: command.tool).displayText
            }
            updating = nil
        }
        versions = await readVersions()
    }

    /// Drops everything still waiting; the update already running finishes.
    func cancelQueued() {
        queue = []
        queued = []
    }
}
