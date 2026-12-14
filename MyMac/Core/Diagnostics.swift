import Foundation

/// Which kind of build is running, which decides how much technical detail the app shows.
///
/// - Developer builds (built from the source folder, including Debug builds from Xcode) show the
///   technical detail behind every message: the command, its exit code and its error output, and the
///   Log window.
/// - Release builds (the downloaded disk image) show plain, friendly messages only.
enum AppEnvironment {
    static let isDeveloperBuild: Bool = {
        #if DEBUG
        return true
        #else
        return UpdaterModel.channel == .source
        #endif
    }()

    /// " See the Log for details." in developer builds; nothing in release builds, which have no Log window.
    static var logHint: String { isDeveloperBuild ? " See the Log for details." : "" }
}

/// A message for the person using the app: a plain sentence that says what happened and, where it helps,
/// what to do next, plus the technical detail a developer needs. The detail is only shown in developer builds.
struct UserMessage: Equatable, Sendable {
    enum Kind: Sendable { case success, info, warning, failure }

    var kind: Kind
    var text: String
    /// Command output, error codes, paths. Shown only in developer builds.
    var detail: String?

    static func success(_ text: String, detail: String? = nil) -> UserMessage { .init(kind: .success, text: text, detail: detail) }
    static func info(_ text: String, detail: String? = nil) -> UserMessage { .init(kind: .info, text: text, detail: detail) }
    static func warning(_ text: String, detail: String? = nil) -> UserMessage { .init(kind: .warning, text: text, detail: detail) }
    static func failure(_ text: String, detail: String? = nil) -> UserMessage { .init(kind: .failure, text: text, detail: detail) }

    /// The detail, if this build shows it.
    var visibleDetail: String? {
        guard AppEnvironment.isDeveloperBuild, let detail, !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return detail
    }

    /// Text for places that only take a single string (menu bar, notifications, alerts).
    var displayText: String {
        guard let detail = visibleDetail else { return text }
        return text + "\n\n" + detail
    }

    /// A failure from any Swift error. `action` completes "Couldn't …", e.g. "empty the Trash".
    static func failure(_ action: String, error: Error) -> UserMessage {
        let ns = error as NSError
        let friendly: String
        switch (ns.domain, ns.code) {
        case (NSCocoaErrorDomain, NSFileReadNoPermissionError), (NSCocoaErrorDomain, NSFileWriteNoPermissionError),
             (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)):
            friendly = "Couldn't \(action) because macOS didn't allow it. Check that My Mac has Full Disk Access in System Settings › Privacy & Security."
        case (NSCocoaErrorDomain, NSFileNoSuchFileError), (NSCocoaErrorDomain, NSFileReadNoSuchFileError),
             (NSPOSIXErrorDomain, Int(ENOENT)):
            friendly = "Couldn't \(action) because the item is no longer there."
        case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)):
            friendly = "Couldn't \(action) because your Mac is out of space."
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet), (NSURLErrorDomain, NSURLErrorNetworkConnectionLost),
             (NSURLErrorDomain, NSURLErrorTimedOut), (NSURLErrorDomain, NSURLErrorCannotFindHost),
             (NSURLErrorDomain, NSURLErrorCannotConnectToHost):
            friendly = "Couldn't \(action). Check your internet connection and try again."
        case (NSCocoaErrorDomain, NSUserCancelledError), (NSURLErrorDomain, NSURLErrorCancelled):
            friendly = "Cancelled. Nothing was changed."
        default:
            friendly = "Couldn't \(action). Please try again."
        }
        return .failure(friendly, detail: "\(ns.domain) \(ns.code): \(ns.localizedDescription)")
    }
}

extension UserMessage {
    /// A message for any error the app throws: its own errors keep their wording, everything else is
    /// turned into a plain sentence. `action` completes "Couldn't …".
    static func from(_ error: Error, action: String) -> UserMessage {
        switch error {
        case CleanerError.failed(let message):
            return message
        case CleanerError.pathRejected(let detail):
            return .failure("Skipped to keep your Mac safe: My Mac only removes items in places it knows are safe.", detail: detail)
        case CleanerError.toolFailed(let text):
            return .failure(text)
        case let error as UpdateError:
            return .failure(error.message)
        case let error as PathValidationError:
            return .failure("Skipped to keep your Mac safe: My Mac only removes items in places it knows are safe.",
                            detail: error.localizedDescription)
        default:
            return .failure(action, error: error)
        }
    }
}

extension ShellResult {
    /// The technical summary of a run: exit status and the end of its error output.
    var technicalDetail: String {
        var lines = [timedOut ? "Timed out after \(Int(duration))s" : "Exit code \(exitCode)"]
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let out = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !err.isEmpty { lines.append(String(err.suffix(1500))) } else if !out.isEmpty { lines.append(String(out.suffix(1500))) }
        return lines.joined(separator: "\n")
    }

