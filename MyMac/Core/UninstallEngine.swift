import AppKit
import Foundation

/// What to remove: an app with its files, or the leftovers of an app that is already gone.
struct UninstallPlan: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let app: InstalledApp?
    let items: [Leftover]

    var size: Int64 { items.reduce(0) { $0 + ($1.size ?? 0) } }
    var systemItems: [Leftover] { items.filter(\.system) }
}

struct UninstallResult: Sendable {
    var title: String
    var dryRun: Bool
    var useTrash: Bool
    var removed: [Leftover] = []
    var failures: [CleanFailure] = []
    var freedBytes: Int64 { removed.reduce(0) { $0 + ($1.size ?? 0) } }
}

/// Removes an app and its files. Every path is validated against the leftover locations first; files the
/// user owns go to the Trash (or are deleted), system files are removed in one administrator-authorised step.
struct UninstallEngine: Sendable {
    let shell: ShellRunner
    let log: ShellRunner.LogSink
    let locations: [LeftoverLocation]

    private var validator: PathValidator {
        PathValidator(roots: locations.map { AllowedRoot($0.url, .descendantsOnly) }
            + AppUninstaller.appFolders.map { AllowedRoot($0, .descendantsOnly) })
    }

    func run(_ plan: UninstallPlan, useTrash: Bool, dryRun: Bool) async -> UninstallResult {
        var result = UninstallResult(title: plan.title, dryRun: dryRun, useTrash: useTrash)
        let verb = useTrash ? "Move to Trash" : "Delete permanently"
        info((dryRun ? "Dry run: uninstall " : "Uninstalling ") + plan.title
             + " (\(plan.items.count) items, \(ByteFormat.string(plan.size)), \(useTrash ? "to Trash" : "permanently"))")

        if let app = plan.app {
            if AppUninstaller.isProtectedApp(bundleID: app.bundleID, url: app.url) {
                fail(&result, plan.items, "macOS apps and My Mac can't be uninstalled here.")
                return result
            }
            let running = await MainActor.run {
                !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
            }
            if running && !dryRun {
                fail(&result, plan.items, "\(app.name) is running. Quit it first.")
                return result
            }
        }

        var adminItems: [(Leftover, URL)] = []
        var receipts: [Leftover] = []
        for item in plan.items {
            if item.match == .receipt {
                receipts.append(item)
                continue
            }
            let target: URL
            do {
                target = try validator.validate(item.url)
            } catch {
                logError("Refused \(item.url.path): \(error.localizedDescription)")
                result.failures.append(CleanFailure(itemName: display(item), message: UserMessage.from(error, action: "remove it").displayText))
                continue
            }
            if dryRun {
                info("[dry run] \(verb)\(item.system ? " (administrator)" : ""): \(target.path)")
                result.removed.append(item)
                continue
            }
            if item.system {
                adminItems.append((item, target))
                continue
            }
            if item.location == "Launch agents" { await bootOutUserAgent(target) }
            do {
                try await remove(target, useTrash: useTrash)
                info("\(useTrash ? "Moved to Trash" : "Deleted"): \(target.path)")
                result.removed.append(item)
            } catch {
                // Usually an app installed by a package and owned by root: retry with the administrator step.
                info("Needs administrator rights: \(target.path) (\(error.localizedDescription))")
                adminItems.append((item, target))
            }
        }

        if dryRun {
            for receipt in receipts {
                info("[dry run] Forget installer receipt (administrator): \(receipt.receiptID ?? "")")
                result.removed.append(receipt)
            }
            return result
        }
        if !adminItems.isEmpty || !receipts.isEmpty {
            await runAsAdministrator(adminItems, receipts: receipts, useTrash: useTrash, title: plan.title,
                                     result: &result)
        }
        info("Finished uninstalling \(plan.title): \(result.removed.count) removed, \(result.failures.count) failed")
        return result
    }

    // MARK: Steps

