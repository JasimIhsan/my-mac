import XCTest
@testable import MyMac

final class PathValidatorTests: XCTestCase {
    var base: URL!      // a temporary folder playing the role of the home folder
    var root: URL!      // an allowed root inside it
    var outside: URL!   // a sibling folder that is not allowed
    let fm = FileManager.default

    override func setUpWithError() throws {
        base = fm.temporaryDirectory.appendingPathComponent("PathValidatorTests-\(UUID().uuidString)")
        root = base.appendingPathComponent("Code")
        outside = base.appendingPathComponent("Secrets")
        try fm.createDirectory(at: root.appendingPathComponent("app/node_modules/pkg"), withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: outside.appendingPathComponent("keep.txt"))
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: base)
    }

    private func validator(_ mode: AllowedRoot.Mode = .descendantsOnly) -> PathValidator {
        PathValidator(roots: [AllowedRoot(root, mode)], home: base.path)
    }

    private func assertRejected(_ url: URL, requiredName: String? = nil, _ v: PathValidator? = nil,
                                file: StaticString = #filePath, line: UInt = #line,
                                where check: (PathValidationError) -> Bool) {
        XCTAssertThrowsError(try (v ?? validator()).validate(url, requiredName: requiredName), file: file, line: line) { error in
            guard let e = error as? PathValidationError else { return XCTFail("unexpected \(error)", file: file, line: line) }
            XCTAssertTrue(check(e), "unexpected error \(e)", file: file, line: line)
        }
    }

    func testAcceptsPathInsideRoot() throws {
        let target = root.appendingPathComponent("app/node_modules")
        let resolved = try validator().validate(target, requiredName: "node_modules")
        XCTAssertEqual(resolved.lastPathComponent, "node_modules")
        XCTAssertTrue(resolved.path.hasSuffix("/Code/app/node_modules"))
    }

    func testRejectsPathOutsideRoots() {
        assertRejected(outside.appendingPathComponent("keep.txt")) {
            if case .outsideAllowedRoots = $0 { return true } else { return false }
        }
    }

    func testRejectsParentTraversal() {
        let sneaky = URL(fileURLWithPath: root.path + "/app/../../Secrets/keep.txt")
        assertRejected(sneaky) { if case .parentTraversal = $0 { return true } else { return false } }
    }

    func testRejectsRootItselfWhenDescendantsOnly() {
        assertRejected(root) { if case .isAllowedRoot = $0 { return true } else { return false } }
    }

    func testAllowsRootItselfWhenSelfAndDescendants() throws {
        XCTAssertNoThrow(try validator(.selfAndDescendants).validate(root))
    }

    func testRejectsSiblingWithSharedPrefix() throws {
        // "/…/CodeEvil" must not count as inside "/…/Code".
        let evil = base.appendingPathComponent("CodeEvil")
        try fm.createDirectory(at: evil, withIntermediateDirectories: true)
        assertRejected(evil) { if case .outsideAllowedRoots = $0 { return true } else { return false } }
    }

    func testRejectsSymlinkPointingOutside() throws {
        let link = root.appendingPathComponent("app/escape")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        assertRejected(link) { if case .symlinkEscapes = $0 { return true } else { return false } }
    }

    func testAllowsSymlinkPointingInside() throws {
        let link = root.appendingPathComponent("app/alias")
        try fm.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("app/node_modules/pkg"))
        let resolved = try validator().validate(link)
        // The link itself is returned, never its target.
        XCTAssertEqual(resolved.lastPathComponent, "alias")
    }

    func testRejectsPathReachedThroughSymlinkedParent() throws {
        // root/app/portal → Secrets, so root/app/portal/keep.txt is really Secrets/keep.txt.
        let portal = root.appendingPathComponent("app/portal")
        try fm.createSymbolicLink(at: portal, withDestinationURL: outside)
        assertRejected(portal.appendingPathComponent("keep.txt")) {
            if case .outsideAllowedRoots = $0 { return true } else { return false }
        }
    }

    func testRejectsMissingAndRelativePaths() {
        assertRejected(root.appendingPathComponent("nope")) {
            if case .doesNotExist = $0 { return true } else { return false }
        }
        XCTAssertThrowsError(try validator().validate(URL(string: "relative/path")!))
    }

    func testRejectsWrongName() {
        assertRejected(root.appendingPathComponent("app"), requiredName: "node_modules") {
            if case .unexpectedName = $0 { return true } else { return false }
        }
    }

    func testRejectsProtectedPathsEvenInsideARoot() {
        // A root covering the whole "home" must still never allow deleting home/Library or home itself.
        let library = base.appendingPathComponent("Library")
        try? fm.createDirectory(at: library, withIntermediateDirectories: true)
        let wide = PathValidator(roots: [AllowedRoot(base, .selfAndDescendants)], home: base.path)
        assertRejected(library, wide) { if case .protectedPath = $0 { return true } else { return false } }
        assertRejected(base, wide) { if case .protectedPath = $0 { return true } else { return false } }
        XCTAssertThrowsError(try PathValidator(roots: [AllowedRoot(URL(fileURLWithPath: "/"), .selfAndDescendants)])
            .validate(URL(fileURLWithPath: "/System")))
    }

    func testNoRootsMeansNothingIsDeletable() {
        let none = PathValidator(roots: [], home: base.path)
        assertRejected(root.appendingPathComponent("app"), none) { _ in true }
    }

    func testIsDescendantIsComponentWise() {
        XCTAssertTrue(PathValidator.isDescendant("/a/b/c", of: "/a/b"))
        XCTAssertFalse(PathValidator.isDescendant("/a/bc", of: "/a/b"))
        XCTAssertFalse(PathValidator.isDescendant("/a/b", of: "/a/b"))
        XCTAssertTrue(PathValidator.isDescendant("/a/b/c", of: "/a/b/"))
    }
}

final class NodeModulesFinderTests: XCTestCase {
    func testFindsTopLevelNodeModulesOnly() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("NMFinder-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        for path in ["web/node_modules/react/node_modules/x", "api/node_modules", ".hidden/node_modules",
                     "ios/Pods/node_modules", "deep/a/b/node_modules"] {
            try fm.createDirectory(at: base.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let env = CleanerEnvironment(shell: ShellRunner(log: { _ in }), log: { _ in },
                                     settings: SettingsBox(.init(scanRoots: [base], stalenessDays: 30, dryRun: true, useTrash: true)),
                                     permissions: PermissionTracker())
        let found = NodeModulesCleaner(env: env).findNodeModules(in: base)
            .map { $0.path.replacingOccurrences(of: PathValidator.realPath(base.path) ?? base.path, with: "")
                          .replacingOccurrences(of: base.path, with: "") }
            .sorted()
        XCTAssertEqual(found, ["/api/node_modules", "/deep/a/b/node_modules", "/web/node_modules"])
    }
}
