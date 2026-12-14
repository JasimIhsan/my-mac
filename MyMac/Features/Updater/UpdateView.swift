import AppKit
import SwiftUI

/// Toolbar button: shows a badge when the source folder has changes this build doesn't.
struct UpdateToolbarButton: View {
    @ObservedObject var updater: UpdaterModel

    var body: some View {
        Button {
            updater.showSheet = true
            if !updater.isBusy { updater.check() }
        } label: {
            Label("Update", systemImage: updater.isAvailable ? "arrow.down.circle.fill" : "arrow.down.circle")
                .foregroundStyle(updater.isAvailable ? Theme.accent : Color.primary)
        }
        .help(updater.isAvailable ? "A new version of My Mac is ready" : "Check for updates")
    }
}

/// Presents the update sheet on the main window (toolbar items can't host sheets reliably).
struct UpdateSheetHost: ViewModifier {
    @ObservedObject var updater: UpdaterModel
    func body(content: Content) -> some View {
        content.sheet(isPresented: $updater.showSheet) { UpdateSheet(updater: updater) }
    }
}

struct UpdateSheet: View {
    @ObservedObject var updater: UpdaterModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Update My Mac").font(.system(size: 18, weight: .bold))
                    Text(UpdaterModel.channel == .release ? "You have version \(UpdaterModel.version)"
                         : "Version \(UpdaterModel.version) · \(updater.installedDescription)")
                        .font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
            }

            if UpdaterModel.channel == .source { sourceCard }

            statusView
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack(spacing: 10) {
                if AppEnvironment.isDeveloperBuild {
                    Button("Show Log") { openWindow(id: "log") }
                        .buttonStyle(.plain).foregroundStyle(Theme.accent).font(Theme.body)
                }
                Spacer()
                if let release = updater.latestRelease, updater.status == .available {
                    Button("Skip This Version") { updater.skip(release) }
                        .buttonStyle(SecondaryButtonStyle())
                }
                Button(updater.isAvailable ? "Later" : "Close") { updater.showSheet = false }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .disabled(isInstalling)
                if !updater.isAvailable {
                    Button("Check Again") { updater.check() }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(updater.isBusy)
                }
                if UpdaterModel.channel == .source || updater.isAvailable || isReleaseRetry {
                    Button(updateTitle) { updater.update() }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                        .disabled(updater.isBusy || isNoSource)
                }
            }
        }
        .padding(22)
        .frame(width: 560, height: 480)
        .background(Theme.background)
    }

    private var sourceCard: some View {
            VStack {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Source folder") {
                        Text(updater.sourceURL.map(AppSettings.abbreviate) ?? "Not set")
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    }
                    if !updater.sourceHead.isEmpty {
                        LabeledContent("Latest source") {
                            Text(String(updater.sourceHead.prefix(7)) + (updater.hasLocalEdits ? " + uncommitted edits" : ""))
                        }
                    }
                    if let checked = updater.lastChecked {
                        LabeledContent("Checked") { Text(DateText.relative(checked)) }
                    }
                }
                .font(Theme.body)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .card(padding: 12)
    }

    @ViewBuilder private var statusView: some View {
        switch updater.status {
        case .idle, .checking:
            HStack {
                ProgressView().controlSize(.small)
                Text(UpdaterModel.channel == .release ? "Checking for a new version…" : "Checking the source folder…")
            }
        case .upToDate:
            Label(UpdaterModel.channel == .release ? "You have the latest version of My Mac."
                                                   : "My Mac is up to date with its source folder.",
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.safe)
        case .available where updater.latestRelease != nil:
            if let release = updater.latestRelease { releaseView(release) }
        case .available:
            VStack(alignment: .leading, spacing: 8) {
                Label(availableTitle, systemImage: "arrow.down.circle.fill").foregroundStyle(Theme.accent)
                if !updater.newCommits.isEmpty {
                    List(updater.newCommits, id: \.self) { line in
                        Text(line).font(.callout.monospaced()).lineLimit(1).truncationMode(.tail)
                    }
                    .frame(minHeight: 90)
                }
                Text("Updating builds the app (this takes a minute or two), replaces it and relaunches it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .noSource(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label(message, systemImage: "folder.badge.questionmark").foregroundStyle(Theme.caution)
                Button("Choose Source Folder…") { chooseSource() }.buttonStyle(SecondaryButtonStyle())
            }
        case .updating(let step):
            let current = updater.steps.firstIndex(of: step) ?? 0
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(updater.steps.enumerated()), id: \.element) { index, s in
                    HStack(spacing: 8) {
                        if index < current {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.safe)
                        } else if s == step {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "circle").foregroundStyle(.tertiary)
                        }
                        Text(s.title).foregroundStyle(index > current ? .secondary : .primary)
                    }
                }
                if step == .download {
                    ProgressView(value: updater.downloadProgress).frame(maxWidth: 300)
                }
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.danger).lineLimit(6)
        }
    }

    private var isInstalling: Bool { updater.status == .updating(.install) }
    private var isReleaseRetry: Bool {
        if case .failed = updater.status { return updater.latestRelease != nil }
        return false
    }

    private func releaseView(_ release: ReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("My Mac \(release.version) is available", systemImage: "arrow.down.circle.fill")
                .foregroundStyle(Theme.accent).font(Theme.headline)
            if !release.notes.isEmpty {
                ScrollView {
                    Text(Self.notes(release.notes))
                        .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.inset))
            }
            HStack {
                Text("\(ByteFormat.string(release.dmgSize)) download. Your settings and history stay as they are.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let page = release.pageURL {
                    Link("Release page", destination: page).font(.caption)
                }
            }
        }
    }

    private static func notes(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }
    private var isNoSource: Bool {
        if case .noSource = updater.status { return true }
        return false
    }

    private var updateTitle: String {
        switch updater.status {
        case .upToDate: return UpdaterModel.channel == .release ? "Update" : "Rebuild Anyway"
        case .failed: return "Try Again"
        default: return "Update"
        }
    }

    private var availableTitle: String {
        var parts: [String] = []
        if updater.remoteBehind > 0 { parts.append("\(updater.remoteBehind) new commit\(updater.remoteBehind == 1 ? "" : "s") to pull") }
        let local = updater.newCommits.count - updater.remoteBehind
        if local > 0 { parts.append("\(local) commit\(local == 1 ? "" : "s") newer than this build") }
        if updater.hasLocalEdits { parts.append("uncommitted edits") }
        if parts.isEmpty { return "A new build is available." }
        return "Update available: " + parts.joined(separator: ", ") + "."
    }

    private func chooseSource() {
        if let url = UpdaterModel.pickSourceFolder() {
            updater.sourceURL = url
            updater.check()
        }
    }
}

extension UpdaterModel {
    /// Asks for the folder that contains project.yml.
    static func pickSourceFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose the My Mac source folder (it contains project.yml)."
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard isSourceFolder(url) else {
            let alert = NSAlert()
            alert.messageText = "That isn't the My Mac source folder"
            alert.informativeText = "Choose the folder that contains project.yml and the MyMac folder."
            alert.runModal()
            return nil
        }
        return url
    }
}
