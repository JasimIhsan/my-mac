import SwiftUI

extension ClosedLid {
    @MainActor static func statusText(_ lid: ClosedLidModel) -> String {
        if lid.isWorking { return "Working…" }
        guard lid.isOn else { return "Closing the lid puts your Mac to sleep." }
        guard let end = lid.endsAt else { return "Keeps running with the lid closed." }
        return "Keeps running until \(end.formatted(date: .omitted, time: .shortened))."
    }
}

/// The lid card on the Keep Awake page.
struct ClosedLidCard: View {
    @ObservedObject var lid: ClosedLidModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                IconChip(systemName: "laptopcomputer", color: lid.isOn ? Theme.caution : Theme.textSecondary, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Stay awake with the lid closed").font(Theme.headline)
                    Text(ClosedLid.statusText(lid)).font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if lid.isWorking { ProgressView().controlSize(.small) }
                Toggle("Stay awake with the lid closed", isOn: Binding(get: { lid.isOn }, set: { _ in lid.toggle() }))
                    .toggleStyle(.switch).labelsHidden()
                    .disabled(lid.isWorking)
            }
            Picker("Turn off after", selection: $lid.minutes) {
                ForEach(KeepAwakeModel.durations, id: \.label) { Text($0.label).tag($0.minutes) }
            }
            .fixedSize()
            .disabled(lid.isOn || lid.isWorking)
            if lid.leftOver {
                HStack {
                    Text("Sleep is currently switched off on this Mac.").font(Theme.caption).foregroundStyle(Theme.caution)
                    Button("Restore Normal Sleep") { Task { await lid.restoreSleep() } }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(lid.isWorking)
                }
            }
            if let message = lid.message {
                Text(message).font(Theme.caption).foregroundStyle(Theme.caution)
            }
            passwordRow
            Text("It turns off by itself if you quit My Mac or the "
                 + "battery reaches \(ClosedLid.lowBattery)%. A closed Mac in a bag can get hot, so don't leave it "
                 + "covered for long.")
                .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: 18)
        .task { await lid.refresh() }
    }

    private var passwordRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(lid.passwordFree ? "Switches without your password" : "Asks for your password every time")
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                Text(lid.passwordFree
                     ? "My Mac added a macOS rule that only allows turning lid sleep on and off."
                     : "Enter it once to let My Mac turn lid sleep on and off without asking. Other apps you run "
                       + "could change that one setting too.")
                    .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if lid.passwordFree {
                Button("Remove") { Task { await lid.requirePasswordAgain() } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(lid.isOn || lid.isWorking)
                    .help(lid.isOn ? "Turn lid-closed mode off first" : "Asks for your password")
            } else {
                Button("Stop Asking…") { Task { await lid.allowWithoutPassword() } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(lid.isWorking)
            }
        }
    }
}
