import AppKit
import Foundation
import Security

/// An app in /Applications or ~/Applications that can be uninstalled.
struct InstalledApp: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleID: String
    let version: String?
    /// Code-signing team, used to find the developer's shared group containers.
    let teamID: String?
    /// Lower-cased names this app's folders may use ("spotify", "code"…).
    let nameKeys: [String]
    let isAppStore: Bool
    var bundleSize: Int64 = 0
    var lastUsed: Date?
}

/// One file or folder that belongs to an app (or to an app that is already gone).
struct Leftover: Identifiable, Hashable, Sendable {
    enum Match: String, Sendable {
        case bundle       // the .app itself
        case bundleID     // named after the bundle ID: certain
        case name         // named after the app: very likely
        case developer    // the developer's group container
        case receipt      // installer receipt (pkgutil)
        case orphan       // bundle-ID-shaped, but no installed app uses it
    }

    var id: String { receiptID.map { "receipt:" + $0 } ?? url.path }
    let url: URL
    let location: String
    let match: Match
    /// In /Library (or the receipt database): needs the administrator password.
    let system: Bool
    var receiptID: String?
    /// nil when macOS doesn't let apps measure it (app containers) or for receipts.
    var size: Int64?
    var risk: RiskLevel = .safe
    var note: String?

    var preselected: Bool { risk != .caution }
}

/// Leftovers of an app that was already deleted, grouped by its bundle ID.
struct OrphanGroup: Identifiable, Hashable, Sendable {
    var id: String { key }
    let key: String
    var leftovers: [Leftover]
    var size: Int64 { leftovers.reduce(0) { $0 + ($1.size ?? 0) } }
}

/// A folder where apps keep files named after themselves.
struct LeftoverLocation: Hashable, Sendable {
    let url: URL
    let label: String
    let system: Bool
    /// App containers: macOS asks the user before another app reads them, so they aren't measured.
    var protected = false
}

/// Names of every entry in every leftover location, read once per scan.
struct LeftoverIndex: Sendable {
    var entries: [(location: LeftoverLocation, names: [String])] = []
    /// Contents of vendor folders ("Google" → ["Chrome", "DriveFS"…]), keyed by the folder's path.
    var vendorChildren: [String: [String]] = [:]
}

enum AppUninstaller {
    // MARK: Locations

