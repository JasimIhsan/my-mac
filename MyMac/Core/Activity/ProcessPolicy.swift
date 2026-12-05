import Foundation

/// Decides which processes My Mac may stop. It is deny-by-default: a process can only be stopped when it is
/// provably the user's own software, outside macOS, and not something the Mac or the login session needs.
/// Every Quit, Force Quit, port action and suggestion goes through `evaluate`.
enum ProcessPolicy {
    enum Verdict: Hashable, Sendable {
        /// Look only: no actions, with the reason shown.
        case protected(String)
        /// Quit (SIGTERM or a normal app quit) after a warning; never Force Quit, never in a batch.
        case caution(String)
        /// Quit and Force Quit after a normal confirmation.
        case allowed

        var canQuit: Bool { if case .protected = self { return false } else { return true } }
        var canForceQuit: Bool { self == .allowed }
        var reason: String? {
            switch self {
            case .protected(let r), .caution(let r): return r
            case .allowed: return nil
            }
        }
        var isProtected: Bool { !canQuit }
    }

    /// What is known about one process.
    struct Facts: Hashable, Sendable {
        var pid: Int32
        var ppid: Int32
        var uid: UInt32
        var name: String
        /// Full path of the executable, or nil when macOS wouldn't say.
        var path: String?
        /// A normal app with a Dock icon (NSRunningApplication activation policy `.regular`).
        var isRegularApp: Bool
        /// Signed by Apple itself ("anchor apple"), i.e. part of macOS or an Apple app.
        var isAppleSigned: Bool
        /// The outermost `.app` bundle the executable lives in, if any.
        var appBundlePath: String?
    }

    /// Who is asking.
    struct Context: Sendable {
        var currentUID: UInt32
        var ownPID: Int32
        /// My Mac's parent processes: stopping them would take My Mac down too.
        var ownAncestors: Set<Int32>
        var home: String

        static func current() -> Context {
            let pid = getpid()
            var ancestors = Set<Int32>()
            var cursor = getppid()
            while cursor > 1, !ancestors.contains(cursor) {
                ancestors.insert(cursor)
                guard let parent = LibProc.bsdInfo(cursor)?.ppid, parent != cursor else { break }
                cursor = parent
            }
            return Context(currentUID: getuid(), ownPID: pid, ownAncestors: ancestors,
                           home: FileManager.default.homeDirectoryForCurrentUser.path)
        }
    }

