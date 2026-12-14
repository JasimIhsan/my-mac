import AppKit
import Foundation

/// Updates the installed app. Builds published on GitHub download the latest release's disk image; builds made
/// from a clone pull, build Release from that folder. Either way the bundle is swapped and relaunched, and
/// settings and history (kept outside the app) stay as they are.
@MainActor
final class UpdaterModel: ObservableObject {
    enum Channel: String {
        /// Downloads releases from GitHub.
        case release
        /// Rebuilds from the source folder.
        case source
    }

    enum Step: Int, CaseIterable, Identifiable {
        case pull, generate, build, download, verify, install
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .pull: return "Get the latest changes"
            case .generate: return "Generate the Xcode project"
            case .build: return "Build My Mac"
            case .download: return "Download the new version"
            case .verify: return "Check the download"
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
    /// Release channel: the newest release on GitHub, when it's newer than this copy.
    @Published private(set) var latestRelease: ReleaseInfo?
    @Published private(set) var downloadProgress: Double = 0

    private let shell: ShellRunner
    private let log: LogStore
    private static let sourceKey = "updateSourcePath"

    static let bundleID = Bundle.main.bundleIdentifier ?? "com.example.MyMac"
    static let installedCommit = (Bundle.main.object(forInfoDictionaryKey: "MyMacBuildCommit") as? String) ?? ""
    static let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
    static let channel: Channel = {
        let value = Bundle.main.object(forInfoDictionaryKey: "MyMacUpdateChannel") as? String
        return Channel(rawValue: value ?? "") ?? .source
    }()
    static let repo = (Bundle.main.object(forInfoDictionaryKey: "MyMacUpdateRepo") as? String) ?? ""
    private static let skippedKey = "updateSkippedVersion"
    private static let autoCheckKey = "updateAutoCheck"

