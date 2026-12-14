import AppKit
import Foundation

protocol Cleaner: AnyObject, Sendable {
    var id: String { get }
    var name: String { get }
    /// SF Symbol name.
    var icon: String { get }
    var description: String { get }
    /// The highest risk of anything this cleaner can remove.
    var riskLevel: RiskLevel { get }
    var isImplemented: Bool { get }
    /// Shown above the items after a scan (e.g. "Docker isn't running").
    var notice: CleanerNotice? { get }

    func scan() async -> [CleanItem]
    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult
}

extension Cleaner {
    var isImplemented: Bool { true }
}

/// Thread-safe holder for a cleaner's latest notice.
final class NoticeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: CleanerNotice?
    var notice: CleanerNotice? {
        get { lock.lock(); defer { lock.unlock() }; return value }
        set { lock.lock(); value = newValue; lock.unlock() }
    }
}

/// Collects folders we couldn't read, to suggest granting Full Disk Access.
final class PermissionTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: Set<String> = []
    func record(_ url: URL) { lock.lock(); paths.insert(url.path); lock.unlock() }
    func reset() { lock.lock(); paths.removeAll(); lock.unlock() }
    var deniedPaths: [String] { lock.lock(); defer { lock.unlock() }; return paths.sorted() }
}

/// Shared services handed to every cleaner.
final class CleanerEnvironment: @unchecked Sendable {
    let shell: ShellRunner
    let log: ShellRunner.LogSink
    let settings: SettingsBox
    let permissions: PermissionTracker
    let home: URL

    init(shell: ShellRunner, log: @escaping ShellRunner.LogSink, settings: SettingsBox,
         permissions: PermissionTracker, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.shell = shell
        self.log = log
        self.settings = settings
        self.permissions = permissions
        self.home = home
    }

    func path(_ relative: String) -> URL { home.appendingPathComponent(relative) }

    func logInfo(_ text: String) { log(LogEntry(kind: .info, text: text)) }
    func logError(_ text: String) { log(LogEntry(kind: .error, text: text)) }

    func measure(_ url: URL, _ options: SizeCalculator.Options = .init()) -> DirectorySize {
        let permissions = self.permissions
        return SizeCalculator.size(of: url, options: options, onPermissionDenied: { permissions.record($0) })
    }

    // MARK: Deletion

    /// Validates and deletes one path. Returns the bytes freed (or that would be freed in a dry run).
    func delete(_ url: URL, validator: PathValidator, requiredName: String? = nil,
                knownSize: Int64? = nil, dryRun: Bool) async throws -> Int64 {
        let target: URL
        do {
            target = try validator.validate(url, requiredName: requiredName)
        } catch {
            logError("Refused to delete \(url.path): \(error.localizedDescription)")
            throw CleanerError.pathRejected(error.localizedDescription)
        }
        let size = knownSize ?? measure(target).bytes
        let useTrash = CleanOptions.useTrash ?? settings.snapshot.useTrash
        let verb = useTrash ? "Move to Trash" : "Delete permanently"

        if dryRun {
            logInfo("[dry run] \(verb): \(target.path) (\(ByteFormat.string(size)))")
            return size
        }

        if useTrash {
            do {
                _ = try await NSWorkspace.shared.recycle([target])
            } catch {
                // Some volumes have no Trash; fall back to FileManager's own trash API before giving up.
                try FileManager.default.trashItem(at: target, resultingItemURL: nil)
            }
        } else {
            try FileManager.default.removeItem(at: target)
        }
        logInfo("\(useTrash ? "Moved to Trash" : "Deleted"): \(target.path) (\(ByteFormat.string(size)))")
        return size
    }

    /// Runs the standard actions (`.delete` / `.shell`) for a set of items.
    func perform(_ items: [CleanItem], validator: PathValidator, requiredName: String? = nil,
                 dryRun: Bool) async -> CleanResult {
        var result = CleanResult(dryRun: dryRun)
        for item in items where item.isCleanable {
            do {
                let freed: Int64
                switch item.action {
                case .delete(let url):
                    freed = try await delete(url, validator: validator, requiredName: requiredName,
                                             knownSize: item.size, dryRun: dryRun)
                case .deletePaths(let urls):
                    // Validate all first, so a refused path stops the whole group before anything is removed.
                    for url in urls { _ = try validator.validate(url, requiredName: nil) }
                    var sum: Int64 = 0
                    for url in urls { sum += try await delete(url, validator: validator, dryRun: dryRun) }
                    freed = sum
                case let .shell(tool, args, fallback, measureURL):
                    freed = try await runShell(item: item, tool: tool, args: args, fallback: fallback,
                                               measureURL: measureURL, validator: validator, dryRun: dryRun)
                }
                result.freedBytes += freed
                result.cleaned.append(item)
            } catch {
                result.failures.append(CleanFailure(itemName: item.name, message: UserMessage.from(error, action: "clean this up").displayText))
            }
        }
        return result
    }

    private func runShell(item: CleanItem, tool: String, args: [String], fallback: URL?, measureURL: URL?,
                          validator: PathValidator, dryRun: Bool) async throws -> Int64 {
        let command = ([tool] + args).map(ShellRunner.quote).joined(separator: " ")
        if shell.which(tool) == nil {
            guard let fallback else { throw CleanerError.toolFailed(ToolCatalog.missingMessage(tool)) }
            logInfo("\(tool) isn't installed; deleting \(fallback.path) instead")
            return try await delete(fallback, validator: validator, knownSize: item.size, dryRun: dryRun)
        }
        if dryRun {
            logInfo("[dry run] Would run: \(command) (≈ \(ByteFormat.string(item.size)))")
            return item.size
        }
        let result = await shell.run(tool, args, timeout: 600)
        guard result.succeeded else {
            var message = result.failureMessage("clean this up", tool: tool)
            message.detail = "$ \(command)\n" + (message.detail ?? "")
            throw CleanerError.failed(message)
        }
        if let measureURL {
            let after = SizeCalculator.exists(measureURL) ? measure(measureURL).bytes : 0
            return max(0, item.size - after)
        }
        return item.size
    }
}

/// Per-clean choices made in the confirmation sheet, carried down to `delete` for the duration of one clean.
enum CleanOptions {
    /// Trash (true) or permanent (false) for this clean; nil falls back to the Settings default.
    @TaskLocal static var useTrash: Bool?
}
