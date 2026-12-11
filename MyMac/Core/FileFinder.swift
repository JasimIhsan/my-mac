import CryptoKit
import Foundation

struct FoundFile: Identifiable, Equatable, Sendable {
    let path: String
    /// Length of the contents, used to compare files.
    let size: Int64
    /// Space it takes on disk.
    let diskSize: Int64
    let modified: Date
    /// Inside a Git repository, where a "copy" is usually there on purpose.
    let inRepository: Bool

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath }
}

/// Files with identical contents.
struct DuplicateGroup: Identifiable, Equatable, Sendable {
    let id: String
    var files: [FoundFile]

    /// What removing all but one copy would free.
    var wastedBytes: Int64 { files.dropFirst().reduce(0) { $0 + $1.diskSize } }

    /// The copy worth keeping: outside Downloads, then the oldest, then the shortest path.
    var suggestedKeeper: FoundFile? {
        files.min { a, b in
            let aDownload = a.path.contains("/Downloads/"), bDownload = b.path.contains("/Downloads/")
            if aDownload != bDownload { return bDownload }
            if a.modified != b.modified { return a.modified < b.modified }
            if a.path.count != b.path.count { return a.path.count < b.path.count }
            return a.path < b.path
        }
    }
}

struct FileScanResult: Equatable, Sendable {
    /// Biggest first.
    var large: [FoundFile] = []
    /// Most wasted space first.
    var duplicates: [DuplicateGroup] = []
    var filesChecked = 0
    var unreadableFolders = 0
}

/// Finds large files and files with identical contents. Read-only.
/// Skips hidden files, app and library bundles, dependency folders, ~/Library and files that are only in iCloud.
enum FileFinder {
    static let smallestLargeFile: Int64 = 50_000_000
    static let smallestDuplicate: Int64 = 1_000_000
    static let skippedFolders: Set<String> = ["node_modules", "Pods", "vendor", "DerivedData"]
    /// macOS flag for a file whose contents are in the cloud; reading it would download it.
    private static let datalessFlag: UInt32 = 0x4000_0000

    static func scan(roots: [URL], home: URL = FileManager.default.homeDirectoryForCurrentUser,
                     smallestLarge: Int64 = smallestLargeFile, smallestDuplicate: Int64 = smallestDuplicate,
                     progress: @Sendable (String) -> Void = { _ in }) throws -> FileScanResult {
        var result = FileScanResult()
        var files: [FoundFile] = []
        var seen: Set<String> = []  // device:inode, so overlapping folders and hard links count once
        let library = home.resolvingSymlinksInPath().appendingPathComponent("Library").path

        for root in roots.map({ $0.resolvingSymlinksInPath() }) {
            progress("Looking through \((root.path as NSString).abbreviatingWithTildeInPath)…")
            var repositories: [String] = []
            if isInsideRepository(root) { repositories.append(root.path + "/") }
            var unreadable = 0
            guard let walker = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in unreadable += 1; return true }) else { continue }

