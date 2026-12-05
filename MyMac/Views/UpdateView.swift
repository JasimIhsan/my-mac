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
                .foregroundStyle(updater.isAvailable ? Color.accentColor : Color.primary)
        }
        .help(updater.isAvailable ? "An update is ready: build and install it" : "Check for updates")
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
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Update My Mac").font(.title2.bold())
                    Text("Version \(UpdaterModel.version) · \(updater.installedDescription)")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }

            GroupBox {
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
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            statusView
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack {
                Button("Show Log") { openWindow(id: "log") }
                Spacer()
                Button("Close") { updater.showSheet = false }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isInstalling)
                Button("Check Again") { updater.check() }
                    .disabled(updater.isBusy)
                Button(updateTitle) { updater.update() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(updater.isBusy || updater.sourceURL == nil || isNoSource)
            }
        }
        .padding(20)
        .frame(width: 560, height: 480)
    }

    @ViewBuilder private var statusView: some View {
        switch updater.status {
        case .idle, .checking:
            HStack { ProgressView().controlSize(.small); Text("Checking the source folder…") }
        case .upToDate:
            Label("My Mac is up to date with its source folder.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .available:
            VStack(alignment: .leading, spacing: 8) {
                Label(availableTitle, systemImage: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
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
                Label(message, systemImage: "folder.badge.questionmark").foregroundStyle(.orange)
                Button("Choose Source Folder…") { chooseSource() }
            }
        case .updating(let step):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(UpdaterModel.Step.allCases) { s in
                    HStack(spacing: 8) {
                        if s.rawValue < step.rawValue {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        } else if s == step {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "circle").foregroundStyle(.tertiary)
                        }
                        Text(s.title).foregroundStyle(s.rawValue > step.rawValue ? .secondary : .primary)
                    }
                }
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red).lineLimit(6)
        }
    }

    private var isInstalling: Bool { updater.status == .updating(.install) }
    private var isNoSource: Bool {
        if case .noSource = updater.status { return true }
        return false
    }

    private var updateTitle: String {
        switch updater.status {
        case .upToDate: return "Rebuild Anyway"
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