    /// A friendly failure message for a run that didn't succeed. `action` completes "Couldn't …".
    func failureMessage(_ action: String, tool: String) -> UserMessage {
        if exitCode == 127, let name = ToolCatalog.name(for: tool) {
            return .failure("Couldn't \(action) because \(name) isn't installed.", detail: technicalDetail)
        }
        if timedOut {
            return .failure("Couldn't \(action) because it took too long. Please try again.", detail: technicalDetail)
        }
        let lower = (stderr + stdout).lowercased()
        if lower.contains("cannot connect to the docker daemon") || lower.contains("is the docker daemon running") {
            return .failure("Couldn't \(action) because Docker isn't running. Open Docker Desktop or OrbStack and try again.", detail: technicalDetail)
        }
        if lower.contains("could not resolve host") || lower.contains("network is unreachable") || lower.contains("connection timed out") {
            return .failure("Couldn't \(action). Check your internet connection and try again.", detail: technicalDetail)
        }
        if lower.contains("permission denied") || lower.contains("operation not permitted") {
            return .failure("Couldn't \(action) because macOS didn't allow it.", detail: technicalDetail)
        }
        return .failure("Couldn't \(action). Please try again.", detail: technicalDetail)
    }
}

/// Friendly names and install hints for the command-line tools the app can use.
enum ToolCatalog {
    struct Tool: Sendable {
        let name: String
        let commands: [String]
        let installHint: String
        let url: URL?
    }

    static let all: [Tool] = [
        Tool(name: "Homebrew", commands: ["brew"], installHint: "Install it from brew.sh.", url: URL(string: "https://brew.sh")),
        Tool(name: "Docker", commands: ["docker"], installHint: "Install Docker Desktop or OrbStack.", url: URL(string: "https://docs.docker.com/desktop/setup/install/mac-install/")),
        Tool(name: "GitHub CLI", commands: ["gh"], installHint: "Install it with Homebrew: brew install gh.", url: URL(string: "https://cli.github.com")),
        Tool(name: "Git", commands: ["git"], installHint: "Install the Xcode Command Line Tools by running xcode-select --install in Terminal.", url: URL(string: "https://git-scm.com/downloads/mac")),
        Tool(name: "Node.js and npm", commands: ["npm", "node", "npx"], installHint: "Install Node.js from nodejs.org or with Homebrew.", url: URL(string: "https://nodejs.org")),
        Tool(name: "pnpm", commands: ["pnpm"], installHint: "Install it from pnpm.io.", url: URL(string: "https://pnpm.io/installation")),
        Tool(name: "Yarn", commands: ["yarn"], installHint: "Install it from yarnpkg.com.", url: URL(string: "https://yarnpkg.com")),
        Tool(name: "Bun", commands: ["bun"], installHint: "Install it from bun.sh.", url: URL(string: "https://bun.sh")),
        Tool(name: "Rust", commands: ["cargo", "rustup", "rustc"], installHint: "Install it from rustup.rs.", url: URL(string: "https://rustup.rs")),
        Tool(name: "Xcode", commands: ["xcrun", "xcodebuild", "simctl"], installHint: "Install Xcode from the App Store.", url: URL(string: "https://apps.apple.com/app/xcode/id497799835")),
        Tool(name: "XcodeGen", commands: ["xcodegen"], installHint: "Install it with Homebrew: brew install xcodegen.", url: URL(string: "https://github.com/yonaskolb/XcodeGen")),
        Tool(name: "CocoaPods", commands: ["pod"], installHint: "Install it from cocoapods.org.", url: URL(string: "https://cocoapods.org")),
        Tool(name: "Flutter", commands: ["flutter", "dart"], installHint: "Install it from flutter.dev.", url: URL(string: "https://docs.flutter.dev/get-started/install/macos")),
        Tool(name: "Python and pip", commands: ["pip", "pip3", "python3"], installHint: "Install Python from python.org or with Homebrew.", url: URL(string: "https://www.python.org/downloads/macos/")),
        Tool(name: "Gradle", commands: ["gradle"], installHint: "Install it with Homebrew: brew install gradle.", url: URL(string: "https://gradle.org/install/")),
        Tool(name: "Go", commands: ["go"], installHint: "Install it from go.dev.", url: URL(string: "https://go.dev/dl/")),
    ]

    static func tool(for command: String) -> Tool? {
        let base = (command as NSString).lastPathComponent
        return all.first { $0.commands.contains(base) }
    }

    static func name(for command: String) -> String? {
        tool(for: command)?.name ?? (command.isEmpty ? nil : (command as NSString).lastPathComponent)
    }

    /// "Docker isn't installed. Install Docker Desktop or OrbStack."
    static func missingMessage(_ command: String, feature: String? = nil) -> String {
        let t = tool(for: command)
        let name = t?.name ?? command
        var text = "\(name) isn't installed"
        if let feature { text += ", so \(feature) isn't available" }
        text += "."
        if let hint = t?.installHint { text += " " + hint }
        return text
    }
}

extension ShellRunner {
    /// Whether a full Xcode is installed. macOS ships /usr/bin/xcrun even without Xcode, and running it
    /// then opens the "install command line developer tools" dialog, so check before calling simctl.
    static var hasXcode: Bool {
        let folders = ["/Applications", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        return folders.contains { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
                .contains { $0.hasPrefix("Xcode") && $0.hasSuffix(".app") }
        }
    }
}
