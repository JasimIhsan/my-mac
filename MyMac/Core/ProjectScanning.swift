import Foundation

/// Finds per-project folders (node_modules, Cargo `target/`) under the scan roots.
struct ProjectFolderFinder {
    /// Folders never walked into, whatever is being searched for.
    static let commonSkips: Set<String> = [
        "Library", ".Trash", ".git", ".hg", ".svn", "Pods", "DerivedData", ".build", "build", "dist",
        ".next", ".nuxt", ".cache", ".gradle", "venv", ".venv", "__pycache__", "Applications",
    ]

    /// Name of the folder to find.
    var folderName: String
    /// The project folder must contain one of these files for a match (empty = any folder of that name).
    var markerFiles: [String] = []
    /// Extra folder names to skip on top of `commonSkips`.
    var extraSkips: Set<String> = []
    var maxDepth = 10

    /// Returns matching folders, never one nested inside another match.
    func find(in root: URL, permissions: PermissionTracker? = nil) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let skips = Self.commonSkips.union(extraSkips)
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants],
            errorHandler: { url, error in
                if SizeCalculator.isPermissionError(error) { permissions?.record(url) }
                return true
            }) else { return [] }

        let rootDepth = root.pathComponents.count
        let fm = FileManager.default
        var found: [URL] = []
        for case let url as URL in enumerator {
            if Task.isCancelled { break }
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isDirectory == true,
                  v.isSymbolicLink != true else { continue }
            let name = url.lastPathComponent
            if name == folderName {
                let project = url.deletingLastPathComponent()
                if markerFiles.isEmpty
                    || markerFiles.contains(where: { fm.fileExists(atPath: project.appendingPathComponent($0).path) }) {
                    found.append(url)
                }
                // Either way, don't look inside: matches can't nest, and an unmatched one is build output.
                enumerator.skipDescendants()
            } else if skips.contains(name) || (name.hasPrefix(".") && name != ".github")
                        || url.pathComponents.count - rootDepth >= maxDepth {
                enumerator.skipDescendants()
            }
        }
        return found
    }
}

enum ProjectActivity {
    /// Newest modification date among `files` (relative to the project); falls back to `fallback` itself.
    static func lastActivity(project: URL, files: [String], fallback: URL) -> Date? {
        let dates = files.compactMap { SizeCalculator.modificationDate(project.appendingPathComponent($0)) }
        return dates.max() ?? SizeCalculator.modificationDate(fallback)
    }

    static func isICloud(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
            || url.path.contains("/Library/Mobile Documents/")
    }
}

enum VersionCompare {
    /// Numeric dotted-version comparison: "17.4 (21E213)" < "17.10", "2024.3" < "2025.1".
    static func less(_ a: String, _ b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            let head = s.split(separator: " ").first.map(String.init) ?? s
            return head.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let pa = parts(a), pb = parts(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x < y }
        }
        return false
    }
}

enum Parallel {
    /// Runs `transform` over `inputs`, at most `width` at a time, keeping non-nil results (in completion order).
    static func compactMap<In: Sendable, Out: Sendable>(
        _ inputs: [In], width: Int = 4, _ transform: @escaping @Sendable (In) async -> Out?
    ) async -> [Out] {
        await withTaskGroup(of: Out?.self) { group in
            var results: [Out] = []
            var index = 0
            func addNext() {
                guard index < inputs.count else { return }
                let input = inputs[index]
                index += 1
                group.addTask { Task.isCancelled ? nil : await transform(input) }
            }
            for _ in 0..<width { addNext() }
            while let next = await group.next() {
                if let next { results.append(next) }
                addNext()
            }
            return results
        }
    }
}
