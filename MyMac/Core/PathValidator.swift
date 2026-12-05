import Foundation

/// A folder a cleaner is allowed to delete in.
struct AllowedRoot: Hashable, Sendable {
    enum Mode: Hashable, Sendable {
        /// The root itself may be deleted, as well as anything inside it (e.g. a cache folder).
        case selfAndDescendants
        /// Only things strictly inside the root (e.g. a scan folder like ~/Developer).
        case descendantsOnly
    }

    let path: String
    let mode: Mode

    init(_ url: URL, _ mode: Mode) {
        self.path = url.path
        self.mode = mode
    }
}

enum PathValidationError: LocalizedError, Equatable {
    case notAbsolute(String)
    case parentTraversal(String)
    case doesNotExist(String)
    case protectedPath(String)
    case outsideAllowedRoots(String)
    case isAllowedRoot(String)
    case symlinkEscapes(String, target: String)
    case unexpectedName(String, expected: String)

    var errorDescription: String? {
        switch self {
        case .notAbsolute(let p): return "\(p) is not an absolute path"
        case .parentTraversal(let p): return "\(p) contains '..'"
        case .doesNotExist(let p): return "\(p) does not exist"
        case .protectedPath(let p): return "\(p) is a protected location"
        case .outsideAllowedRoots(let p): return "\(p) is outside the folders this cleaner may touch"
        case .isAllowedRoot(let p): return "\(p) is a scan root and can't be deleted itself"
        case .symlinkEscapes(let p, let t): return "\(p) is a symlink to \(t), outside the allowed folders"
        case .unexpectedName(let p, let e): return "\(p) is not named \(e)"
        }
    }
}

/// Decides whether a path may be deleted. Pure apart from reading the file system, so it is unit-tested.
struct PathValidator: Sendable {
    let roots: [AllowedRoot]
    let home: String

    init(roots: [AllowedRoot], home: String = FileManager.default.homeDirectoryForCurrentUser.path) {
        // Compare like with like: resolve the roots the same way paths are resolved.
        self.roots = roots.map { AllowedRoot(URL(fileURLWithPath: Self.realPath($0.path) ?? $0.path), $0.mode) }
        self.home = Self.realPath(home) ?? home
    }

    /// Locations that are never deleted, whatever the roots say.
    var protectedPaths: Set<String> {
        let h = home
        var set: Set<String> = ["/", "/System", "/Library", "/Applications", "/Users", "/usr", "/bin", "/sbin",
                                "/etc", "/var", "/private", "/private/var", "/private/etc", "/opt", "/opt/homebrew",
                                "/Volumes", "/cores", "/tmp", "/private/tmp"]
        for sub in ["", "Library", "Documents", "Desktop", "Downloads", "Developer", "Projects", "Pictures",
                    "Movies", "Music", "Applications", "Library/Caches", "Library/Developer",
                    "Library/Application Support", "Library/Mobile Documents", ".ssh", ".config"] {
            set.insert(sub.isEmpty ? h : h + "/" + sub)
        }
        return set
    }

    /// Validates `path` for deletion and returns the resolved URL to delete.
    /// If the item itself is a symlink whose target stays inside the roots, the link itself is returned
    /// (removing a link never touches its target).
    @discardableResult
    func validate(_ url: URL, requiredName: String? = nil) throws -> URL {
        let raw = url.path
        guard raw.hasPrefix("/") else { throw PathValidationError.notAbsolute(raw) }
        guard !raw.split(separator: "/").contains("..") else { throw PathValidationError.parentTraversal(raw) }

        // Resolve every component except the last, so a symlinked parent can't smuggle us elsewhere.
        let parentRaw = (raw as NSString).deletingLastPathComponent
        let name = (raw as NSString).lastPathComponent
        guard let parent = Self.realPath(parentRaw) else { throw PathValidationError.doesNotExist(raw) }
        let itemPath = parent == "/" ? "/" + name : parent + "/" + name

        var isLink = false
        var attrs = stat()
        guard lstat(itemPath, &attrs) == 0 else { throw PathValidationError.doesNotExist(raw) }
        isLink = (attrs.st_mode & S_IFMT) == S_IFLNK

        if let requiredName, name != requiredName {
            throw PathValidationError.unexpectedName(itemPath, expected: requiredName)
        }
        if protectedPaths.contains(itemPath) { throw PathValidationError.protectedPath(itemPath) }
        try checkInsideRoots(itemPath)

        if isLink {
            guard let target = Self.realPath(itemPath) else {
                // A dangling link: removing it is harmless, its location was already validated.
                return URL(fileURLWithPath: itemPath)
            }
            if protectedPaths.contains(target) || !isInsideRoots(target, allowSelf: true) {
                throw PathValidationError.symlinkEscapes(itemPath, target: target)
            }
        }
        return URL(fileURLWithPath: itemPath)
    }

    private func checkInsideRoots(_ path: String) throws {
        if isInsideRoots(path, allowSelf: false) { return }
        if roots.contains(where: { $0.path == path && $0.mode == .descendantsOnly }) {
            throw PathValidationError.isAllowedRoot(path)
        }
        throw PathValidationError.outsideAllowedRoots(path)
    }

    private func isInsideRoots(_ path: String, allowSelf: Bool) -> Bool {
        roots.contains { root in
            if path == root.path { return allowSelf || root.mode == .selfAndDescendants }
            return Self.isDescendant(path, of: root.path)
        }
    }

    /// Component-wise check, so "/a/rootevil" is not inside "/a/root".
    static func isDescendant(_ path: String, of root: String) -> Bool {
        let base = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(base) && path.count > base.count
    }

    static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
