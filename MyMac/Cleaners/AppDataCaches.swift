import AppKit
import Foundation

/// Cache folders that apps keep inside ~/Library/Application Support, next to their real data.
/// Only folders with well-known cache names are offered; settings, logins and databases never are.
extension SystemDataCleaner {
    /// Folders Chromium and Electron apps (VS Code, Claude, Slack, Figma, Postman…) rebuild on their own.
    static let chromiumCacheNames: Set<String> = [
        "Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache",
        "GrShaderCache", "ShaderCache",
    ]
    /// Inside a Chromium profile's "Service Worker" folder.
    static let serviceWorkerCacheNames = ["CacheStorage", "ScriptCache"]
    /// VS Code and its forks also keep downloaded extensions and compiled code at the top level.
    static let vscodeFamily: Set<String> = ["Code", "Code - Insiders", "Cursor", "Windsurf", "VSCodium"]
    static let vscodeCacheNames = ["CachedData", "CachedExtensionVSIXs", "CachedProfilesData"]
    /// Other apps' known cache folders, relative to their Application Support folder.
    static let knownAppDataCaches: [String: [String]] = [
        "Spotify": ["PersistentCache"],
        "Google": ["GoogleUpdater/crx_cache"],
    ]
    /// Every folder name an app-data item may delete. Checked again right before deleting.
    static var appDataCacheLeafNames: Set<String> {
        chromiumCacheNames.union(serviceWorkerCacheNames).union(vscodeCacheNames)
            .union(knownAppDataCaches.values.flatMap { $0.map { ($0 as NSString).lastPathComponent } })
    }
    /// Never looked inside: big, and never caches.
    static let appDataSkipDescending: Set<String> = [
        "vm_bundles", "node_modules", "IndexedDB", "Local Storage", "Session Storage", "User", "extensions",
        "workspaceStorage", "globalStorage", "blob_storage", "databases", "MobileSync",
    ]
    static let appDataBundleIDs: [String: String] = [
        "Code": "com.microsoft.VSCode", "Code - Insiders": "com.microsoft.VSCodeInsiders",
        "Cursor": "com.todesktop.230313mzl4w4u92", "Windsurf": "com.exafunction.windsurf",
        "Claude": "com.anthropic.claudefordesktop", "Spotify": "com.spotify.client", "Figma": "com.figma.Desktop",
        "Postman": "com.postmanlabs.mac", "Slack": "com.tinyspeck.slackmacgap", "discord": "com.hnc.Discord",
        "Google": "com.google.Chrome", "Microsoft Teams": "com.microsoft.teams2", "Notion": "notion.id",
        "obsidian": "md.obsidian", "pgAdmin 4": "org.pgadmin.pgadmin4",
        "beekeeper-studio": "io.beekeeperstudio.desktop", "MongoDB Compass": "com.mongodb.compass",
    ]

