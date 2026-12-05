import SwiftUI

/// Lists exactly what will be removed. Danger items need a typed confirmation.
struct ConfirmationSheet: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    let items: [CleanItem]
    @State private var dryRun = true
    @State private var typed = ""

    static let confirmationWord = "DELETE"

    private var total: Int64 { items.reduce(0) { $0 + $1.size } }
    private var dangerItems: [CleanItem] { items.filter { $0.risk == .danger } }
    private var needsTyping: Bool { !dryRun && !dangerItems.isEmpty }
    private var canProceed: Bool { !needsTyping || typed == Self.confirmationWord }
    private var hasFiles: Bool { items.contains(where: \.isFileDeletion) }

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
                Button(buttonTitle, role: dryRun ? nil : .destructive) {
                    model.performClean(items, dryRun: dryRun)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canProceed)
            }
        }
        .padding(20)
        .frame(width: 640, height: 560)
        .onAppear { dryRun = settings.dryRun }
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
            s += settings.useTrash
                ? " Files are moved to the Trash (empty it to get the space back)."
                : " Files are deleted permanently."
        }
        if items.contains(where: { !$0.isFileDeletion }) {
            s += " Some items are removed by running their tool's own command (shown below)."
        }
        return s
    }

    private var buttonTitle: String {
        if dryRun { return "Simulate" }
        return hasFiles && settings.useTrash ? "Move to Trash" : "Delete"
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
