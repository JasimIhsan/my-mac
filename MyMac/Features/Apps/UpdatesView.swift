import AppKit
import SwiftUI

/// Outdated Homebrew packages, global npm packages and Rust, with one-click updates.
struct UpdatesView: View {
    @ObservedObject var model: UpdatesModel
    /// The packages an "Update All" is asking about.
    @State private var confirming: [OutdatedPackage] = []

    private var updatable: [OutdatedPackage] { model.packages.filter { !$0.pinned } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageIntro("Newer versions of the developer tools you have installed with Homebrew, npm and Rust.") {
                HStack(spacing: 8) {
                    if !model.queued.isEmpty {
                        Button("Stop After This One") { model.cancelQueued() }.buttonStyle(SecondaryButtonStyle())
                    }
                    Button { Task { await model.check() } } label: { Label("Check Again", systemImage: "arrow.clockwise") }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(model.isBusy)
                }
            }
            if model.isChecking {
                EmptyState(icon: "arrow.up.circle", title: "Checking for updates…",
                           message: "This can take a minute.", loading: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if model.checkedAt != nil && !model.available.isEmpty && !model.missing.isEmpty {
                            Label("Not checked because they aren't installed: "
                                  + model.missing.compactMap { ToolCatalog.name(for: $0) }.joined(separator: ", ") + ".",
                                  systemImage: "info.circle")
                                .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                        }
                        ForEach(model.problems, id: \.self) { problem in
                            Banner(style: .warning, title: "Incomplete check", message: problem)
                        }
                        if model.checkedAt != nil && model.available.isEmpty {
                            MissingToolView(command: "brew", feature: "Checking for tool updates") {
                                Task { await model.check() }
                            }
                        } else if model.packages.isEmpty && model.checkedAt != nil && model.problems.isEmpty {
                            Label("Everything is up to date.", systemImage: "checkmark.circle.fill")
                                .font(Theme.headline).foregroundStyle(Theme.safe).padding(.vertical, 8)
                        }
                        ForEach(UpdateSource.allCases, id: \.self) { source in
                            section(source)
                        }
                        installedVersions
                    }
                    .padding(.horizontal, Theme.margin).padding(.bottom, 20)
                }
            }
        }
        .task { if model.checkedAt == nil { await model.check() } }
        .confirmationDialog("Update \(confirming.count) packages?",
                            isPresented: Binding(get: { !confirming.isEmpty }, set: { if !$0 { confirming = [] } })) {
            Button("Update All") { model.update(confirming) }
        } message: {
            Text(confirming.contains { $0.source == .cask }
                 ? "They update one at a time. Apps being updated may quit, so save your work first."
                 : "They update one at a time and this can take a while.")
        }
    }

    @ViewBuilder private func section(_ source: UpdateSource) -> some View {
        let list = model.packages.filter { $0.source == source }
        if !list.isEmpty {
            HStack {
                SectionTitle("\(source.rawValue) · \(list.count)")
                Spacer()
                let ready = list.filter { !$0.pinned }
                if ready.count > 1 {
                    Button("Update All") { confirming = ready }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(ready.allSatisfy { model.queued.contains($0.id) || model.updating == $0.id })
                }
            }
            .padding(.top, 10)
            ForEach(list) { row($0) }
        }
    }

    private func row(_ package: OutdatedPackage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(package.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if package.isMajor {
                    Pill(text: "Big update", color: Theme.caution)
                        .help("A new major version. Some things may work differently.")
                }
                Spacer()
                Text("\(package.installed) → \(package.latest)")
                    .font(Theme.number(12, weight: .medium)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                Group {
                    if model.updating == package.id {
                        ProgressView().controlSize(.small)
                    } else if model.queued.contains(package.id) {
                        Text("Waiting").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                    } else if package.pinned {
                        Text("Pinned").font(Theme.caption).foregroundStyle(Theme.textTertiary)
                    } else {
                        Button("Update") { model.update([package]) }.buttonStyle(SecondaryButtonStyle())
                    }
                }
                .frame(width: 84, height: Theme.controlHeight, alignment: .trailing)
            }
            if let failure = model.failures[package.id] {
                HStack(spacing: 8) {
                    Text(failure).font(Theme.caption).foregroundStyle(Theme.danger).lineLimit(2)
                    Spacer()
                    Button("Copy Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(package.commandLine, forType: .string)
                    }
                    .buttonStyle(LinkButtonStyle())
                    .help("Run it in Terminal if it needs your password")
                }
            }
        }
        .rowCard(vertical: 5)
    }

    @ViewBuilder private var installedVersions: some View {
        if !model.versions.isEmpty {
            SectionTitle("Installed versions")
                .padding(.top, 14)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                ForEach(model.versions) { tool in
                    StatTile(label: tool.name, value: tool.version)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
