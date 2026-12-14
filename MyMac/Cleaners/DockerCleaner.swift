import Foundation

/// Docker images, containers, volumes and build cache, through the docker CLI.
final class DockerCleaner: Cleaner, @unchecked Sendable {
    let id = "docker"
    let name = "Docker"
    let icon = "shippingbox"
    let description = "Unused images, stopped containers, unused volumes and build cache. "
        + "Docker Desktop's disk image doesn't shrink right away after cleaning."
    let riskLevel = RiskLevel.danger

    private let env: CleanerEnvironment
    private let noticeBox = NoticeBox()
    var notice: CleanerNotice? { noticeBox.notice }

    /// When the last scan ran; prune commands are limited to things older than this.
    private var scanDate = Date()

    init(env: CleanerEnvironment) { self.env = env }

    // Item id prefixes; the clean step reads them back.
    private enum Prefix {
        static let image = "docker.image:", container = "docker.container:", volume = "docker.volume:"
        static let buildCache = "docker.buildcache", summary = "docker.summary:"
    }

    func scan() async -> [CleanItem] {
        noticeBox.notice = nil
        guard env.shell.which("docker") != nil else {
            noticeBox.notice = CleanerNotice(kind: .info, title: "Docker isn't installed",
                message: AppEnvironment.isDeveloperBuild
                    ? "No docker command was found in " + ShellRunner.searchPaths.joined(separator: ", ") + "."
                    : "Install Docker Desktop or OrbStack to clean up Docker images and build cache.")
            return []
        }
        let info = await env.shell.run("docker", ["info", "--format", "{{.ServerVersion}}"], timeout: 20)
        guard info.succeeded else {
            let daemonDown = info.timedOut || (info.stderr + info.stdout).localizedCaseInsensitiveContains("connect")
            noticeBox.notice = CleanerNotice(kind: .warning,
                title: daemonDown ? "Docker isn't running" : "Docker didn't respond",
                message: daemonDown
                    ? "Start Docker Desktop (or OrbStack / Colima), wait until it's ready, then press Rescan."
                    : UserMessage.failure("Docker is installed but didn't answer. Restart Docker and press Rescan.",
                                          detail: info.technicalDetail).displayText)
            return []
        }

        scanDate = Date()
        let df = await env.shell.run("docker", ["system", "df", "-v", "--format", "{{json .}}"], timeout: 120)
        if df.succeeded, let usage = try? DockerParser.parseVerboseJSON(df.stdout) {
            return items(from: usage)
        }

        // Older CLIs: fall back to the text summary and offer the prune commands.
        let table = await env.shell.run("docker", ["system", "df"], timeout: 60)
        guard table.succeeded, let rows = try? DockerParser.parseSummaryTable(table.stdout) else {
            noticeBox.notice = CleanerNotice(kind: .error, title: "Couldn't read Docker disk usage",
                                             message: AppEnvironment.isDeveloperBuild ? "See the Log for the docker output." : "Press Rescan to try again.")
            return []
        }
        noticeBox.notice = CleanerNotice(kind: .info, title: "Showing totals only",
            message: "This Docker version doesn't report per-item details, so whole categories are pruned.")
        return summaryItems(from: rows)
    }

    func items(from usage: DockerDiskUsage) -> [CleanItem] {
        var result: [CleanItem] = []

        for image in usage.images {
            let inUse = image.containers > 0
            var item = CleanItem(
                id: Prefix.image + image.id, cleanerID: id, name: image.displayName,
                detail: "Image · \(image.shortID)" + (image.sharedSize > 0 ? " · \(ByteFormat.string(image.sharedSize)) shared with other images" : ""),
                size: image.uniqueSize, lastModified: image.createdAt,
                risk: image.isDangling ? .safe : .caution,
                action: .shell(tool: "docker", args: ["rmi", image.id], fallbackDelete: nil, measure: nil))
            item.sizeIsApproximate = image.sharedSize > 0
            if inUse {
                let reason = "Used by \(image.containers) container\(image.containers == 1 ? "" : "s")"
                item.safety = .unsafe(reason)
                item.blockedReason = reason + ". Remove the container first."
            } else {
                item.safety = .safe(image.isDangling ? "Untagged, not used" : "Not used by any container; can be pulled again")
                item.preselected = image.isDangling
            }
            result.append(item)
        }

        for container in usage.containers {
            var item = CleanItem(
                id: Prefix.container + container.id, cleanerID: id,
                name: container.name.isEmpty ? String(container.id.prefix(12)) : container.name,
                detail: "Container · \(container.image) · \(container.status)",
                size: container.size, lastModified: container.createdAt, risk: .safe,
                action: .shell(tool: "docker", args: ["rm", container.id], fallbackDelete: nil, measure: nil))
            if container.isRunning {
                item.safety = .unsafe("Running")
                item.blockedReason = "The container is running."
                item.risk = .danger
            } else {
                item.safety = .safe("Stopped; its writable layer is discarded")
                item.preselected = true
            }
            result.append(item)
        }

        for volume in usage.volumes {
            var item = CleanItem(
                id: Prefix.volume + volume.name, cleanerID: id,
                name: volume.isAnonymous ? "Anonymous volume \(volume.name.prefix(12))" : volume.name,
                detail: "Volume" + (volume.links > 0 ? " · mounted by \(volume.links) container(s)" : " · not used"),
                size: volume.size, lastModified: nil, risk: .danger,
                action: .shell(tool: "docker", args: ["volume", "rm", volume.name], fallbackDelete: nil, measure: nil))
            if volume.links > 0 {
                item.safety = .unsafe("In use by \(volume.links) container(s)")
                item.blockedReason = "The volume is mounted by a container."
            } else {
                item.safety = .unsafe("Not used, but may hold data such as a database")
                item.note = "Volume data can't be recovered once removed."
            }
            result.append(item)
        }

        let cacheBytes = usage.buildCacheReclaimable
        if cacheBytes > 0 {
            var item = CleanItem(
                id: Prefix.buildCache, cleanerID: id, name: "Build cache",
                detail: "\(usage.buildCache.filter { !$0.inUse }.count) cache records not in use",
                size: cacheBytes, lastModified: usage.buildCache.compactMap(\.lastUsed).max(), risk: .safe,
                action: .shell(tool: "docker", args: ["builder", "prune", "-a", "-f"], fallbackDelete: nil, measure: nil))
            item.safety = .safe("Rebuilt automatically on the next build")
            item.preselected = true
            result.append(item)
        }
        return result
    }