    /// Processes that keep macOS or the login session working. Matched by name, so even a process that
    /// merely shares one of these names is left alone.
    static let alwaysProtected: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow", "Finder", "Dock", "SystemUIServer",
        "ControlCenter", "NotificationCenter", "Spotlight", "WindowManager", "mds", "mds_stores", "mdworker",
        "mdworker_shared", "cfprefsd", "distnoted", "trustd", "secd", "securityd", "coreaudiod", "mDNSResponder",
        "configd", "UserEventAgent", "sharingd", "bluetoothd", "TextInputMenuAgent", "universalaccessd",
        "coreservicesd", "lsd", "runningboardd", "opendirectoryd", "syslogd", "logd", "fseventsd", "powerd",
        "kextd", "hidd", "airportd", "rapportd", "identityservicesd", "usernoted", "pboard", "tccd",
        "accountsd", "CoreServicesUIAgent", "AirPlayUIAgent", "talagent", "nsurlsessiond", "backgroundtaskmanagementd",
        "ViewBridgeAuxiliary", "chronod", "dmd", "softwareupdated", "corespotlightd", "Activity Monitor",
    ]

    /// Folders that belong to macOS.
    static let systemPrefixes = [
        "/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/bin/", "/usr/lib/", "/usr/bin/",
        "/Library/Apple/", "/private/", "/Library/CoreMediaIO/", "/Library/Audio/",
    ]

    /// Interpreters in /usr/bin that may be running the user's own code.
    static let systemInterpreters: Set<String> = ["python3", "python", "ruby", "perl", "php", "java", "make"]

    /// Where the user's own software lives (besides the home folder).
    static let userPrefixes = [
        "/Applications/", "/opt/homebrew/", "/usr/local/", "/Library/Developer/", "/Library/Frameworks/",
        "/Library/Java/", "/Library/Application Support/",
    ]

    static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "login", "tmux", "screen", "nu"]

    static func evaluate(_ f: Facts, in c: Context) -> Verdict {
        // 1. The Mac itself and My Mac.
        if f.pid <= 1 { return .protected("Part of macOS: the Mac can't run without it.") }
        if f.pid == c.ownPID { return .protected("This is My Mac.") }
        if c.ownAncestors.contains(f.pid) { return .protected("My Mac runs inside this process.") }

        // 2. Names that must keep running.
        if alwaysProtected.contains(f.name) {
            return .protected("Keeps macOS or your login session working.")
        }

        // 3. Only the user's own processes.
        if f.uid != c.currentUID {
            return .protected(f.uid == 0 ? "Runs as root (part of macOS or a system service)."
                                         : "Runs as another user or a system account.")
        }

        guard let path = f.path, path.hasPrefix("/") else {
            return .protected("macOS didn't say where this program is, so it can't be checked.")
        }

        // 4. Normal apps quit like they do from the Dock. Apple's own apps only get a normal Quit.
        if f.isRegularApp {
            if path.hasPrefix("/System/") || f.isAppleSigned && !path.hasPrefix("/Applications/") {
                return .caution("An Apple app. It can be quit normally, like from the Dock.")
            }
            return .allowed
        }

        // 5. Programs inside macOS's folders.
        if systemPrefixes.contains(where: path.hasPrefix) {
            if path.hasPrefix("/usr/bin/"), systemInterpreters.contains((path as NSString).lastPathComponent) {
                return .caution("A system interpreter running a script. Make sure it's yours before quitting it.")
            }
            return .protected("Part of macOS.")
        }

        // 6. Only known places for the user's own software.
        let inHome = path.hasPrefix(c.home + "/")
        guard inHome || userPrefixes.contains(where: path.hasPrefix) else {
            return .protected("Runs from \(((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath), which isn't a place for your own software.")
        }

        // 7. Apple-signed background programs are macOS components, wherever they are (Xcode's tools aside).
        if f.isAppleSigned && !path.hasPrefix("/Applications/") && !path.hasPrefix("/Library/Developer/") {
            return .protected("Part of macOS (signed by Apple).")
        }

        // 8. Allowed, but some need a warning.
        if shells.contains(f.name) {
            return .caution("A shell. Quitting it closes a terminal session.")
        }
        if HomebrewService.formula(forPath: path) != nil, f.ppid == 1 {
            return .caution("A Homebrew service. Use Stop Service, or launchd may start it again.")
        }
        if let app = f.appBundlePath {
            let appName = ((app as NSString).lastPathComponent as NSString).deletingPathExtension
            if appName.lowercased().contains("docker") || appName == "OrbStack" {
                return .caution("Part of \(appName). Stop containers or quit \(appName) instead.")
            }
            return .caution("Part of \(appName). Quitting it may close a tab or window; quit \(appName) to stop it all.")
        }
        if f.isAppleSigned {
            return .caution("An Apple developer tool (from Xcode or the Command Line Tools).")
        }
        return .allowed
    }
}

/// Recognises Homebrew services (`brew services start <formula>`).
enum HomebrewService {
    /// "postgresql@16" for /opt/homebrew/Cellar/postgresql@16/16.4/bin/postgres.
    static func formula(forPath path: String) -> String? {
        for marker in ["/Cellar/", "/opt/homebrew/opt/", "/usr/local/opt/"] {
            guard let range = path.range(of: marker) else { continue }
            let rest = path[range.upperBound...]
            if let name = rest.split(separator: "/").first, !name.isEmpty { return String(name) }
        }
        return nil
    }
}