    static func locations(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [LeftoverLocation] {
        let lib = home.appendingPathComponent("Library")
        func user(_ path: String, _ label: String? = nil, protected: Bool = false) -> LeftoverLocation {
            LeftoverLocation(url: lib.appendingPathComponent(path), label: label ?? path, system: false,
                             protected: protected)
        }
        func system(_ path: String, _ label: String) -> LeftoverLocation {
            LeftoverLocation(url: URL(fileURLWithPath: "/Library").appendingPathComponent(path), label: label,
                             system: true)
        }
        return [
            user("Application Support"), user("Caches"), user("Preferences"),
            user("Preferences/ByHost", "Preferences (this Mac)"), user("Saved Application State"),
            user("Containers", protected: true), user("Group Containers", protected: true),
            user("HTTPStorages"), user("WebKit"), user("Cookies"), user("Logs"),
            user("Logs/DiagnosticReports", "Crash reports"), user("LaunchAgents", "Launch agents"),
            user("Application Scripts"),
            system("Application Support", "Application Support (all users)"),
            system("Caches", "Caches (all users)"), system("Preferences", "Preferences (all users)"),
            system("Logs", "Logs (all users)"), system("LaunchAgents", "Launch agents (all users)"),
            system("LaunchDaemons", "Background services"), system("PrivilegedHelperTools", "Privileged helpers"),
        ]
    }

    static func buildIndex(_ locations: [LeftoverLocation]) -> LeftoverIndex {
        var index = LeftoverIndex()
        for location in locations {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: location.url.path)) ?? []
            let visible = names.filter { !$0.hasPrefix(".") }
            index.entries.append((location, visible))
            // Vendors keep one folder per product: Google/Chrome, JetBrains/WebStorm2025.2, BraveSoftware/Brave-Browser.
            guard !location.protected else { continue }
            for name in visible where !name.contains(".") && !SystemDataCleaner.isAppleOwned(name) {
                let path = location.url.appendingPathComponent(name).path
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
                      let children = try? FileManager.default.contentsOfDirectory(atPath: path) else { continue }
                index.vendorChildren[path] = children.filter { !$0.hasPrefix(".") }
            }
        }
        return index
    }

    // MARK: Apps

    static let appFolders: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]

    /// .app bundles up to two folders deep (e.g. /Applications/Utilities/X.app), never inside another app.
    static func findAppBundles(in folders: [URL] = appFolders) -> [URL] {
        var result: [URL] = []
        func walk(_ dir: URL, depth: Int) {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles])) ?? []
            for child in children {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isSymbolicLink != true, values?.isDirectory == true else { continue }
                if child.pathExtension == "app" {
                    result.append(child)
                } else if depth < 2 {
                    walk(child, depth: depth + 1)
                }
            }
        }
        folders.forEach { walk($0, depth: 1) }
        return result
    }

    /// Words too common to identify an app by.
    static let genericNames: Set<String> = [
        "app", "application", "applications", "helper", "electron", "updater", "update", "data", "cache", "caches",
        "logs", "log", "support", "settings", "config", "default", "main", "desktop", "agent", "service", "launcher",
        "setup", "installer", "uninstaller", "tool", "tools", "client", "server", "plugin", "plugins", "user",
    ]

    static func readApp(_ url: URL) -> InstalledApp? {
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return nil }
        if isProtectedApp(bundleID: bundleID, url: url) { return nil }
        let info = bundle.infoDictionary ?? [:]
        let fileName = url.deletingPathExtension().lastPathComponent
        let display = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? fileName
        let candidates = [fileName, display, info["CFBundleName"] as? String, info["CFBundleExecutable"] as? String]
        var keys: [String] = []
        for case let key? in candidates.map({ $0?.lowercased() }) where key.count >= 3
            && !genericNames.contains(key) && !keys.contains(key) {
            keys.append(key)
        }
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String)
        let receipt = url.appendingPathComponent("Contents/_MASReceipt/receipt")
        return InstalledApp(url: url, name: fileName, bundleID: bundleID, version: version,
                            teamID: teamIdentifier(of: url), nameKeys: keys,
                            isAppStore: FileManager.default.fileExists(atPath: receipt.path),
                            lastUsed: lastUsedDate(url))
    }

    /// macOS apps, apps inside /System, and My Mac itself are never offered.
    static func isProtectedApp(bundleID: String, url: URL) -> Bool {
        bundleID.lowercased().hasPrefix("com.apple.") || url.path.hasPrefix("/System/")
            || bundleID == Bundle.main.bundleIdentifier
    }

    static func teamIdentifier(of url: URL) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess, let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    static func lastUsedDate(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    // MARK: Matching

    /// "com.foo.App.plist" → "com.foo.App"; "com.foo.App.0A1B…-UUID.plist" (ByHost) → "com.foo.App".
    static func baseName(of entry: String) -> String {
        var base = entry
        for ext in [".plist", ".savedState", ".binarycookies", ".lockfile"] where base.hasSuffix(ext) {
            base = String(base.dropLast(ext.count))
            break
        }
        // ByHost preferences end with the hardware UUID (or a 12-digit hex id).
        if let dot = base.lastIndex(of: ".") {
            let last = base[base.index(after: dot)...]
            let hex = CharacterSet(charactersIn: "0123456789abcdefABCDEF-")
            let isUUID = last.count == 36 && last.unicodeScalars.allSatisfy(hex.contains)
            let isHostID = last.count == 12 && last.unicodeScalars.allSatisfy(hex.contains)
            if isUUID || isHostID { base = String(base[..<dot]) }
        }
        return base
    }

    /// How `entry` (a name in a leftover location) belongs to `app`, if it does.
    static func match(entry: String, location: String, app: InstalledApp) -> Leftover.Match? {
        let base = baseName(of: entry).lowercased()
        let id = app.bundleID.lowercased()
        for prefix in ["", "group."] {
            let full = prefix + id
            if base == full || base.hasPrefix(full + ".") { return .bundleID }
        }
        // Sandboxed helpers and extensions use "TEAMID.com.foo.App".
        if let team = app.teamID?.lowercased(), base.hasPrefix(team + "." + id) { return .bundleID }
        if location == "Group Containers", let team = app.teamID?.lowercased(), base.hasPrefix(team + ".") {
            return .developer
        }
        if location == "Crash reports" {
            let name = entry.lowercased()
            return app.nameKeys.contains { key in ["-", "_", "."].contains { name.hasPrefix(key + $0) } }
                ? .name : nil
        }
        return app.nameKeys.contains(base) ? .name : nil
    }

    /// Lower-cased vendor and product names: "Google Chrome" / com.google.Chrome → (["google"], ["chrome"]).
    static func vendorAndProductKeys(_ app: InstalledApp) -> (vendors: [String], products: [String]) {
        let idParts = app.bundleID.lowercased().split(separator: ".").map(String.init)
        var vendors: [String] = idParts.count >= 3 ? [idParts[1]] : []
        var products: [String] = idParts.count >= 3 ? [idParts.last!] : []
        let words = app.name.lowercased().split(separator: " ").map(String.init)
        if words.count >= 2 {
            vendors.append(words[0])
            products.append(words.dropFirst().joined(separator: " "))
            products.append(words.dropFirst().joined())
        }
        products += app.nameKeys + [words.joined(separator: "-"), words.joined()]
        func clean(_ keys: [String]) -> [String] {
            var seen = Set<String>()
            return keys.filter { $0.count >= 3 && !genericNames.contains($0) && seen.insert($0).inserted }
        }
        return (clean(vendors), clean(products))
    }

    /// Whether `vendor/child` (e.g. "Google/Chrome", "JetBrains/WebStorm2025.2") belongs to `app`.
    static func matchesVendorFolder(vendor: String, child: String, app: InstalledApp) -> Bool {
        let (vendors, products) = vendorAndProductKeys(app)
        let v = vendor.lowercased()
        guard vendors.contains(where: { v == $0 || ($0.count >= 4 && v.hasPrefix($0)) }) else { return false }
        let c = child.lowercased()
        return products.contains { product in
            if c == product { return true }
            // Versioned folders: WebStorm2025.2, PyCharmCE2024.3.
            guard c.hasPrefix(product) else { return false }
            let rest = c.dropFirst(product.count)
            return !rest.isEmpty && rest.allSatisfy { $0.isNumber || $0 == "." }
        }
    }

    /// Everything on disk that belongs to `app`. Conflicts with other installed apps are resolved here:
    /// an entry that better matches another app (a longer bundle ID, or the same name) is left out.
    static func leftovers(for app: InstalledApp, in index: LeftoverIndex, allApps: [InstalledApp],
                          receipts: [String]) -> [Leftover] {
        let others = allApps.filter { $0.bundleID != app.bundleID }
        let sameTeam = others.filter { $0.teamID != nil && $0.teamID == app.teamID }
        var found: [Leftover] = [
            Leftover(url: app.url, location: "Application", match: .bundle,
                     system: !FileManager.default.isWritableFile(atPath: app.url.deletingLastPathComponent().path),
                     size: app.bundleSize),
        ]
        for (location, names) in index.entries {
            for entry in names {
                if SystemDataCleaner.isAppleOwned(entry) { continue }
                guard let match = match(entry: entry, location: location.label, app: app) else { continue }
                // A longer bundle ID of another installed app wins (com.foo.App vs com.foo.App.Pro).
                if others.contains(where: { other in
                    other.bundleID.count > app.bundleID.count
                        && self.match(entry: entry, location: location.label, app: other) == .bundleID }) { continue }
                if match == .name, others.contains(where: { other in
                    self.match(entry: entry, location: location.label, app: other) != nil }) { continue }
                // A developer container named after another installed app (EQHX….group.com.google.drivefs) is that app's.
                if match == .developer, others.contains(where: { entry.lowercased().contains($0.bundleID.lowercased()) }) {
                    continue
                }
                var item = Leftover(url: location.url.appendingPathComponent(entry), location: location.label,
                                    match: match, system: location.system)
                if match == .developer {
                    // Shared by everything the developer makes (Office, sign-in brokers…), even apps not in /Applications.
                    item.risk = .caution
                    item.note = sameTeam.isEmpty
                        ? "Shared container of this developer's apps. Leave it if you use their other apps."
                        : "Shared with: " + sameTeam.map(\.name).sorted().joined(separator: ", ")
                }
                if location.protected { item.note = item.note ?? "macOS protects app containers, so the size isn't measured." }
                found.append(item)
            }
        }
        for (location, names) in index.entries {
            for vendor in names {
                let vendorURL = location.url.appendingPathComponent(vendor)
                for child in index.vendorChildren[vendorURL.path] ?? []
                where matchesVendorFolder(vendor: vendor, child: child, app: app) {
                    // Another installed app with the same claim (two Google apps named "Drive"?) wins nothing: skip.
                    if others.contains(where: { matchesVendorFolder(vendor: vendor, child: child, app: $0) }) { continue }
                    found.append(Leftover(url: vendorURL.appendingPathComponent(child), location: location.label,
                                          match: .name, system: location.system))
                }
            }
        }
        let id = app.bundleID.lowercased()
        for receipt in receipts where receipt.lowercased() == id || receipt.lowercased().hasPrefix(id + ".") {
            found.append(Leftover(url: URL(fileURLWithPath: "/var/db/receipts/\(receipt).plist"),
                                  location: "Installer receipts", match: .receipt, system: true, receiptID: receipt))
        }
        return found
    }

    /// Bundle-ID-shaped leftovers that no installed app uses: apps already deleted in the Finder.
    static func orphans(in index: LeftoverIndex, apps: [InstalledApp],
                        isInstalled: (String) -> Bool) -> [OrphanGroup] {
        let installed = apps.map { $0.bundleID.lowercased() }
        func belongsToInstalled(_ id: String) -> Bool {
            installed.contains { id == $0 || id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }
        }
        var candidates: [(key: String, location: LeftoverLocation, entry: String)] = []
        for (location, names) in index.entries
        where location.label != "Crash reports" && location.label != "Group Containers" {
            for entry in names {
                var key = baseName(of: entry)
                if key.lowercased().hasPrefix("group.") { key = String(key.dropFirst(6)) }
                guard looksLikeBundleID(key), !SystemDataCleaner.isAppleOwned(key),
                      !belongsToInstalled(key.lowercased()) else { continue }
                candidates.append((key, location, entry))
            }
        }
        // Group sub-IDs under the shortest ID seen (com.foo.App.helper → com.foo.App).
        let keys = Set(candidates.map { $0.key.lowercased() }).sorted { $0.count < $1.count }
        var root: [String: String] = [:]
        for key in keys {
            root[key] = keys.first { key == $0 || key.hasPrefix($0 + ".") } ?? key
        }
        var displayKey: [String: String] = [:]
        for c in candidates where displayKey[c.key.lowercased()] == nil { displayKey[c.key.lowercased()] = c.key }
        var groups: [String: OrphanGroup] = [:]
        for c in candidates {
            let groupKey = root[c.key.lowercased()] ?? c.key.lowercased()
            if isInstalled(groupKey) { continue }
            let item = Leftover(url: c.location.url.appendingPathComponent(c.entry), location: c.location.label,
                                match: .orphan, system: c.location.system, risk: .caution,
                                note: c.location.protected ? "macOS protects app containers, so the size isn't measured." : nil)
            groups[groupKey, default: OrphanGroup(key: displayKey[groupKey] ?? groupKey, leftovers: [])]
                .leftovers.append(item)
        }
        return Array(groups.values)
    }

    /// "com.vendor.App": at least three dot-separated parts, starting with a lower-case domain.
    static func looksLikeBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty }) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard parts.allSatisfy({ $0.unicodeScalars.allSatisfy(allowed.contains) }) else { return false }
        let tld = parts[0]
        return tld == tld.lowercased() && tld.count >= 2 && tld.count <= 6 && !tld.allSatisfy(\.isNumber)
    }

    /// Installer packages macOS remembers (`pkgutil --pkgs`).
    static func parseReceipts(_ output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("com.apple.") }
    }

    static func measure(_ leftover: Leftover, locations: [LeftoverLocation]) -> Leftover {
        var item = leftover
        if item.match == .receipt || (item.match == .bundle && (item.size ?? 0) > 0) { return item }
        let protected = locations.contains { $0.protected && PathValidator.isDescendant(item.url.path, of: $0.url.path) }
        if protected { return item }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: item.url.path, isDirectory: &isDir) else { return item }
        if isDir.boolValue {
            item.size = SizeCalculator.size(of: item.url).bytes
        } else {
            let values = try? item.url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            item.size = Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        return item
    }
}
