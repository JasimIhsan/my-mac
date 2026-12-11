import Foundation

struct ShellResult: Sendable {
    var exitCode: Int32
    var stdout: String
    var stderr: String
    var timedOut: Bool
    var duration: TimeInterval

    var succeeded: Bool { exitCode == 0 && !timedOut }
    static func notFound(_ tool: String) -> ShellResult {
        ShellResult(exitCode: 127, stdout: "", stderr: "\(tool): command not found", timedOut: false, duration: 0)
    }
}

/// Runs command-line tools with a known PATH, a timeout, and full stdout/stderr capture.
/// Every run is reported to the log.
final class ShellRunner: @unchecked Sendable {
    typealias LogSink = @Sendable (LogEntry) -> Void

    private let log: LogSink

    static let searchPaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            // A custom npm folder comes first, as it does in a shell set up to use one.
            "\(home)/.npm-global/bin",
            "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin",
            "\(home)/.docker/bin", "\(home)/.orbstack/bin",
            "/Applications/Docker.app/Contents/Resources/bin",
            "\(home)/.cargo/bin", "\(home)/.bun/bin", "\(home)/.local/bin", "\(home)/Library/pnpm",
            "\(home)/.pyenv/shims", "/Library/Frameworks/Python.framework/Versions/Current/bin",
            "\(home)/.pub-cache/bin", "\(home)/fvm/default/bin",
            "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        ]
    }()

    static var pathVariable: String { searchPaths.joined(separator: ":") }

    init(log: @escaping LogSink) {
        self.log = log
    }

    /// Absolute path of a tool, or nil if it isn't installed in any known location.
    func which(_ tool: String) -> String? {
        if tool.hasPrefix("/") {
            return FileManager.default.isExecutableFile(atPath: tool) ? tool : nil
        }
        for dir in Self.searchPaths {
            let candidate = (dir as NSString).appendingPathComponent(tool)
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    func run(_ tool: String, _ args: [String], timeout: TimeInterval = 120,
             cwd: URL? = nil, quiet: Bool = false) async -> ShellResult {
        let display = ([tool] + args).map(Self.quote).joined(separator: " ")
        guard let executable = which(tool) else {
            if !quiet { log(LogEntry(kind: .error, text: "$ \(display)\n\(tool): command not found")) }
            return .notFound(tool)
        }
        if !quiet { log(LogEntry(kind: .command, text: "$ \(display)")) }

        let result = await Self.execute(executable: executable, args: args, timeout: timeout, cwd: cwd)

        if !quiet {
            if !result.stdout.isEmpty { log(LogEntry(kind: .stdout, text: Self.truncate(result.stdout))) }
            if !result.stderr.isEmpty { log(LogEntry(kind: .stderr, text: Self.truncate(result.stderr))) }
            let status = result.timedOut
                ? "timed out after \(Int(timeout))s"
                : "exit \(result.exitCode) in \(String(format: "%.1f", result.duration))s"
            log(LogEntry(kind: result.succeeded ? .info : .error, text: "→ \(status)"))
        }
        return result
    }

    private static func execute(executable: String, args: [String], timeout: TimeInterval, cwd: URL?) async -> ShellResult {
        await withCheckedContinuation { (continuation: CheckedContinuation<ShellResult, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = args
                if let cwd { process.currentDirectoryURL = cwd }
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = pathVariable
                env["NO_COLOR"] = "1"
                env["TERM"] = "dumb"
                process.environment = env

                let outPipe = Pipe(), errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                process.standardInput = FileHandle.nullDevice

                let start = Date()
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: ShellResult(exitCode: -1, stdout: "", stderr: error.localizedDescription,
                                                               timedOut: false, duration: 0))
                    return
                }

                // Drain both pipes concurrently so a chatty process can't fill a buffer and hang.
                var outData = Data(), errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async { outData = outPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                group.enter()
                DispatchQueue.global().async { errData = errPipe.fileHandleForReading.readDataToEndOfFile(); group.leave() }

                let timedOutFlag = Flag()
                let killer = DispatchWorkItem {
                    guard process.isRunning else { return }
                    timedOutFlag.set()
                    process.terminate()
                    DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
                        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

                process.waitUntilExit()
                killer.cancel()
                // A grandchild can keep a pipe open; don't wait forever for EOF.
                if group.wait(timeout: .now() + 5) == .timedOut {
                    try? outPipe.fileHandleForReading.close()
                    try? errPipe.fileHandleForReading.close()
                }

                continuation.resume(returning: ShellResult(
                    exitCode: process.terminationStatus,
                    stdout: String(decoding: outData, as: UTF8.self),
                    stderr: String(decoding: errData, as: UTF8.self),
                    timedOut: timedOutFlag.isSet,
                    duration: Date().timeIntervalSince(start)))
            }
        }
    }

    static func quote(_ s: String) -> String {
        if s.isEmpty { return "''" }
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_./=:@,+%"))
        if s.unicodeScalars.allSatisfy({ safe.contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func truncate(_ s: String, limit: Int = 20_000) -> String {
        s.count > limit ? String(s.prefix(limit)) + "\n… (\(s.count - limit) more characters)" : s
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}
