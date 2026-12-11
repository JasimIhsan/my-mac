import XCTest
@testable import MyMac

final class DevToolsTests: XCTestCase {
    func testFormatsJSONKeepingKeyOrderAndNumbers() throws {
        let formatted = try DevTools.formatJSON(#"{"z":1.50,"a":[true,null],"empty":{ },"text":"a, {b}: \"c\""}"#)
        XCTAssertEqual(formatted, """
        {
          "z": 1.50,
          "a": [
            true,
            null
          ],
          "empty": {},
          "text": "a, {b}: \\"c\\""
        }
        """)
    }

    func testMinifiesWindowsLineEndings() throws {
        XCTAssertEqual(try DevTools.formatJSON("{\r\n  \"a\": \"x y\",\r\n  \"b\": 2\r\n}", minify: true),
                       #"{"a":"x y","b":2}"#)
    }

    func testRejectsBadJSON() {
        XCTAssertThrowsError(try DevTools.formatJSON("{a: 1}"))
    }

    func testBase64RoundTripAndURLSafeInput() throws {
        XCTAssertEqual(DevTools.base64Encode("héllo"), "aMOpbGxv")
        XCTAssertEqual(try DevTools.base64Decode("aMOpbGxv"), "héllo")
        // URL-safe, without padding.
        XCTAssertEqual(try DevTools.base64Decode("Pz8_Pg"), "???>")
        XCTAssertThrowsError(try DevTools.base64Decode("***"))
    }

    func testURLEncoding() throws {
        XCTAssertEqual(DevTools.urlEncode("a b&c=d/é"), "a%20b%26c%3Dd%2F%C3%A9")
        XCTAssertEqual(try DevTools.urlDecode("a%20b%26c"), "a b&c")
        XCTAssertThrowsError(try DevTools.urlDecode("100%"))
    }

    func testDecodesAJWT() throws {
        func part(_ json: String) -> String {
            Data(json.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        }
        let token = "\(part(#"{"alg":"HS256"}"#)).\(part(#"{"sub":"42","exp":1700000000}"#)).signature"
        let decoded = try DevTools.decodeJWT("Bearer " + token)
        XCTAssertTrue(decoded.header.contains("HS256"))
        XCTAssertTrue(decoded.payload.contains(#""sub": "42""#))
        XCTAssertEqual(decoded.expiresAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertThrowsError(try DevTools.decodeJWT("not.a-token"))
    }

    func testReadsTimestampsInEveryUnit() {
        let expected = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(DevTools.parseDate("1700000000"), expected)
        XCTAssertEqual(DevTools.parseDate("1700000000000"), expected)
        XCTAssertEqual(DevTools.parseDate("1700000000000000"), expected)
        XCTAssertEqual(DevTools.parseDate("2023-11-14T22:13:20Z"), expected)
        XCTAssertEqual(DevTools.parseDate("2023-11-14 22:13:20", timeZone: TimeZone(identifier: "UTC")!), expected)
        XCTAssertNil(DevTools.parseDate("yesterday"))
    }

    func testHashes() {
        let hashes = DevTools.hashes("abc")
        XCTAssertEqual(hashes[0].value, "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(hashes[2].value, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
