import Foundation

/// Lists the GitHub accounts, switches between them, and applies each account's commit name and email.
@MainActor
final class GitAccountsModel: ObservableObject {
    @Published private(set) var accounts: [GitAccount] = []
    /// The global Git commit identity right now.
    @Published private(set) var identity = GitIdentity(name: "", email: "")
    @Published private(set) var isSwitching = false
    @Published private(set) var errorMessage: String?
    /// Whether the GitHub CLI (gh), which signs accounts in and out, is installed.
    @Published private(set) var ghInstalled = true

    var active: GitAccount? { accounts.first(where: \.isActive) }

    private let shell: ShellRunner
    private let defaults: UserDefaults
    private var watcher: Task<Void, Never>?

    init(shell: ShellRunner, defaults: UserDefaults = .standard) {
        self.shell = shell
        self.defaults = defaults
    }

    /// Keeps the list current, including switches made in a terminal. Reads one small file every few seconds.
    func start() {
        guard watcher == nil else { return }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                self?.reload()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func reload() {
        let yaml = (try? String(contentsOf: GitAccounts.hostsFile, encoding: .utf8)) ?? ""
        let latest = GitAccounts.parse(yaml)
        if latest != accounts { accounts = latest }
    }

    func refresh() async {
        let installed = shell.which("gh") != nil
        if installed != ghInstalled { ghInstalled = installed }
        reload()
        let latest = GitIdentity(name: await config("user.name"), email: await config("user.email"))
        if latest != identity { identity = latest }
    }

    func switchTo(_ account: GitAccount) async {
        guard !isSwitching, !account.isActive else { return }
        isSwitching = true
        defer { isSwitching = false }
        errorMessage = nil

        let result = await shell.run("gh", ["auth", "switch", "--hostname", account.host, "--user", account.user], timeout: 30)
        if !result.succeeded {
            errorMessage = "Couldn't switch to \(account.user).\(AppEnvironment.logHint)"
        } else if let saved = savedIdentity(for: account) {
            await apply(saved)
        }
        await refresh()
    }

    /// Signs the account out of the GitHub CLI and forgets its commit identity.
    func remove(_ account: GitAccount) async {
        guard !isSwitching else { return }
        isSwitching = true
        defer { isSwitching = false }
        errorMessage = nil

        let result = await shell.run("gh", ["auth", "logout", "--hostname", account.host, "--user", account.user], timeout: 30)
        if result.succeeded {
            defaults.removeObject(forKey: Self.key(account))
        } else {
            errorMessage = "Couldn't remove \(account.user).\(AppEnvironment.logHint)"
        }
        await refresh()
    }

    private func apply(_ identity: GitIdentity) async {
        for (key, value) in [("user.name", identity.name), ("user.email", identity.email)] {
            if await !shell.run("git", ["config", "--global", key, value], timeout: 10).succeeded {
                errorMessage = "Could not set the commit \(key)."
            }
        }
    }

    // MARK: Commit identities

    private static func key(_ account: GitAccount) -> String { "identity:\(account.id)" }

    func savedIdentity(for account: GitAccount) -> GitIdentity? {
        guard let dict = defaults.dictionary(forKey: Self.key(account)) as? [String: String],
              let name = dict["name"], let email = dict["email"] else { return nil }
        return GitIdentity(name: name, email: email)
    }

    /// Saves the commit name and email for this account. For the active account they take effect right away.
    func saveIdentity(_ new: GitIdentity, for account: GitAccount) async {
        let name = new.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = new.email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !email.isEmpty else { return }
        errorMessage = nil
        defaults.set(["name": name, "email": email], forKey: Self.key(account))
        objectWillChange.send()
        if account.isActive {
            await apply(GitIdentity(name: name, email: email))
            await refresh()
        }
    }

    /// Copies identities saved by the old standalone "Git Account Switcher" app, once.
    /// Returns true the first time it finds any.
    func importFromStandaloneApp() -> Bool {
        let flag = "importedGitAccountSwitcher"
        guard !defaults.bool(forKey: flag),
              let old = defaults.persistentDomain(forName: "local.gitaccountswitcher") else { return false }
        for (key, value) in old where key.hasPrefix("identity:") && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: flag)
        return true
    }

    private func config(_ key: String) async -> String {
        let result = await shell.run("git", ["config", "--global", "--get", key], timeout: 10, quiet: true)
        return result.succeeded ? result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }
}