    /// The cache folders inside one app's Application Support folder.
    static func appDataCacheFolders(in appFolder: URL) -> [URL] {
        let fm = FileManager.default
        func isDir(_ url: URL) -> Bool {
            var dir: ObjCBool = false
            // No symlinks: a cache folder must really live here.
            guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true else { return false }
            return fm.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
        }
        var found: [URL] = []
        let name = appFolder.lastPathComponent
        if vscodeFamily.contains(name) {
            found += vscodeCacheNames.map { appFolder.appendingPathComponent($0) }.filter(isDir)
        }
        found += (knownAppDataCaches[name] ?? []).map { appFolder.appendingPathComponent($0) }.filter(isDir)

        // Look for Chromium profiles: the app folder itself, Partitions/<name>, DesktopProfile/v38, Chrome/Default…
        var queue: [(URL, Int)] = [(appFolder, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 400 {
            let (dir, depth) = queue.removeFirst()
            visited += 1
            // Rebuild child URLs from `dir` so every result keeps the caller's spelling of the path.
            let children = AndroidCleaner.directories(in: dir)
                .map { dir.appendingPathComponent($0.lastPathComponent, isDirectory: true) }.filter(isDir)
            let caches = children.filter { chromiumCacheNames.contains($0.lastPathComponent) }
            // Two or more cache folders side by side mark a Chromium profile; one "Cache" alone could be anything.
            if caches.count >= 2 {
                found += caches
                let worker = dir.appendingPathComponent("Service Worker")
                found += serviceWorkerCacheNames.map { worker.appendingPathComponent($0) }.filter(isDir)
            }
            guard depth < 3 else { continue }
            for child in children where !chromiumCacheNames.contains(child.lastPathComponent)
                && !appDataSkipDescending.contains(child.lastPathComponent) {
                queue.append((child, depth + 1))
            }
        }
        var seen = Set<String>()
        return found.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// True only for a known cache folder inside a third-party app's Application Support folder.
    static func isAppDataCachePath(_ url: URL, appSupport: URL) -> Bool {
        let root = appSupport.standardizedFileURL.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count >= root.count + 2, Array(parts.prefix(root.count)) == root,
              !parts.contains("..") else { return false }
        let top = parts[root.count]
        return !isAppleOwned(top) && top != "MobileSync" && appDataCacheLeafNames.contains(parts.last ?? "")
    }

    func scanAppDataCaches(runningIDs: Set<String>, runningNames: Set<String>) async -> [CleanItem] {
        let apps = AndroidCleaner.directories(in: appSupport).filter {
            let name = $0.lastPathComponent
            return !Self.isAppleOwned(name) && name != "MobileSync" && !Self.appDataSkipDescending.contains(name)
        }
        let env = self.env
        let cleanerID = id
        let found = await Parallel.compactMap(apps) { app -> (URL, [URL], DirectorySize)? in
            let folders = Self.appDataCacheFolders(in: app)
            guard !folders.isEmpty else { return nil }
            var total = DirectorySize()
            for folder in folders {
                let s = env.measure(folder, .init(trackModificationDates: true))
                total.bytes += s.bytes
                total.latestModification = [total.latestModification, s.latestModification].compactMap { $0 }.max()
            }
            return total.bytes > 0 ? (app, folders, total) : nil
        }

        var items: [CleanItem] = []
        var small: [(URL, [URL], DirectorySize)] = []
        for entry in found {
            let (app, folders, size) = entry
            if size.bytes < Self.minimumItemSize { small.append(entry); continue }
            let folderName = app.lastPathComponent
            let bundleID = Self.appDataBundleIDs[folderName] ?? (folderName.contains(".") ? folderName : nil)
            let display = Self.displayName(bundleID: bundleID) ?? folderName
            let running = bundleID.map(runningIDs.contains) == true
                || runningNames.contains(folderName.lowercased()) || runningNames.contains(display.lowercased())
            let relative = folders.map { $0.path.replacingOccurrences(of: app.path + "/", with: "") }
            var item = CleanItem(
                id: "sysdata.appdata:" + app.path, cleanerID: cleanerID, name: "\(display) cache (app data)",
                detail: AppSettings.abbreviate(app) + " · \(folders.count) folder\(folders.count == 1 ? "" : "s")",
                size: size.bytes, lastModified: size.latestModification, risk: .safe, action: .deletePaths(folders))
            item.note = "Only cache folders: " + relative.prefix(5).joined(separator: ", ")
                + (relative.count > 5 ? "…" : "") + ". Settings and logins stay."
            if running {
                item.risk = .caution
                item.note = "\(display) is running. Quit it before removing its cache."
            }
            item.preselected = item.risk == .safe
            items.append(item)
        }
        if !small.isEmpty {
            var item = CleanItem(
                id: "sysdata.appdata.small", cleanerID: cleanerID, name: "\(small.count) small app-data caches",
                detail: "Under \(ByteFormat.string(Self.minimumItemSize)) each in ~/Library/Application Support",
                size: small.reduce(0) { $0 + $1.2.bytes },
                lastModified: small.compactMap(\.2.latestModification).max(), risk: .safe,
                action: .deletePaths(small.flatMap(\.1)), preselected: false)
            item.note = small.map(\.0.lastPathComponent).sorted().prefix(6).joined(separator: ", ")
                + (small.count > 6 ? "…" : "")
            items.append(item)
        }
        return items.sorted { $0.size > $1.size }
    }

    static func displayName(bundleID: String?) -> String? {
        guard let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
