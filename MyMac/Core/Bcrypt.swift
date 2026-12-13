import Foundation

/// bcrypt password hashes, made by the `htpasswd` tool that comes with macOS.
/// The password is passed on standard input, so it never shows up in the process list or the log.
enum Bcrypt {
    static let costRange = 4...15
    /// bcrypt ignores everything after this many bytes.
    static let maxBytes = 72
    private static let tool = "/usr/sbin/htpasswd"

    static func hash(_ password: String, cost: Int = 10) throws -> String {
        try check(password)
        let cost = min(max(cost, costRange.lowerBound), costRange.upperBound)
        let (status, output) = try run(["-niBC", String(cost), "x"], password: password)
        guard status == 0, let line = output.split(separator: "\n").first, line.hasPrefix("x:$2y$") else {
            throw DevToolError("Couldn't make the hash.")
        }
        // $2y$ and $2b$ are the same algorithm; $2b$ is what Node and most libraries expect.
        return "$2b$" + line.dropFirst("x:$2y$".count)
    }

    static func matches(_ password: String, hash: String) throws -> Bool {
        try check(password)
        let hash = hash.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hash.range(of: #"^\$2[aby]\$\d{2}\$[./A-Za-z0-9]{53}$"#, options: .regularExpression) != nil else {
            throw DevToolError("That isn't a bcrypt hash.")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("mymac-bcrypt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        // htpasswd only reads the $2y$ spelling.
        let line = "x:$2y$" + hash.dropFirst(4) + "\n"
        guard FileManager.default.createFile(atPath: file.path, contents: Data(line.utf8),
                                             attributes: [.posixPermissions: 0o600]) else {
            throw DevToolError("Couldn't create a temporary file.")
        }
        let (status, _) = try run(["-vi", file.path, "x"], password: password)
        // 3 is htpasswd's "wrong password".
        guard status == 0 || status == 3 else { throw DevToolError("Couldn't check the hash.") }
        return status == 0
    }

    private static func check(_ password: String) throws {
        if password.isEmpty { throw DevToolError("Type some text first.") }
        if password.contains(where: \.isNewline) { throw DevToolError("The text must be a single line.") }
        // htpasswd refuses longer input.
        if password.utf8.count > 255 { throw DevToolError("The text is too long.") }
    }

    private static func run(_ arguments: [String], password: String) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data((password + "\n").utf8))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
