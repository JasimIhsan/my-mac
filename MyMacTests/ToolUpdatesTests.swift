import XCTest
@testable import MyMac

final class ToolUpdatesTests: XCTestCase {
    func testReadsOutdatedFormulaeAndCasks() throws {
        let found = try XCTUnwrap(ToolUpdatesParser.brew("""
        {"formulae": [{"name": "awscli", "installed_versions": ["2.39.3"], "current_version": "2.43.5", "pinned": false},
                      {"name": "postgresql@14", "installed_versions": ["14.1", "14.2"], "current_version": "14.3", "pinned": true}],
         "casks": [{"name": "beekeeper-studio", "installed_versions": ["6.2.1"], "current_version": "7.0.0"}]}
        """))
        XCTAssertEqual(found.map(\.name), ["awscli", "postgresql@14", "beekeeper-studio"])
        XCTAssertEqual(found.map(\.source), [.formula, .formula, .cask])
        XCTAssertEqual(found[1].installed, "14.2")
        XCTAssertTrue(found[1].pinned)
        XCTAssertEqual(found[2].commandLine, "brew upgrade --cask beekeeper-studio")
    }

    func testBadBrewOutputIsAFailureNotAnEmptyList() {
        XCTAssertNil(ToolUpdatesParser.brew("Error: no network"))
    }

    func testReadsOutdatedNpmPackages() throws {
        let found = try XCTUnwrap(ToolUpdatesParser.npm("""
        {"@nestjs/cli": {"current": "11.0.21", "wanted": "12.0.15", "latest": "12.0.15"},
         "firebase-tools": {"current": "15.34.1", "latest": "15.39.0"}}
        """))
        XCTAssertEqual(found.map(\.name), ["@nestjs/cli", "firebase-tools"])
        XCTAssertEqual(found.map(\.isMajor), [true, false])
        XCTAssertEqual(found[0].commandLine, "npm install -g @nestjs/cli@latest")
    }

    func testNpmWithNothingOutdatedAndNpmErrors() {
        XCTAssertEqual(ToolUpdatesParser.npm("  \n"), [])
        XCTAssertNil(ToolUpdatesParser.npm(#"{"error": {"code": "ENOTFOUND"}}"#))
    }

    func testReadsRustupUpdates() {
        let found = ToolUpdatesParser.rustup("""
        stable-aarch64-apple-darwin - update available: 1.99.1 (58cf8f9c3 2026-10-13) -> 1.100.1 (20ddd0171 2026-11-25)
        nightly-aarch64-apple-darwin - Up to date : 1.101.0 (abc 2026-12-01)
        rustup - update available : 1.29.2 -> 1.29.3
        """)
        XCTAssertEqual(found.map(\.name), ["stable-aarch64-apple-darwin", "rustup"])
        XCTAssertEqual(found.map(\.latest), ["1.100.1", "1.29.3"])
        XCTAssertEqual(found[0].commandLine, "rustup update stable-aarch64-apple-darwin")
        XCTAssertEqual(found[1].commandLine, "rustup self update")
    }

    func testDateVersionsAreNotMajorUpdates() {
        let certificates = OutdatedPackage(source: .formula, name: "ca-certificates",
                                           installed: "2025-10-20", latest: "2026-12-03")
        XCTAssertFalse(certificates.isMajor)
    }

    func testReadsVersionNumbers() {
        XCTAssertEqual(ToolUpdatesParser.version(in: "v24.11.0\n"), "24.11.0")
        XCTAssertEqual(ToolUpdatesParser.version(in: "openjdk version \"21.0.13\" 2026-10-24 LTS"), "21.0.13")
        XCTAssertNil(ToolUpdatesParser.version(in: "command not found"))
    }
}
