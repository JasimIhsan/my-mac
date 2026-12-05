import AppKit
import Foundation

/// Updates the installed app from its source folder: pull (when the repo has a remote), build Release,
/// then swap the app bundle and relaunch.
@MainActor
final class UpdaterModel: ObservableObject {
    enum Step: Int, CaseIterable, Identifiable {
        case pull, generate, build, install
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .pull: return "Get the latest changes"
            case .generate: return "Generate the Xcode project"
            case .build: return "Build My Mac"
            case .install: return "Install and relaunch"
            }
        }
    }

    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available
        case noSource(String)
        case updating(Step)
        case failed(String)
    }

    @Published var showSheet = false
    @Published private(set) var status: Status = .idle
    /// Commits the installed app doesn't have yet ("abc1234 Fix the layout").
    @Published private(set) var newCommits: [String] = []
    @Published private(set) var remoteBehind = 0
    @Published private(set) var hasLocalEdits = false
    @Published private(set) var sourceHead = ""
    @Published private(set) var lastChecked: Date?

    private let shell: ShellRunner
    private let log: LogStore
    private static let sourceKey = "updateSourcePath"

    static let bundleID = Bundle.main.bundleIdentifier ?? "com.example.MyMac"
    static let installedCommit = (Bundle.main.object(forInfoDictionaryKey: "MyMacBuildCommit") as? String) ?? ""
    static let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"

    init(shell: ShellRunner, log: LogStore) {
        self.shell = shell
        self.log = log
    }

    // MARK: Source folder

    var sourceURL: URL? {
        get {
            if let saved = UserDefaults.standard.string(forKey: Self.sourceKey), !saved.isEmpty {
                return URL(fileURLWithPath: saved)
            }
            guard let built = Bundle.main.object(forInfoDictionaryKey: "MyMacSourcePath") as? String,
                  !built.isEmpty, !built.contains("$(") else { return nil }
            return URL(fileURLWithPath: built)
        }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue?.path, forKey: Self.sourceKey)
        }
    }

    nonisolated static func isSourceFolder(_ url: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: url.appendingPathComponent("project.yml").path)
            && fm.fileExists(atPath: url.appendingPathComponent("MyMac/App/MyMacApp.swift").path)
    }

    var isAvailable: Bool { status == .available }
    var isBusy: Bool {
        if case .updating = status { return true }
        return status == .checking
    }

    /// "abc1234" or "abc1234 + edits" for the installed build.
    var installedDescription: String {
        let commit = Self.installedCommit
        guard !commit.isEmpty else { return "unknown build" }
        let dirty = commit.hasSuffix("-dirty")
        let hash = String(commit.replacingOccurrences(of: "-dirty", with: "").prefix(7))
        return dirty ? "\(hash) + uncommitted edits" : hash
    }

    // MARK: Checking

    func check() {
        guard !isBusy else { return }
        guard let source = sourceURL, Self.isSourceFolder(source) else {
            status = .noSource("Choose the My Mac source folder (the one with project.yml) in Settings → Updates.")
            return
        }
        status = .checking
        Task {
            let isGit = await git(["rev-parse", "--is-inside-work-tree"], in: source).succeeded
            var commits: [String] = []
            var behind = 0
            var edits = false
            var head = ""
            if isGit {
                head = await git(["rev-parse", "HEAD"], in: source).stdout.trimmed
                edits = !(await git(["status", "--porcelain"], in: source).stdout.trimmed.isEmpty)
                // A remote, if there is one: fetch and count what's new there.
                if await git(["rev-parse", "--abbrev-ref", "@{u}"], in: source).succeeded {
                    _ = await git(["fetch", "--quiet"], in: source, timeout: 60)
                    behind = Int(await git(["rev-list", "--count", "HEAD..@{u}"], in: source).stdout.trimmed) ?? 0
                    if behind > 0 {
                        commits += await git(["log", "--format=%h %s", "HEAD..@{u}"], in: source).stdout.lines
                    }
                }
                // Local commits made since this app was built.
                let installed = Self.installedCommit.replacingOccurrences(of: "-dirty", with: "")
                if !installed.isEmpty, installed != head,
                   await git(["cat-file", "-e", installed + "^{commit}"], in: source).succeeded {
                    commits += await git(["log", "--format=%h %s", "\(installed)..HEAD"], in: source).stdout.lines
                }
            }
            newCommits = commits
            remoteBehind = behind
            hasLocalEdits = edits
            sourceHead = head
            lastChecked = Date()

            let installed = Self.installedCommit
            let current = head.isEmpty ? "" : head + (edits ? "-dirty" : "")
            // Uncommitted edits can't be compared exactly, so they always count as an update.
            let outdated = installed.isEmpty || behind > 0 || installed != current || edits
            status = (isGit && !outdated) ? .upToDate : .available
        }
    }

    // MARK: Updating

    func update() {
        guard !isBusy, let source = sourceURL, Self.isSourceFolder(source) else { return }
        Task { await runUpdate(source: source) }
    }

    private func runUpdate(source: URL) async {
        info("Updating My Mac from \(source.path)")

        status = .updating(.pull)
        if remoteBehind > 0 {
            let pull = await git(["pull", "--ff-only"], in: source, timeout: 120)
            guard pull.succeeded else {
                return fail("Couldn't get the latest changes: \(pull.stderr.trimmed.lines.last ?? "git pull failed"). "
                            + "Commit or stash your edits in the source folder, then try again.")
            }
        }

        status = .updating(.generate)
        if shell.which("xcodegen") != nil {
            let gen = await shell.run("xcodegen", ["generate", "--quiet"], timeout: 120, cwd: source)
            guard gen.succeeded else { return fail("xcodegen failed: \(gen.stderr.trimmed)") }
        } else if !FileManager.default.fileExists(atPath: source.appendingPathComponent("MyMac.xcodeproj").path) {
            return fail("XcodeGen isn't installed (brew install xcodegen), and there's no generated project.")
        }

        status = .updating(.build)
        var commit = await git(["rev-parse", "HEAD"], in: source).stdout.trimmed
        if !commit.isEmpty, !(await git(["status", "--porcelain"], in: source).stdout.trimmed.isEmpty) {
            commit += "-dirty"
        }
        let build = await shell.run("xcodebuild", [
            "-project", "MyMac.xcodeproj", "-scheme", "MyMac", "-configuration", "Release",
            "-derivedDataPath", "build", "build", "MYMAC_BUILD_COMMIT=\(commit)",
        ], timeout: 1800, cwd: source, quiet: true)
        let built = source.appendingPathComponent("build/Build/Products/Release/My Mac.app")
        guard build.succeeded, FileManager.default.fileExists(atPath: built.path) else {
            let errors = (build.stdout + "\n" + build.stderr).lines.filter { $0.contains("error:") }
            for line in errors.prefix(20) { log.append(LogEntry(kind: .error, text: line)) }
            return fail("The build failed" + (errors.first.map { ": \($0)" } ?? ".") + " See the Log for details.")
        }
        guard Bundle(url: built)?.bundleIdentifier == Self.bundleID else {
            return fail("The new build has a different bundle ID, so it wasn't installed.")
        }
        info("Built \(commit.isEmpty ? "My Mac" : String(commit.prefix(7)))")

        status = .updating(.install)
        let destination = Self.installDestination()
        do {
            try relaunch(replacing: destination, with: built)
        } catch {
            return fail("Couldn't start the installer: \(error.localizedDescription)")
        }
    }

    /// The running copy when it's installed, otherwise /Applications/My Mac.app.
    static func installDestination() -> URL {
        let current = Bundle.main.bundleURL
        let folders = AppUninstaller.appFolders.map(\.path)
        if folders.contains(current.deletingLastPathComponent().path) { return current }
        return URL(fileURLWithPath: "/Applications/My Mac.app")
    }

    /// Hands over to a small script that waits for this app to quit, swaps the bundle (restoring the old one if
    /// the copy fails), and opens the new version.
    private func relaunch(replacing destination: URL, with built: URL) throws {
        if FileManager.default.fileExists(atPath: destination.path),
           Bundle(url: destination)?.bundleIdentifier != Self.bundleID {
            throw CleanerError.pathRejected("\(destination.path) belongs to another app")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", Self.swapScript, "my-mac-updater", String(ProcessInfo.processInfo.processIdentifier),
                             built.path, destination.path, "open"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        info("Installing into \(destination.path) and relaunching…")
        // AppKit won't quit while a sheet is up, so close it first; if something still holds the app open,
        // exit anyway (there is nothing unsaved: settings and history are written as they change).
        showSheet = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { exit(0) }
    }

    /// Arguments: pid to wait for, new bundle, destination, "open" to launch it afterwards, and how many
    /// 0.2 s waits to allow (default 150). A copy that is still running is never replaced.
    nonisolated static let swapScript = """
    pid="$1"; new="$2"; dest="$3"; launch="$4"; tries="${5:-150}"
    for i in {1..$tries}; do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
    kill -0 "$pid" 2>/dev/null && exit 2
    rm -rf "$dest.updating-old"
    [[ -d "$dest" ]] && mv "$dest" "$dest.updating-old"
    if ditto "$new" "$dest"; then
      rm -rf "$dest.updating-old"
    else
      rm -rf "$dest"; [[ -d "$dest.updating-old" ]] && mv "$dest.updating-old" "$dest"
      exit 1
    fi
    if [[ "$launch" == "open" ]]; then
      /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest"
      open "$dest"
    fi
    """

    // MARK: Helpers

    private func git(_ args: [String], in dir: URL, timeout: TimeInterval = 30) async -> ShellResult {
        await shell.run("git", args, timeout: timeout, cwd: dir, quiet: true)
    }

    private func fail(_ message: String) {
        log.append(LogEntry(kind: .error, text: "Update failed: \(message)"))
        status = .failed(message)
    }

    private func info(_ text: String) { log.append(LogEntry(kind: .info, text: text)) }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var lines: [String] { split(whereSeparator: \.isNewline).map(String.init) }
}
