import XCTest
@testable import MyMac

final class BcryptTests: XCTestCase {
    func testHashesAndChecks() throws {
        let hash = try Bcrypt.hash("s3cret pass'\"$", cost: 4)
        XCTAssertTrue(hash.hasPrefix("$2b$04$"))
        XCTAssertEqual(hash.count, 60)
        XCTAssertTrue(try Bcrypt.matches("s3cret pass'\"$", hash: " \(hash)\n"))
        XCTAssertFalse(try Bcrypt.matches("wrong", hash: hash))
    }

    func testSaltMakesEveryHashDifferent() throws {
        XCTAssertNotEqual(try Bcrypt.hash("same", cost: 4), try Bcrypt.hash("same", cost: 4))
    }

    func testRejectsBadInput() {
        XCTAssertThrowsError(try Bcrypt.hash(""))
        XCTAssertThrowsError(try Bcrypt.hash("two\nlines"))
        XCTAssertThrowsError(try Bcrypt.matches("x", hash: "not a hash"))
    }
}
