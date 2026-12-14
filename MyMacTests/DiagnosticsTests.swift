import XCTest
@testable import MyMac

final class DiagnosticsTests: XCTestCase {
    private func result(_ code: Int32, err: String = "", out: String = "", timedOut: Bool = false) -> ShellResult {
        ShellResult(exitCode: code, stdout: out, stderr: err, timedOut: timedOut, duration: 1)
    }

    func testMissingToolNamesTheToolNotTheCommand() {
        let message = ShellResult.notFound("docker").failureMessage("stop the container", tool: "docker")
        XCTAssertEqual(message.text, "Couldn't stop the container because Docker isn't installed.")
        XCTAssertFalse(message.text.contains("command not found"))
        XCTAssertTrue(message.detail?.contains("command not found") ?? false)
    }

    func testRecognisesCommonFailures() {
        XCTAssertTrue(result(1, err: "Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?")
            .failureMessage("list containers", tool: "docker").text.contains("Docker isn't running"))
        XCTAssertTrue(result(1, err: "fatal: unable to access: Could not resolve host: github.com")
            .failureMessage("update", tool: "brew").text.contains("internet connection"))
        XCTAssertTrue(result(1, err: "rm: x: Permission denied")
            .failureMessage("clean this up", tool: "brew").text.contains("didn't allow"))
        XCTAssertTrue(result(15, timedOut: true).failureMessage("check", tool: "npm").text.contains("took too long"))
    }

    func testUnknownFailureKeepsRawOutputOutOfTheText() {
        let message = result(2, err: "Error: Failure while executing; `/bin/launchctl bootstrap gui/501` exited with 5.")
            .failureMessage("start postgresql", tool: "brew")
        XCTAssertEqual(message.text, "Couldn't start postgresql. Please try again.")
        XCTAssertTrue(message.detail!.contains("Exit code 2"))
        XCTAssertTrue(message.detail!.contains("launchctl"))
    }

    func testCocoaErrorsBecomePlainSentences() {
        let denied = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        XCTAssertTrue(UserMessage.failure("move it", error: denied).text.contains("Full Disk Access"))
        let gone = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))
        XCTAssertEqual(UserMessage.failure("move it", error: gone).text, "Couldn't move it because the item is no longer there.")
        let offline = URLError(.notConnectedToInternet)
        XCTAssertTrue(UserMessage.failure("check for updates", error: offline).text.contains("internet connection"))
    }

    func testAppErrorsKeepTheirWording() {
        let message = UserMessage.failure("Docker isn't running.", detail: "exit 1")
        XCTAssertEqual(UserMessage.from(CleanerError.failed(message), action: "x"), message)
        XCTAssertTrue(UserMessage.from(CleanerError.pathRejected("/System is protected"), action: "x").text.contains("keep your Mac safe"))
        XCTAssertEqual(UserMessage.from(UpdateError("The download is damaged."), action: "x").text, "The download is damaged.")
    }

    func testDetailIsShownOnlyInDeveloperBuilds() {
        let message = UserMessage.failure("Couldn't do it.", detail: "exit 3")
        // Tests run a Debug build, which is a developer build.
        XCTAssertTrue(AppEnvironment.isDeveloperBuild)
        XCTAssertEqual(message.displayText, "Couldn't do it.\n\nexit 3")
        XCTAssertEqual(UserMessage.failure("Couldn't do it.", detail: "  \n").displayText, "Couldn't do it.")
    }

    func testToolCatalogMessages() {
        XCTAssertEqual(ToolCatalog.name(for: "/opt/homebrew/bin/brew"), "Homebrew")
        XCTAssertEqual(ToolCatalog.name(for: "rustup"), "Rust")
        XCTAssertEqual(ToolCatalog.missingMessage("gh", feature: "switching accounts"),
                       "GitHub CLI isn't installed, so switching accounts isn't available. Install it with Homebrew: brew install gh.")
        XCTAssertNotNil(ToolCatalog.tool(for: "docker")?.url)
    }
}
