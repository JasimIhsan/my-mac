import XCTest
@testable import MyMac

final class GitAccountsTests: XCTestCase {
    func testReadsAccountsAndMarksTheActiveOne() {
        let accounts = GitAccounts.parse("""
        github.com:
            git_protocol: https
            users:
                work-user:
                personal:
                    oauth_token: not-an-account
            user: personal
        """)
        XCTAssertEqual(accounts.map(\.user), ["work-user", "personal"])
        XCTAssertEqual(accounts.filter(\.isActive).map(\.user), ["personal"])
    }

    func testKeepsHostsApart() {
        let accounts = GitAccounts.parse("""
        github.com:
            users:
                a:
            user: a
        github.example.com:
            users:
                b:
            user: b
        """)
        XCTAssertEqual(accounts.map(\.id), ["github.com/a", "github.example.com/b"])
        XCTAssertTrue(accounts.allSatisfy(\.isActive))
    }

    func testEmptyFileHasNoAccounts() {
        XCTAssertTrue(GitAccounts.parse("").isEmpty)
    }

    @MainActor
    func testSavesATrimmedIdentityForAnAccount() async throws {
        let suite = "git-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = GitAccountsModel(shell: ShellRunner(log: { _ in }), defaults: defaults)
        // Not the active account, so nothing touches the real Git config.
        let account = GitAccount(host: "github.com", user: "someone", isActive: false)

        await model.saveIdentity(GitIdentity(name: "  ", email: "a@example.com"), for: account)
        XCTAssertNil(model.savedIdentity(for: account))
        await model.saveIdentity(GitIdentity(name: " Someone ", email: " a@example.com "), for: account)
        XCTAssertEqual(model.savedIdentity(for: account), GitIdentity(name: "Someone", email: "a@example.com"))
    }
}
