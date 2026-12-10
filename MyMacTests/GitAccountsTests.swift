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
}
