import SwiftUI

/// Lists exactly what will be removed. Danger items need a typed confirmation.
struct ConfirmationSheet: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    /// Everything offered for removal; the user can untick items, and only ticked ones are removed.
    let candidates: [CleanItem]
    @State private var unchecked = Set<String>()
    @State private var dryRun = true
    @State private var typed = ""
    @State private var authenticating = false
    @State private var authError: String?

    static let confirmationWord = "DELETE"

    init(items: [CleanItem]) { candidates = items }

    private var items: [CleanItem] { candidates.filter { !unchecked.contains($0.id) } }
    private var allChecked: Bool { unchecked.isEmpty }

    private var total: Int64 { items.reduce(0) { $0 + $1.size } }
    private var dangerItems: [CleanItem] { items.filter { $0.risk == .danger } }
    private var needsTyping: Bool { !dryRun && !dangerItems.isEmpty }
    private var canProceed: Bool { !items.isEmpty && !authenticating && (!needsTyping || typed == Self.confirmationWord) }
    private var hasFiles: Bool { items.contains(where: \.isFileDeletion) }
    private var hasCommands: Bool { items.contains(where: { !$0.isFileDeletion }) }
    /// Anything that can't be undone from the Trash needs Touch ID or the password.
    private func needsAuthentication(useTrash: Bool) -> Bool {
        !dryRun && ((hasFiles && !useTrash) || hasCommands)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                IconChip(systemName: dryRun ? "eye" : "trash", color: dryRun ? Theme.accent : Theme.danger, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 18, weight: .bold)).lineLimit(2)
                    Text(summary).font(Theme.body).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(ByteFormat.string(total)).font(Theme.number(22)).foregroundStyle(Theme.accentGradient)
                    Text("\(items.count) of \(candidates.count) selected").font(Theme.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(20)

            HStack {
                Button(allChecked ? "Deselect All" : "Select All") {
                    unchecked = allChecked ? Set(candidates.map(\.id)) : []
                }
                .buttonStyle(SecondaryButtonStyle())
                Spacer()
            }
            .padding(.horizontal, 20).padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(groupedIDs, id: \.self) { cleanerID in
                        let group = candidates.filter { $0.cleanerID == cleanerID }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Circle().fill(Theme.color(forCategory: cleanerID)).frame(width: 7, height: 7)
                                Text((model.cleaner(cleanerID)?.name ?? cleanerID).uppercased())
                                    .font(Theme.overline).tracking(0.6).foregroundStyle(Theme.textSecondary)
                            }
                            VStack(spacing: 0) {
                                ForEach(Array(group.enumerated()), id: \.element.id) { index, item in
                                    if index > 0 { Rectangle().fill(Theme.stroke).frame(height: 1) }
                                    HStack(alignment: .top, spacing: 10) {
                                        CheckCircle(isOn: !unchecked.contains(item.id)) {
                                            if unchecked.contains(item.id) { unchecked.remove(item.id) } else { unchecked.insert(item.id) }
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name).font(.system(size: 12.5, weight: .medium))
                                            Text(target(item)).font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(Theme.textSecondary)
                                                .textSelection(.enabled).lineLimit(3)
                                        }
                                        Spacer()
                                        RiskBadge(risk: item.risk)
                                        Text(item.sizeText).font(Theme.number(12.5, weight: .semibold))
                                            .frame(minWidth: 70, alignment: .trailing)
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .opacity(unchecked.contains(item.id) ? 0.45 : 1)
                                }
                            }
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 12)
            }

            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $dryRun) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Dry run").font(Theme.headline)
                        Text("Only log what would be removed.").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                    }
                }
                .toggleStyle(.switch)

                if let authNote {
                    Label(authNote, systemImage: "touchid").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
                if let authError {
                    Label(authError, systemImage: "exclamationmark.triangle.fill")
                        .font(Theme.caption).foregroundStyle(Theme.danger)
                }

                if needsTyping {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("\(dangerItems.count) item(s) are marked Danger and can't be recovered (for example Docker volumes).",
                              systemImage: "exclamationmark.octagon.fill")
                            .font(Theme.caption.weight(.medium)).foregroundStyle(Theme.danger)
                        TextField("Type \(Self.confirmationWord) to confirm", text: $typed)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 260)
                    }
                    .padding(12)
                    .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                HStack(spacing: 10) {
                    Spacer()
                    if authenticating { ProgressView().controlSize(.small) }
                    Button("Cancel", role: .cancel) { dismiss() }
                        .buttonStyle(SecondaryButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    if dryRun {
                        Button("Simulate") { proceed(useTrash: settings.useTrash) }
                            .buttonStyle(PrimaryButtonStyle())
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canProceed)
                    } else if hasFiles {
                        Button("Delete Permanently…") { proceed(useTrash: false) }
                            .buttonStyle(PrimaryButtonStyle(tint: Theme.danger))
                            .disabled(!canProceed)
                            .help("Removes the files for good. Asks for Touch ID or your password.")
                        Button("Move to Trash") { proceed(useTrash: true) }
                            .buttonStyle(PrimaryButtonStyle(tint: Theme.accent))
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canProceed)
                            .help("Files stay recoverable until you empty the Trash.")
                    } else {
                        Button("Remove…") { proceed(useTrash: true) }
                            .buttonStyle(PrimaryButtonStyle(tint: Theme.danger))
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canProceed)
                    }
                }
            }
            .padding(20)
            .background(Theme.card)
            .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
        }
        .frame(width: 660, height: 580)
        .background(Theme.background)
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
        return candidates.map(\.cleanerID).filter { seen.insert($0).inserted }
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
