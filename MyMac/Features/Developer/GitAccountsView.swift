import AppKit
import SwiftUI

/// Manage the GitHub CLI accounts: switch, set each one's commit name and email, add and remove.
struct GitAccountsView: View {
    @ObservedObject var git: GitAccountsModel
    @State private var removing: GitAccount?
    @State private var showAddHelp = false

    private static let loginCommand = "gh auth login"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageIntro("Switch between GitHub accounts, and set the name and email each one commits with.") {
                Button { addAccount() } label: { Label("Add Account…", systemImage: "plus") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(!git.ghInstalled)
            }
            if let message = git.errorMessage {
                Banner(style: .error, title: "Something went wrong", message: message)
                    .padding(.horizontal, Theme.margin).padding(.bottom, 12)
            }
            if showAddHelp {
                Banner(style: .info, title: "Finish signing in from Terminal",
                       message: "“\(Self.loginCommand)” is on your clipboard. Paste it in Terminal, press Return and follow "
                           + "the steps. The new account appears here by itself.",
                       onDismiss: { showAddHelp = false })
                    .padding(.horizontal, Theme.margin).padding(.bottom, 12)
            }
            if git.accounts.isEmpty && !git.ghInstalled {
                MissingToolView(command: "gh", feature: "Adding and switching GitHub accounts") { Task { await git.refresh() } }
            } else if git.accounts.isEmpty {
                EmptyState(icon: "person.crop.circle.badge.questionmark", title: "No GitHub accounts",
                           message: "Click Add Account to sign in with the GitHub CLI (gh).")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !git.identity.email.isEmpty {
                            Text("Commits are made as \(git.identity.name) · \(git.identity.email)")
                                .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                        }
                        ForEach(git.accounts) { account in
                            GitAccountCard(git: git, account: account) { removing = account }
                        }
                    }
                    .padding(.horizontal, Theme.margin).padding(.bottom, 20)
                }
            }
        }
        .task { await git.refresh() }
        // Picks up switches and sign-ins made in a terminal.
        .onChange(of: git.accounts) { _ in Task { await git.refresh() } }
        .confirmationDialog("Remove \(removing?.user ?? "this account")?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { account in
            Button("Remove Account", role: .destructive) { Task { await git.remove(account) } }
        } message: { account in
            Text("This signs \(account.user) out of the GitHub CLI on this Mac. The account on \(account.host) isn't touched.")
        }
    }

    private func addAccount() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.loginCommand, forType: .string)
        showAddHelp = true
        if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            NSWorkspace.shared.openApplication(at: terminal, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

private struct GitAccountCard: View {
    @ObservedObject var git: GitAccountsModel
    let account: GitAccount
    let remove: () -> Void
    @State private var name = ""
    @State private var email = ""

    private var saved: GitIdentity? { git.savedIdentity(for: account) }
    private var canSave: Bool {
        let n = name.trimmingCharacters(in: .whitespaces), e = email.trimmingCharacters(in: .whitespaces)
        return !n.isEmpty && !e.isEmpty && saved != GitIdentity(name: n, email: e)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconChip(systemName: "person.fill", color: account.isActive ? Theme.safe : Theme.textSecondary, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.user).font(.system(size: 14, weight: .semibold))
                    Text(account.host).font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
                if account.isActive { Pill(text: "Active", color: Theme.safe) }
                Spacer()
                if !account.isActive {
                    Button("Switch") { Task { await git.switchTo(account) } }
                        .buttonStyle(PrimaryButtonStyle())
                }
                Button("Remove…", action: remove)
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.danger))
            }
            HStack(spacing: 8) {
                TextField("Commit name", text: $name).textFieldStyle(.roundedBorder)
                TextField("Commit email", text: $email).textFieldStyle(.roundedBorder)
                Button("Save") { Task { await git.saveIdentity(GitIdentity(name: name, email: email), for: account) } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(!canSave)
            }
            if saved == nil {
                Text(account.isActive ? "Not saved yet. Save to restore this name and email whenever you switch back."
                                      : "No commit identity saved: switching keeps the current name and email.")
                    .font(Theme.caption).foregroundStyle(Theme.textTertiary)
            }
        }
        .disabled(git.isSwitching)
        .card(padding: 14)
        .onAppear(perform: fill)
        // The current identity loads a moment after the page opens.
        .onChange(of: git.identity) { _ in if name.isEmpty && email.isEmpty { fill() } }
    }

    private func fill() {
        let identity = saved ?? (account.isActive ? git.identity : nil)
        name = identity?.name ?? ""
        email = identity?.email ?? ""
    }
}
