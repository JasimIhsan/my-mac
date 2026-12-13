import SwiftUI

/// Stop the Mac sleeping during long builds, downloads or presentations.
struct KeepAwakeView: View {
    @ObservedObject var awake: KeepAwakeModel
    let lid: ClosedLidModel

    private var status: String {
        guard awake.isActive else { return "It sleeps as usual. Turn this on for long downloads, builds or calls." }
        guard let end = awake.endsAt else { return "It stays awake until you turn this off." }
        return "It stays awake until \(end.formatted(date: .omitted, time: .shortened))."
    }

    var body: some View {
        SectionScaffold(title: AppSection.awake.title) {
            EmptyView()
        } content: {
            ScrollView {
                VStack(spacing: 16) {
                    mainCard
                    ClosedLidCard(lid: lid)
                }
                .padding(Theme.margin)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var mainCard: some View {
        VStack(spacing: 16) {
            Button { awake.toggle() } label: {
                Image(systemName: awake.isActive ? "cup.and.saucer.fill" : "moon.zzz.fill")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(awake.isActive ? .white : Theme.textSecondary)
                    .frame(width: 84, height: 84)
                    .background(Circle().fill(awake.isActive ? Theme.caution : Theme.inset))
                    .overlay(Circle().strokeBorder(Theme.stroke))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(awake.isActive ? "Turn Keep Awake off" : "Turn Keep Awake on")

            VStack(spacing: 4) {
                Text(awake.isActive ? "Your Mac is staying awake" : "Keep your Mac awake").font(Theme.title)
                Text(status).font(Theme.body).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            }

            Button(awake.isActive ? "Turn Off" : "Turn On") { awake.toggle() }
                .buttonStyle(PrimaryButtonStyle(large: true))

            if let message = awake.message {
                Text(message).font(Theme.caption).foregroundStyle(Theme.caution)
            }

            VStack(spacing: 8) {
                Text("Or pick how long").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(KeepAwakeModel.durations, id: \.label) { duration in
                        DurationChip(title: duration.label,
                                     selected: awake.isActive && awake.minutes == duration.minutes) {
                            awake.start(minutes: duration.minutes)
                        }
                    }
                }
                .frame(maxWidth: 380)
            }

            Rectangle().fill(Theme.stroke).frame(height: 1)

            VStack(alignment: .leading, spacing: 10) {
                Toggle("Keep the screen on too", isOn: $awake.keepDisplayOn)
                Toggle("Turn on when My Mac starts", isOn: $awake.startAtLaunch)
                Toggle("Turn off when the battery reaches \(KeepAwakeModel.lowBattery)%", isOn: $awake.stopOnLowBattery)
            }
            .toggleStyle(.checkbox)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .card(padding: 22)
    }
}

private struct DurationChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
                .frame(height: Theme.controlHeight)
                .foregroundStyle(selected ? Color.white : Theme.textPrimary)
                .background(selected ? Theme.accent : (hovering ? Theme.cardHover : Theme.inset),
                            in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
