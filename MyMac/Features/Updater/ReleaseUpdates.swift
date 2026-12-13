import CryptoKit
import Foundation
import Security

/// A published version on GitHub Releases.
struct ReleaseInfo: Equatable, Sendable {
    let version: String
    let title: String
    let notes: String
    let pageURL: URL?
    let dmgURL: URL
    let dmgSize: Int64
    /// The `.sha256` file published next to the disk image, if there is one.
    let checksumURL: URL?
}

/// Reading GitHub's release data and checking what was downloaded. No state, so it is unit-tested.
enum ReleaseUpdates {
    static func latestURL(repo: String) -> URL? {
        // owner/name only: nothing else may end up in the URL.
        guard repo.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://api.github.com/repos/\(repo)/releases/latest")
    }

    /// The latest release from GitHub's JSON, or nil if it has no disk image.
    static func parse(_ data: Data) throws -> ReleaseInfo? {
        struct Asset: Decodable {
            let name: String
            let size: Int64
            let browser_download_url: URL
        }
        struct Release: Decodable {
            let tag_name: String
            let name: String?
            let body: String?
            let html_url: URL?
            let draft: Bool?
            let prerelease: Bool?
            let assets: [Asset]
        }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard release.draft != true, release.prerelease != true,
              let dmg = release.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }),
              isTrustedDownload(dmg.browser_download_url) else { return nil }
        let checksum = release.assets.first { $0.name == dmg.name + ".sha256" }?.browser_download_url
        let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        return ReleaseInfo(version: version, title: release.name ?? "My Mac \(version)",
                           notes: release.body ?? "", pageURL: release.html_url,
                           dmgURL: dmg.browser_download_url, dmgSize: dmg.size,
                           checksumURL: checksum.flatMap { isTrustedDownload($0) ? $0 : nil })
    }

    /// Downloads only ever come from GitHub over HTTPS.
    static func isTrustedDownload(_ url: URL) -> Bool {
        url.scheme == "https" && (url.host == "github.com" || url.host?.hasSuffix(".githubusercontent.com") == true)
    }

    /// True when `candidate` is a higher version than `current` ("0.1.42" > "0.1.9").
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = numbers(candidate), b = numbers(current)
        guard !a.isEmpty else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func numbers(_ version: String) -> [Int] {
        let core = version.split(separator: "-").first.map(String.init) ?? version
        return core.split(separator: ".").compactMap { Int($0) }
    }

    /// The hash in a `shasum -a 256` line ("<hex>  <file>").
    static func checksum(from text: String) -> String? {
        guard let first = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let hex = first.lowercased()
        return hex.count == 64 && hex.allSatisfy(\.isHexDigit) ? hex : nil
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The signing team of an app on disk, after checking its signature is intact. Nil team means ad-hoc.
    static func signature(of app: URL) -> (valid: Bool, team: String?) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return (false, nil) }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else { return (false, nil) }
        return (true, team(of: code))
    }

    /// The signing team of the running app.
    static func runningTeam() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return team(of: staticCode)
    }

    private static func team(of code: SecStaticCode) -> String? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Whether a downloaded app may replace this one: same bundle ID, the version that was offered, an intact
    /// signature and, once releases are signed with a Developer ID, the same team as the running app.
    static func checkReplacement(_ app: URL, bundleID: String, version: String, currentTeam: String?) throws {
        guard let bundle = Bundle(url: app), bundle.bundleIdentifier == bundleID else {
            throw UpdateError("The download isn't My Mac.")
        }
        let downloaded = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard downloaded == version else {
            throw UpdateError("The download is version \(downloaded ?? "unknown"), not \(version).")
        }
        let signature = signature(of: app)
        guard signature.valid else { throw UpdateError("The download's signature is broken, so it wasn't installed.") }
        if let currentTeam, signature.team != currentTeam {
            throw UpdateError("The download is signed by someone else, so it wasn't installed.")
        }
    }
}

struct UpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Downloads a file, reporting progress from 0 to 1.
final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private let destination: URL

    private init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    static func fetch(_ url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let download = FileDownload(destination: destination, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withCheckedThrowingContinuation { continuation in
            download.continuation = continuation
            var request = URLRequest(url: url, timeoutInterval: 60)
            request.setValue("MyMac-Updater", forHTTPHeaderField: "User-Agent")
            session.downloadTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Every redirect must stay on GitHub too.
        guard let final = downloadTask.currentRequest?.url, ReleaseUpdates.isTrustedDownload(final),
              (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            finish(.failure(UpdateError("The download didn't come from GitHub.")))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(destination))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }

    private func finish(_ result: Result<URL, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}