    /// Check at launch, and offer a new release when there is one. On by default.
    var checksAutomatically: Bool {
        get { UserDefaults.standard.object(forKey: Self.autoCheckKey) as? Bool ?? true }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: Self.autoCheckKey)
        }
    }

    /// The steps the update sheet shows for this copy.
    var steps: [Step] { Self.channel == .release ? [.download, .verify, .install] : [.pull, .generate, .build, .install] }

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

    /// `automatic` is the check at launch: it may be turned off, and it opens the sheet for a new release
    /// unless the user skipped that version.
    func check(automatic: Bool = false) {
        guard !isBusy else { return }
        if automatic && !checksAutomatically { return }
        if Self.channel == .release {
            Task { await checkRelease(automatic: automatic) }
            return
        }
        guard let source = sourceURL, Self.isSourceFolder(source) else {
            status = .noSource("Choose the My Mac source folder (the one with project.yml) in Settings → Updates.")
            return
        }
        guard shell.which("git") != nil else {
            status = .failed(ToolCatalog.missingMessage("git", feature: "updating from the source folder"))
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
        guard !isBusy else { return }
        if Self.channel == .release {
            if let release = latestRelease { Task { await installRelease(release) } }
            return
        }
        guard let source = sourceURL, Self.isSourceFolder(source) else { return }
        Task { await runUpdate(source: source) }
    }

    /// Don't offer this release again at launch. A newer one will still be offered.
    func skip(_ release: ReleaseInfo) {
        UserDefaults.standard.set(release.version, forKey: Self.skippedKey)
        showSheet = false
    }

    // MARK: Release channel

    private func checkRelease(automatic: Bool) async {
        guard let url = ReleaseUpdates.latestURL(repo: Self.repo) else {
            status = .failed("This copy doesn't know where its releases are published.")
            return
        }
        status = .checking
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MyMac-Updater", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            lastChecked = Date()
            if code == 404 {
                latestRelease = nil
                status = .upToDate
                return
            }
            guard code == 200 else { throw UpdateError("GitHub answered with error \(code).") }
            guard let release = try ReleaseUpdates.parse(data),
                  ReleaseUpdates.isNewer(release.version, than: Self.version) else {
                latestRelease = nil
                status = .upToDate
                return
            }
            latestRelease = release
            status = .available
            info("My Mac \(release.version) is available (this is \(Self.version)).")
            if automatic, UserDefaults.standard.string(forKey: Self.skippedKey) != release.version {
                showSheet = true
            }
        } catch {
            // Offline at launch isn't worth a message.
            status = automatic ? .idle : .failed(UserMessage.failure("check for updates", error: error).displayText)
        }
    }

    private func installRelease(_ release: ReleaseInfo) async {
        info("Updating My Mac to \(release.version) from \(release.dmgURL.absoluteString)")
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("mymac-update-\(UUID().uuidString)")
        let mount = work.appendingPathComponent("mount")
        var mounted = false
        func eject() async {
            guard mounted else { return }
            mounted = false
            _ = await shell.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"], timeout: 60, quiet: true)
        }
        do {
            try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
            status = .updating(.download)
            downloadProgress = 0
            let dmg = try await FileDownload.fetch(release.dmgURL, to: work.appendingPathComponent("MyMac.dmg")) { [weak self] value in
                Task { @MainActor in self?.downloadProgress = value }
            }

            status = .updating(.verify)
            if let checksumURL = release.checksumURL {
                let file = try await FileDownload.fetch(checksumURL, to: work.appendingPathComponent("MyMac.sha256")) { _ in }
                guard let expected = ReleaseUpdates.checksum(from: try String(contentsOf: file, encoding: .utf8)),
                      try ReleaseUpdates.sha256(of: dmg) == expected else {
                    throw UpdateError("The download is damaged (its checksum doesn't match).")
                }
            }
            let attach = await shell.run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen",
                                                              "-mountpoint", mount.path], timeout: 120)
            guard attach.succeeded else { throw UpdateError("Couldn't open the disk image.") }
            mounted = true
            guard let appName = try FileManager.default.contentsOfDirectory(atPath: mount.path)
                .first(where: { $0.hasSuffix(".app") }) else { throw UpdateError("The disk image has no app in it.") }
            // Copy it out, so the disk image can be ejected before the swap.
            let staged = work.appendingPathComponent(appName)
            let copy = await shell.run("/usr/bin/ditto", [mount.appendingPathComponent(appName).path, staged.path], timeout: 300)
            await eject()
            guard copy.succeeded else { throw UpdateError("Couldn't copy the new version.") }
            try ReleaseUpdates.checkReplacement(staged, bundleID: Self.bundleID, version: release.version,
                                                currentTeam: ReleaseUpdates.runningTeam())

            status = .updating(.install)
            try relaunch(replacing: Self.installDestination(), with: staged)
        } catch {
            await eject()
            fail(UserMessage.from(error, action: "install the update").displayText)
        }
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
        guard ShellRunner.hasXcode else {
            return fail("Building My Mac needs Xcode. Install Xcode from the App Store, open it once, then try again.")
        }
        var commit = await git(["rev-parse", "HEAD"], in: source).stdout.trimmed
        if !commit.isEmpty, !(await git(["status", "--porcelain"], in: source).stdout.trimmed.isEmpty) {
            commit += "-dirty"
        }
        let build = await shell.run("xcodebuild", [
            "-project", "MyMac.xcodeproj", "-scheme", "MyMac", "-configuration", "Release",
            "-derivedDataPath", "build", "build", "MYMAC_BUILD_COMMIT=\(commit)",
            "MARKETING_VERSION=\(await sourceVersion(in: source))",
            "CURRENT_PROJECT_VERSION=\(await git(["rev-list", "--count", "HEAD"], in: source).stdout.trimmed)",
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { AppQuit.now() }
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

    /// Same as scripts/version.sh: VERSION's major.minor, then the commit count.
    private func sourceVersion(in source: URL) async -> String {
        let base = (try? String(contentsOf: source.appendingPathComponent("VERSION"), encoding: .utf8))?.trimmed ?? "0.1"
        let count = await git(["rev-list", "--count", "HEAD"], in: source).stdout.trimmed
        return "\(base).\(count.isEmpty ? "0" : count)"
    }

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