            while let url = walker.nextObject() as? URL {
                try Task.checkCancellation()
                var info = stat()
                guard lstat(url.path, &info) == 0 else { continue }
                let kind = info.st_mode & S_IFMT
                if kind == S_IFDIR {
                    if skippedFolders.contains(url.lastPathComponent) || url.path == library {
                        walker.skipDescendants()
                    } else if FileManager.default.fileExists(atPath: url.path + "/.git") {
                        repositories.append(url.path + "/")
                    }
                    continue
                }
                guard kind == S_IFREG, info.st_flags & datalessFlag == 0 else { continue }
                result.filesChecked += 1
                let size = Int64(info.st_size)
                guard size >= min(smallestLarge, smallestDuplicate),
                      seen.insert("\(info.st_dev):\(info.st_ino)").inserted else { continue }
                files.append(FoundFile(
                    path: url.path, size: size, diskSize: Int64(info.st_blocks) * 512,
                    modified: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)),
                    inRepository: repositories.contains { url.path.hasPrefix($0) }))
            }
            result.unreadableFolders += unreadable
        }

        result.large = files.filter { $0.size >= smallestLarge }.sorted { $0.diskSize > $1.diskSize }
        result.duplicates = try duplicates(in: files.filter { $0.size >= smallestDuplicate && !$0.inRepository },
                                           progress: progress)
        return result
    }

    /// Compares by size first, then the first 64 KB, and only then the whole file.
    static func duplicates(in files: [FoundFile], progress: @Sendable (String) -> Void = { _ in }) throws -> [DuplicateGroup] {
        var groups: [DuplicateGroup] = []
        let sameSize = Dictionary(grouping: files, by: \.size).values.filter { $0.count > 1 }
            .sorted { $0[0].size > $1[0].size }
        for (index, candidates) in sameSize.enumerated() {
            progress("Comparing files… \(index + 1) of \(sameSize.count)")
            for sameStart in try split(candidates, limit: 64 * 1024) {
                for (digest, same) in try splitWithDigest(sameStart, limit: nil) {
                    groups.append(DuplicateGroup(id: digest, files: same.sorted { $0.path < $1.path }))
                }
            }
        }
        return groups.sorted { $0.wastedBytes > $1.wastedBytes }
    }

    private static func split(_ files: [FoundFile], limit: Int?) throws -> [[FoundFile]] {
        try splitWithDigest(files, limit: limit).map(\.1)
    }

    /// Groups files by a hash of their contents, keeping only groups of two or more.
    private static func splitWithDigest(_ files: [FoundFile], limit: Int?) throws -> [(String, [FoundFile])] {
        var byDigest: [String: [FoundFile]] = [:]
        for file in files {
            if let digest = try digest(of: file.path, limit: limit) { byDigest[digest, default: []].append(file) }
        }
        return byDigest.filter { $0.value.count > 1 }.map { ($0.key, $0.value) }
    }

    /// SHA-256 of the file, or of its first `limit` bytes. Nil if it can't be read.
    static func digest(of path: String, limit: Int? = nil) throws -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        var remaining = limit ?? Int.max
        while remaining > 0 {
            try Task.checkCancellation()
            let more: Bool = autoreleasepool {
                guard let data = try? handle.read(upToCount: min(remaining, 1 << 20)), !data.isEmpty else { return false }
                hasher.update(data: data)
                remaining -= data.count
                return true
            }
            if !more { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func isInsideRepository(_ folder: URL) -> Bool {
        var current = folder
        while current.pathComponents.count > 1 {
            if FileManager.default.fileExists(atPath: current.path + "/.git") { return true }
            current.deleteLastPathComponent()
        }
        return false
    }

    /// True if the file is still the one that was scanned.
    static func isUnchanged(_ file: FoundFile) -> Bool {
        var info = stat()
        return lstat(file.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
            && Int64(info.st_size) == file.size
            && Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)) == file.modified
    }

    /// Whether `path` may be added to the selection: every set of copies must keep at least one.
    static func canSelect(_ path: String, selected: Set<String>, duplicates: [DuplicateGroup]) -> Bool {
        duplicates.allSatisfy { group in
            guard group.files.contains(where: { $0.path == path }) else { return true }
            return group.files.contains { $0.path != path && !selected.contains($0.path) }
        }
    }

    /// The selected files that are safe to remove now: each is unchanged, and if it has copies,
    /// one that isn't being removed is still there.
    static func removable(_ selected: Set<String>, in result: FileScanResult) -> [FoundFile] {
        var byPath: [String: FoundFile] = [:]
        for file in result.large + result.duplicates.flatMap(\.files) { byPath[file.path] = file }
        return selected.compactMap { byPath[$0] }.filter { file in
            guard isUnchanged(file) else { return false }
            guard let group = result.duplicates.first(where: { $0.files.contains(file) }) else { return true }
            return group.files.contains { !selected.contains($0.path) && isUnchanged($0) }
        }.sorted { $0.path < $1.path }
    }
}