    func summaryItems(from rows: [DockerDiskUsage.SummaryRow]) -> [CleanItem] {
        rows.compactMap { row in
            guard row.reclaimable > 0 else { return nil }
            let type = row.type.lowercased()
            let (args, risk): ([String], RiskLevel) =
                type.hasPrefix("image") ? (["image", "prune", "-a", "-f"], .caution)
                : type.hasPrefix("container") ? (["container", "prune", "-f"], .safe)
                : type.contains("volume") ? (["volume", "prune", "-f"], .danger)
                : type.contains("build") ? (["builder", "prune", "-a", "-f"], .safe)
                : ([], .caution)
            guard !args.isEmpty else { return nil }
            var item = CleanItem(id: Prefix.summary + row.type, cleanerID: id, name: "Unused \(row.type.lowercased())",
                                 detail: "\(row.total - row.active) of \(row.total) not in use",
                                 size: row.reclaimable, lastModified: nil, risk: risk,
                                 action: .shell(tool: "docker", args: args, fallbackDelete: nil, measure: nil))
            item.safety = risk == .danger ? .unsafe("May hold data") : .safe("Not in use")
            return item
        }
    }

    func clean(items: [CleanItem], dryRun: Bool) async throws -> CleanResult {
        let validator = PathValidator(roots: []) // Docker never deletes files directly.
        let selected = items.filter(\.isCleanable)
        var result = CleanResult(dryRun: dryRun)

        // If every unused image (or every stopped container) is selected, one prune is faster than many rmi
        // calls. `until` keeps anything created after the scan out of it.
        let all = await currentCleanableIDs()
        var remaining = selected
        for (prefix, pruneArgs, label) in [
            (Prefix.image, ["image", "prune", "-a", "-f"], "unused images"),
            (Prefix.container, ["container", "prune", "-f"], "stopped containers"),
        ] {
            let chosen = Set(selected.filter { $0.id.hasPrefix(prefix) }.map(\.id))
            let available = all.filter { $0.hasPrefix(prefix) }
            guard chosen.count > 1, !available.isEmpty, available.isSubset(of: chosen) else { continue }
            let group = selected.filter { chosen.contains($0.id) }
            let size = group.reduce(Int64(0)) { $0 + $1.size }
            let pruneItem = CleanItem(
                id: prefix + "prune", cleanerID: id, name: "All \(label)", detail: "", size: size,
                lastModified: nil, risk: .caution,
                action: .shell(tool: "docker", args: pruneArgs + ["--filter", "until=\(Self.untilStamp(scanDate))"],
                               fallbackDelete: nil, measure: nil))
            let r = await env.perform([pruneItem], validator: validator, dryRun: dryRun)
            if r.failures.isEmpty { result.freedBytes += r.freedBytes; result.cleaned += group }
            else { result.failures += r.failures }
            remaining.removeAll { chosen.contains($0.id) }
        }

        // Containers before images, so freshly freed images can go too. Volumes are always removed one by one.
        let order = [Prefix.container, Prefix.image, Prefix.volume, Prefix.buildCache, Prefix.summary]
        remaining.sort { a, b in
            (order.firstIndex { a.id.hasPrefix($0) } ?? 9) < (order.firstIndex { b.id.hasPrefix($0) } ?? 9)
        }
        result.merge(await env.perform(remaining, validator: validator, dryRun: dryRun))
        if !dryRun, result.freedBytes > 0 {
            env.logInfo("Docker Desktop's disk image (Docker.raw) may not shrink right away; it gives space back over time.")
        }
        return result
    }

    /// IDs of cleanable items as Docker sees them right now, so a prune never removes more than was selected.
    private func currentCleanableIDs() async -> Set<String> {
        let df = await env.shell.run("docker", ["system", "df", "-v", "--format", "{{json .}}"], timeout: 120, quiet: true)
        guard df.succeeded, let usage = try? DockerParser.parseVerboseJSON(df.stdout) else { return [] }
        return Set(items(from: usage).filter(\.isCleanable).map(\.id))
    }

    private static func untilStamp(_ date: Date) -> String {
        String(Int(date.timeIntervalSince1970))
    }
}
