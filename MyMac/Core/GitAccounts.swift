import Foundation

/// A GitHub account the GitHub CLI (`gh`) is signed in to.
struct GitAccount: Identifiable, Equatable {
    let host: String
    let user: String
    let isActive: Bool
    var id: String { "\(host)/\(user)" }
}

/// The name and email Git puts on commits.
struct GitIdentity: Equatable {
    var name: String
    var email: String
}

enum GitAccounts {
    static var hostsFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/gh/hosts.yml")
    }

    /// Reads the account names from gh's hosts.yml. No network access, and tokens are ignored.
    static func parse(_ yaml: String) -> [GitAccount] {
        var accounts: [GitAccount] = []
        var host = ""
        var users: [String] = []
        var active = ""
        var inUsers = false
        var childIndent: Int?
        var nameIndent: Int?

        func flush() {
            accounts += users.map { GitAccount(host: host, user: $0, isActive: $0 == active) }
            users = []
            active = ""
            inUsers = false
            childIndent = nil
            nameIndent = nil
        }

        for line in yaml.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = line.prefix { $0 == " " }.count
            let parts = trimmed.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            let key = String(parts[0])
            let value = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""

            if indent == 0 {
                flush()
                host = key
                continue
            }
            if childIndent == nil { childIndent = indent }

            if indent == childIndent {
                inUsers = key == "users"
                if key == "user" { active = value }
            } else if inUsers {
                // The first level under "users" holds the account names.
                if nameIndent == nil { nameIndent = indent }
                if indent == nameIndent { users.append(key) }
            }
        }
        flush()
        return accounts
    }
}
