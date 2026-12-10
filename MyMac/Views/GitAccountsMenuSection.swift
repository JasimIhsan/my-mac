import SwiftUI

/// The GitHub accounts in the menu bar panel: click one to switch to it.
struct GitAccountsMenuSection: View {
    @ObservedObject var git: GitAccountsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("GIT ACCOUNT").font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
                Spacer()
                if git.isSwitching { ProgressView().controlSize(.mini) }
            }

            if git.accounts.isEmpty {
                Text("No accounts. Run gh auth login in a terminal.")
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary)
            }
            ForEach(git.accounts) { account in
                Button { Task { await git.switchTo(account) } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: account.isActive ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(account.isActive ? Theme.safe : Theme.textTertiary)
                        Text(account.user).font(.system(size: 12, weight: account.isActive ? .semibold : .regular))
                        if account.host != "github.com" {
                            Text(account.host).font(Theme.caption).foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(git.isSwitching)
            }

            if let active = git.active, !git.identity.email.isEmpty {
                Text("Commits as \(git.identity.name) · \(git.identity.email)")
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                if git.savedIdentity(for: active) != git.identity {
                    Button("Remember this commit identity for \(active.user)") { git.rememberIdentity(for: active) }
                        .buttonStyle(.plain).font(Theme.caption).foregroundStyle(Theme.accent)
                }
            }
            if let message = git.errorMessage {
                Text(message).font(Theme.caption).foregroundStyle(Theme.danger)
            }
        }
        .onAppear { Task { await git.refresh() } }
        // A switch made elsewhere while the panel is open.
        .onChange(of: git.accounts) { _ in Task { await git.refresh() } }
    }
}