    private func remove(_ url: URL, useTrash: Bool) async throws {
        if useTrash {
            do {
                _ = try await NSWorkspace.shared.recycle([url])
            } catch {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
        } else {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Stops a login item before its plist goes, so it doesn't keep running until the next log-in.
    private func bootOutUserAgent(_ plist: URL) async {
        _ = await shell.run("launchctl", ["bootout", "gui/\(getuid())", plist.path], timeout: 15, quiet: true)
    }

    /// One macOS password prompt for everything outside the user's own folders.
    private func runAsAdministrator(_ items: [(Leftover, URL)], receipts: [Leftover], useTrash: Bool,
                                    title: String, result: inout UninstallResult) async {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        var lines: [String] = []
        for (index, (item, url)) in items.enumerated() {
            let path = ShellRunner.quote(url.path)
            if item.location == "Background services" {
                lines.append("/bin/launchctl bootout system \(path) >/dev/null 2>&1")
            } else if item.location.hasPrefix("Launch agents") {
                lines.append("/bin/launchctl bootout gui/\(getuid()) \(path) >/dev/null 2>&1")
            }
            let command: String
            if useTrash {
                // Keep the name, but never overwrite something already in the Trash.
                let stamp = Int(Date().timeIntervalSince1970)
                let ext = url.pathExtension.isEmpty ? "" : "." + url.pathExtension
                let base = url.deletingPathExtension().lastPathComponent
                let dest = trash.appendingPathComponent("\(base) \(stamp)-\(index)\(ext)")
                command = "/bin/mv -- \(path) \(ShellRunner.quote(dest.path))"
            } else {
                command = "/bin/rm -rf -- \(path)"
            }
            lines.append("\(command) && echo 'DONE:\(index)' || echo 'FAILED:\(index)'")
        }
        for (index, receipt) in receipts.enumerated() {
            guard let id = receipt.receiptID else { continue }
            lines.append("/usr/sbin/pkgutil --forget \(ShellRunner.quote(id)) >/dev/null 2>&1 "
                         + "&& echo 'DONE:r\(index)' || echo 'FAILED:r\(index)'")
        }
        let script = lines.joined(separator: "\n")
        let prompt = "My Mac needs your password to remove the system files of \(title)."
        let apple = "do shell script \"\(Self.appleScriptEscape(script))\" with administrator privileges "
            + "with prompt \"\(Self.appleScriptEscape(prompt))\""
        let output = await shell.run("osascript", ["-e", apple], timeout: 600)

        if !output.succeeded {
            let cancelled = output.stderr.contains("-128")
            let message = cancelled
                ? "Administrator password not given, so these were left in place."
                : UserMessage.failure("The administrator step didn't finish, so these were left in place.",
                                      detail: output.technicalDetail).displayText
            fail(&result, items.map(\.0) + receipts, message)
            return
        }
        let done = Set(output.stdout.split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("DONE:") }.map { String($0.dropFirst(5)) })
        for (index, (item, url)) in items.enumerated() {
            if done.contains("\(index)") {
                info("\(useTrash ? "Moved to Trash" : "Deleted") (administrator): \(url.path)")
                result.removed.append(item)
            } else {
                result.failures.append(CleanFailure(itemName: display(item), message: UserMessage.failure("Couldn't remove it. It may be in use or protected by macOS.", detail: url.path).displayText))
            }
        }
        for (index, receipt) in receipts.enumerated() {
            if done.contains("r\(index)") { result.removed.append(receipt) } else {
                result.failures.append(CleanFailure(itemName: display(receipt), message: "Couldn't remove the installer record."))
            }
        }
    }

    static func appleScriptEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    // MARK: Helpers

    private func display(_ item: Leftover) -> String {
        item.receiptID.map { "Receipt \($0)" } ?? AppSettings.abbreviate(item.url)
    }

    private func fail(_ result: inout UninstallResult, _ items: [Leftover], _ message: String) {
        logError(message)
        result.failures += items.map { CleanFailure(itemName: display($0), message: message) }
    }

    private func info(_ text: String) { log(LogEntry(kind: .info, text: text)) }
    private func logError(_ text: String) { log(LogEntry(kind: .error, text: text)) }
}
