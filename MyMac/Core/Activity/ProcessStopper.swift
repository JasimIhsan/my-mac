import AppKit
import Darwin
import Foundation

/// Stops one exact process, only when `ProcessPolicy` allows it. Never matches by name, never signals a
/// process group, never asks for administrator rights.
@MainActor
enum ProcessStopper {
    enum Mode: Sendable {
        /// SIGTERM, or a normal app quit (the app can save and close cleanly).
        case quit
        /// SIGKILL, or a force quit. Unsaved work is lost.
        case forceQuit
    }

    enum Result: Equatable, Sendable {
        case stopped
        case alreadyGone
        case stillRunning
        case refused(String)
        case failed(String)

        var succeeded: Bool { self == .stopped || self == .alreadyGone }
        var message: String {
            switch self {
            case .stopped: return "Stopped."
            case .alreadyGone: return "It had already exited."
            case .stillRunning: return "It's still running. It may be busy saving; try again, or Force Quit if it's allowed."
            case .refused(let reason): return "Not stopped: \(reason)"
            case .failed(let reason): return "Couldn't stop it: \(reason)"
            }
        }
    }

    /// Re-reads everything about the process just before acting, so a reused PID or a changed program is caught.
    static func freshFacts(for target: ProcessSample, context: ProcessPolicy.Context) -> ProcessPolicy.Facts? {
        guard let info = LibProc.bsdInfo(target.pid), info.startMicros == target.startMicros else { return nil }
        let path = LibProc.path(target.pid)
        guard path == target.path else { return nil }
        let app = NSRunningApplication(processIdentifier: target.pid)
        var apple = false
        if info.uid == context.currentUID, let path, !path.hasPrefix("/Applications/"),
           !ProcessPolicy.systemPrefixes.contains(where: path.hasPrefix) {
            apple = LibProc.isAppleSigned(path)
        }
        return ProcessPolicy.Facts(pid: info.pid, ppid: info.ppid, uid: info.uid, name: info.name, path: path,
                                   isRegularApp: app?.activationPolicy == .regular, isAppleSigned: apple,
                                   appBundlePath: path.flatMap(LibProc.outermostAppBundle))
    }

    static func stop(_ target: ProcessSample, mode: Mode) async -> Result {
        let context = ProcessPolicy.Context.current()
        guard target.pid > 1, target.pid != context.ownPID else {
            return .refused("Part of macOS or My Mac itself.")
        }
        // Gone, or the number now belongs to a different program: either way the target has exited.
        guard isSameProcessRunning(target) else { return .alreadyGone }
        guard let facts = freshFacts(for: target, context: context) else {
            return .refused("It exited, and its process number now belongs to another program.")
        }
        let verdict = ProcessPolicy.evaluate(facts, in: context)
        switch mode {
        case .quit where !verdict.canQuit, .forceQuit where !verdict.canForceQuit:
            return .refused(verdict.reason ?? "This process is protected.")
        default: break
        }

        if facts.isRegularApp, let app = NSRunningApplication(processIdentifier: target.pid) {
            let sent = mode == .quit ? app.terminate() : app.forceTerminate()
            if !sent && !app.isTerminated { return .failed("macOS didn't accept the request to quit \(facts.name).") }
        } else if kill(target.pid, mode == .quit ? SIGTERM : SIGKILL) != 0 {
            let code = errno
            if code == ESRCH { return .alreadyGone }
            let friendly = (code == EPERM || code == EACCES)
                ? "macOS didn't allow it. It may belong to another user or to the system."
                : "macOS couldn't send the request."
            return .failed(UserMessage.failure(friendly, detail: "kill(\(target.pid)) failed: errno \(code) \(String(cString: strerror(code)))").displayText)
        }

        // Wait for it to exit: up to 6 s for a normal quit (apps may save first), 2 s for a force quit.
        let deadline = Date().addingTimeInterval(mode == .quit ? 6 : 2)
        while Date() < deadline {
            if !isSameProcessRunning(target) { return .stopped }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return isSameProcessRunning(target) ? .stillRunning : .stopped
    }

    static func isSameProcessRunning(_ target: ProcessSample) -> Bool {
        guard let info = LibProc.bsdInfo(target.pid) else { return false }
        return info.startMicros == target.startMicros && !info.isZombie
    }
}
