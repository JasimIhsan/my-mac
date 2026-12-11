import SwiftUI

@MainActor private func awakeStatus(_ awake: KeepAwakeModel) -> String {
    guard awake.isActive else { return "Your Mac sleeps as usual." }
    guard let end = awake.endsAt else { return "Awake until you turn it off." }
    return "Awake until \(end.formatted(date: .omitted, time: .shortened))."
}

/// One button per length; the chosen one is highlighted while on.
private struct DurationButtons: View {
    @ObservedObject var awake: KeepAwakeModel
    var compact = false

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: compact ? 3 : 6), spacing: 6) {
            ForEach(KeepAwakeModel.durations, id: \.label) { duration in
                let selected = awake.isActive && awake.minutes == duration.minutes
                Button { awake.start(minutes: duration.minutes) } label: {
                    Text(duration.label)
                        .font(.system(size: compact ? 11 : 12, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: compact ? 22 : Theme.controlHeight)
                        .foregroundStyle(selected ? Color.white : Theme.textPrimary)
                        .background(selected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.card),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.stroke))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Stop the Mac sleeping during long builds, downloads or presentations.
struct KeepAwakeView: View {
    @ObservedObject var awake: KeepAwakeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Keep Awake", subtitle: "Stop your Mac sleeping during long builds, downloads or calls.",
                       icon: "cup.and.saucer.fill", color: Theme.caution) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        IconChip(systemName: awake.isActive ? "cup.and.saucer.fill" : "moon.zzz.fill",
                                 color: awake.isActive ? Theme.caution : Theme.textSecondary, size: 44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(awake.isActive ? "Keeping your Mac awake" : "Off").font(Theme.headline)
                            Text(awakeStatus(awake)).font(Theme.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Button(awake.isActive ? "Turn Off" : "Turn On") { awake.toggle() }
                            .buttonStyle(PrimaryButtonStyle())
                    }
                    .card(padding: 16)

                    if let message = awake.message {
                        Text(message).font(Theme.caption).foregroundStyle(Theme.caution)
                    }
                    DurationButtons(awake: awake)

                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Keep the screen on too", isOn: $awake.keepDisplayOn)
                        Toggle("Turn on when My Mac starts", isOn: $awake.startAtLaunch)
                        Toggle("Turn off when the battery reaches \(KeepAwakeModel.lowBattery)%",
                               isOn: $awake.stopOnLowBattery)
                    }
                    .toggleStyle(.checkbox)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card(padding: 16)

                    Text("The menu bar icon turns into a cup while this is on. Closing the lid still puts the Mac to sleep.")
                        .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
            }
        }
    }
}

/// Keep Awake in the menu bar panel: a switch and the lengths.
struct KeepAwakeMenuSection: View {
    @ObservedObject var awake: KeepAwakeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("KEEP AWAKE").font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
                Spacer()
                Toggle("Keep awake", isOn: Binding(get: { awake.isActive }, set: { _ in awake.toggle() }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            DurationButtons(awake: awake, compact: true)
            if awake.isActive || awake.message != nil {
                Text(awake.message ?? awakeStatus(awake)).font(Theme.caption).foregroundStyle(Theme.textSecondary)
            }
        }
    }
}
