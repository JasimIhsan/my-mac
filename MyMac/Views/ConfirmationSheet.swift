import SwiftUI

/// Lists exactly what will be removed. Danger items need a typed confirmation.
struct ConfirmationSheet: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    let items: [CleanItem]
    @State private var dryRun = true
    @State private var typed = ""
    @State private var authenticating = false
    @State private var authError: String?

    static let confirmationWord = "DELETE"

    private var total: Int64 { items.reduce(0) { $0 + $1.size } }
    private var dangerItems: [CleanItem] { items.filter { $0.risk == .danger } }
    private var needsTyping: Bool { !dryRun && !dangerItems.isEmpty }
    private var canProceed: Bool { !authenticating && (!needsTyping || typed == Self.confirmationWord) }
    private var hasFiles: Bool { items.contains(where: \.isFileDeletion) }
    private var hasCommands: Bool { items.contains(where: { !$0.isFileDeletion }) }
    /// Anything that can't be undone from the Trash needs Touch ID or the password.
    private func needsAuthentication(useTrash: Bool) -> Bool {
        !dryRun && ((hasFiles && !useTrash) || hasCommands)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title2.bold())
            Text(summary).foregroundStyle(.secondary)

            List {
                ForEach(groupedIDs, id: \.self) { cleanerID in
                    Section(model.cleaner(cleanerID)?.name ?? cleanerID) {
                        ForEach(items.filter { $0.cleanerID == cleanerID }) { item in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name)
                                    Text(target(item)).font(.caption.monospaced()).foregroundStyle(.secondary)
                                        .textSelection(.enabled).lineLimit(3)
                                }
                                Spacer()
                                Text(item.sizeText).monospacedDigit()
                                RiskBadge(risk: item.risk)
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 220)

            Toggle("Dry run (only log what would be removed)", isOn: $dryRun)

            if let authNote {
                Label(authNote, systemImage: "touchid")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let authError {
                Label(authError, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.red)
            }

            if needsTyping {
                VStack(alignment: .leading, spacing: 6) {
                    Label("\(dangerItems.count) item(s) are marked Danger and can't be recovered (for example Docker volumes).",
                          systemImage: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                    TextField("Type \(Self.confirmationWord) to confirm", text: $typed)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if authenticating { ProgressView().controlSize(.small) }
                if dryRun {
                    Button("Simulate") { proceed(useTrash: settings.useTrash) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canProceed)
                } else if hasFiles {
                    Button("Delete Permanently…") { proceed(useTrash: false) }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(!canProceed)
                        .help("Removes the files for good. Asks for Touch ID or your password.")
                    Button("Move to Trash") { proceed(useTrash: true) }
                        .buttonStyle(.borderedProminent)
                        .tint(.accentColor)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canProceed)
                        .help("Files stay recoverable until you empty the Trash.")
                } else {
                    Button("Remove…") { proceed(useTrash: true) }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canProceed)
                }
            }
        }
        .padding(20)
        .frame(width: 640, height: 560)
        .onAppear { dryRun = settings.dryRun }
        .onChange(of: dryRun) { _ in authError = nil }
    }

    private var authNote: String? {
        guard !dryRun else { return nil }
        if hasCommands {
            return "Tool commands remove things directly, not to the Trash, so you'll confirm with Touch ID or your password."
        }
        return "Delete Permanently can't be undone and asks for Touch ID or your password."
    }

    private func proceed(useTrash: Bool) {
        let (items, dryRun) = (items, dryRun)
        guard needsAuthentication(useTrash: useTrash) else {
            model.performClean(items, dryRun: dryRun, useTrash: useTrash)
            return
        }
        authError = nil
        authenticating = true
        Task { @MainActor in
            let size = ByteFormat.string(total)
            let outcome = await Authenticator.confirm(
                reason: "permanently remove \(items.count == 1 ? items[0].name : "\(items.count) items") (\(size))")
            authenticating = false
            switch outcome {
            case .approved:
                model.performClean(items, dryRun: dryRun, useTrash: useTrash)
            case .cancelled:
                authError = "Not confirmed, so nothing was removed."
            case .unavailable(let message):
                authError = "Couldn't confirm your identity: \(message)"
            }
        }
    }

    private var title: String {
        let what = items.count == 1 ? "“\(items[0].name)”" : "\(items.count) items"
        return dryRun ? "Simulate removing \(what)?" : "Remove \(what)?"
    }

    private var groupedIDs: [String] {
        var seen = Set<String>()
        return items.map(\.cleanerID).filter { seen.insert($0).inserted }
    }

    private var summary: String {
        var s = (dryRun ? "Would free " : "Frees ") + ByteFormat.string(total) + "."
        if hasFiles {
            s += dryRun
                ? (settings.useTrash ? " Files would go to the Trash." : " Files would be deleted permanently.")
                : " Move to Trash keeps files recoverable until you empty it; Delete Permanently frees the space now."
        }
        if items.contains(where: { !$0.isFileDeletion }) {
            s += " Some items are removed by running their tool's own command (shown below)."
        }
        return s
    }

    private func target(_ item: CleanItem) -> String {
        switch item.action {
        case .delete(let url):
            return AppSettings.abbreviate(url)
        case .deletePaths(let urls):
            return urls.map(AppSettings.abbreviate).joined(separator: "\n")
        case let .shell(tool, args, fallback, _):
            let cmd = ([tool] + args).map(ShellRunner.quote).joined(separator: " ")
            return fallback.map { "\(cmd)  (or delete \(AppSettings.abbreviate($0)) if \(tool) isn't installed)" } ?? cmd
        }
    }
}
