import CryptoKit
import Foundation

struct DevToolError: Error, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
}

/// Small text conversions, all done on this Mac.
enum DevTools {
    // MARK: JSON

    /// Reindents JSON, keeping key order and numbers exactly as written.
    static func formatJSON(_ text: String, minify: Bool = false) throws -> String {
        do {
            _ = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
        } catch {
            let detail = (error as NSError).userInfo["NSDebugDescription"] as? String
            throw DevToolError("Not valid JSON. \(detail ?? error.localizedDescription)")
        }
        var output = ""
        var depth = 0
        var inString = false
        var escaped = false
        func newline() { if !minify { output += "\n" + String(repeating: "  ", count: depth) } }
        // Scalars, not characters: "\r\n" is a single Character.
        let scalars = Array(text.unicodeScalars).filter { $0 != "\u{FEFF}" }
        var i = 0
        func isSpace(_ s: Unicode.Scalar) -> Bool { s == " " || s == "\n" || s == "\r" || s == "\t" }
        while i < scalars.count {
            let c = scalars[i]
            if inString {
                output.unicodeScalars.append(c)
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
                output.unicodeScalars.append(c)
            } else if c == "{" || c == "[" {
                var j = i + 1
                while j < scalars.count, isSpace(scalars[j]) { j += 1 }
                output.unicodeScalars.append(c)
                // Keep empty objects and arrays on one line.
                if j < scalars.count, scalars[j] == (c == "{" ? "}" : "]") {
                    output.unicodeScalars.append(scalars[j])
                    i = j
                } else {
                    depth += 1
                    newline()
                }
            } else if c == "}" || c == "]" {
                depth -= 1
                newline()
                output.unicodeScalars.append(c)
            } else if c == "," {
                output += ","
                newline()
            } else if c == ":" {
                output += minify ? ":" : ": "
            } else if !isSpace(c) {
                output.unicodeScalars.append(c)
            }
            i += 1
        }
        return output
    }

    // MARK: Base64 and URLs

    static func base64Encode(_ text: String) -> String { Data(text.utf8).base64EncodedString() }

    /// Accepts the URL-safe alphabet, line breaks and missing padding.
    static func base64Data(_ text: String) -> Data? {
        var s = text.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }

    static func base64Decode(_ text: String) throws -> String {
        guard let data = base64Data(text) else { throw DevToolError("Not valid Base64.") }
        guard let decoded = String(data: data, encoding: .utf8) else {
            throw DevToolError("This decodes to binary data, not text (\(data.count) bytes).")
        }
        return decoded
    }

    static func urlEncode(_ text: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    static func urlDecode(_ text: String) throws -> String {
        guard let decoded = text.removingPercentEncoding else { throw DevToolError("Has a broken % escape.") }
        return decoded
    }

    // MARK: JWT

    struct JWT: Equatable {
        var header: String
        var payload: String
        var issuedAt: Date?
        var notBefore: Date?
        var expiresAt: Date?
    }

    /// Reads a token's contents. The signature is not checked.
    static func decodeJWT(_ token: String) throws -> JWT {
        var text = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("bearer ") { text = String(text.dropFirst(7)) }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { throw DevToolError("A JWT has three parts separated by dots.") }
        func part(_ s: Substring, _ name: String) throws -> (String, [String: Any]) {
            guard let data = base64Data(String(s)), let json = String(data: data, encoding: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw DevToolError("The \(name) isn't Base64-encoded JSON.")
            }
            return (try formatJSON(json), object)
        }
        let header = try part(parts[0], "header")
        let payload = try part(parts[1], "payload")
        func date(_ key: String) -> Date? {
            (payload.1[key] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        }
        return JWT(header: header.0, payload: payload.0, issuedAt: date("iat"), notBefore: date("nbf"),
                   expiresAt: date("exp"))
    }

    // MARK: Timestamps

    /// A Unix time in seconds, milliseconds or microseconds, or a written date.
    static func parseDate(_ text: String, timeZone: TimeZone = .current) -> Date? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = Double(s), number.isFinite {
            let size = abs(number)
            // Ten digits are seconds, thirteen milliseconds, sixteen microseconds.
            return Date(timeIntervalSince1970: size < 1e11 ? number : size < 1e14 ? number / 1e3 : number / 1e6)
        }
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            iso.formatOptions = options
            if let date = iso.date(from: s) { return date }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: s) { return date }
        }
        return nil
    }

    static func describe(_ date: Date, timeZone: TimeZone = .current) -> [(label: String, value: String)] {
        let iso = ISO8601DateFormatter()
        let utc = iso.string(from: date)
        iso.timeZone = timeZone
        let local = DateFormatter()
        local.timeZone = timeZone
        local.dateStyle = .full
        local.timeStyle = .long
        let relative = RelativeDateTimeFormatter()
        relative.unitsStyle = .full
        return [
            ("Unix seconds", String(Int64(date.timeIntervalSince1970.rounded(.down)))),
            ("Unix milliseconds", String(Int64((date.timeIntervalSince1970 * 1000).rounded()))),
            ("ISO 8601 (UTC)", utc),
            ("ISO 8601 (local)", iso.string(from: date)),
            ("Local", local.string(from: date)),
            ("Relative", relative.localizedString(for: date, relativeTo: Date())),
        ]
    }

    // MARK: Hashes

    static func hashes(_ text: String) -> [(label: String, value: String)] {
        let data = Data(text.utf8)
        func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
            digest.map { String(format: "%02x", $0) }.joined()
        }
        return [
            ("MD5", hex(Insecure.MD5.hash(data: data))),
            ("SHA-1", hex(Insecure.SHA1.hash(data: data))),
            ("SHA-256", hex(SHA256.hash(data: data))),
            ("SHA-512", hex(SHA512.hash(data: data))),
        ]
    }
}
