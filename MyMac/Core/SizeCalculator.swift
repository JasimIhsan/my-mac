import Foundation

struct DirectorySize: Sendable {
    /// Allocated bytes on disk.
    var bytes: Int64 = 0
    /// Bytes in files with more than one hard link (shared with other places, so not freed by deleting here).
    var hardLinkedBytes: Int64 = 0
    var latestModification: Date?
    var fileCount: Int = 0
    var permissionDenied: Bool = false

    /// What deleting the folder would really free.
    var exclusiveBytes: Int64 { bytes - hardLinkedBytes }
}

/// Measures folders with FileManager's enumerator and allocated-size resource keys.
enum SizeCalculator {
    struct Options: Sendable {
        /// Check link counts with lstat, to report hard-linked bytes (pnpm store). Slower.
        var trackHardLinks = false
        /// Don't count files that are only in iCloud (they'd be downloaded to read them).
        var skipEvictedICloudFiles = false
        /// Also find the newest modification date (needs one more key per file).
        var trackModificationDates = false
    }

    static func size(of url: URL, options: Options = Options(),
                     onPermissionDenied: (@Sendable (URL) -> Void)? = nil) -> DirectorySize {
        var result = DirectorySize()
        var keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        if options.trackModificationDates { keys.append(.contentModificationDateKey) }
        if options.skipEvictedICloudFiles { keys.append(.ubiquitousItemDownloadingStatusKey) }

        // A single file (or a symlink, which we count as itself).
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
           values.isDirectory != true || values.isSymbolicLink == true {
            if let v = try? url.resourceValues(forKeys: Set(keys)) {
                result.bytes = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
                result.latestModification = v.contentModificationDate
                result.fileCount = 1
            }
            return result
        }

        var deniedFlag = false
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [],
            errorHandler: { failedURL, error in
                if isPermissionError(error) {
                    deniedFlag = true
                    onPermissionDenied?(failedURL)
                }
                return true
            }) else {
            return result
        }

        var seenInodes = Set<UInt64>()
        for case let fileURL as URL in enumerator {
            guard let v = try? fileURL.resourceValues(forKeys: Set(keys)) else { continue }
            if options.trackModificationDates, let date = v.contentModificationDate {
                if result.latestModification.map({ date > $0 }) ?? true { result.latestModification = date }
            }
            guard v.isRegularFile == true else { continue }
            if options.skipEvictedICloudFiles, let status = v.ubiquitousItemDownloadingStatus, status != .current {
                continue
            }
            let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            result.fileCount += 1

            if options.trackHardLinks {
                var st = stat()
                if lstat(fileURL.path, &st) == 0, st.st_nlink > 1 {
                    // Count each inode once, and remember it's shared.
                    if !seenInodes.insert(UInt64(st.st_ino)).inserted { continue }
                    result.hardLinkedBytes += size
                }
            }
            result.bytes += size
        }
        result.permissionDenied = deniedFlag
        return result
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileReadNoPermissionError { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == NSPOSIXErrorDomain, [Int(EACCES), Int(EPERM)].contains(underlying.code) { return true }
        if ns.domain == NSPOSIXErrorDomain, [Int(EACCES), Int(EPERM)].contains(ns.code) { return true }
        return false
    }

    static func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}
