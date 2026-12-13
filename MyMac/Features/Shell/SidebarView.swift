import SwiftUI

/// Every main feature by name, grouped, each with the one number worth seeing at a glance.
struct SidebarView: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var navigator: Navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(SidebarGroup.all) { group in
                        if let title = group.title {
                            Text(title).font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.textTertiary)
                                .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 3)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(group.items) { item in
                            SidebarRow(item: item, isSelected: navigator.item == item) {
                                navigator.select(item)
                            } trailing: {
                                badge(for: item)
                            }
                        }
                    }
                }
            }
            SettingsRow()
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar)
    }

    @ViewBuilder private func badge(for item: SidebarItem) -> some View {
        switch item {
        case .junk:
            if model.isScanning {
                ProgressView().controlSize(.mini)
            } else if model.totalReclaimable > 0 {
                SidebarBadge(ByteFormat.string(model.totalReclaimable))
            }
        case .activity: MemoryBadge(activity: model.activity)
        case .awake: AwakeBadge(awake: model.awake, lid: model.lid)
        case .updates: UpdatesBadge(updates: model.updates)
        default: EmptyView()
        }
    }
}

private struct SidebarBadge: View {
    let text: String
    var color: Color = Theme.textSecondary
    init(_ text: String, color: Color = Theme.textSecondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(color)
    }
}

/// Shown only when memory is getting full.
private struct MemoryBadge: View {
    @ObservedObject var activity: ActivityModel

    var body: some View {
        if let memory = activity.memory, memory.pressureLevel >= 2 || !activity.activeAlerts.isEmpty {
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 12))
                .foregroundStyle(Theme.pressureColor(max(memory.pressureLevel, 2)))
                .help("Your Mac is working hard. Open Activity to see why.")
        }
    }
}

private struct AwakeBadge: View {
    @ObservedObject var awake: KeepAwakeModel
    @ObservedObject var lid: ClosedLidModel

    var body: some View {
        if awake.isActive || lid.isOn { SidebarBadge("On", color: Theme.caution) }
    }
}

private struct UpdatesBadge: View {
    @ObservedObject var updates: UpdatesModel

    var body: some View {
        if !updates.packages.isEmpty {
            SidebarBadge(updates.packages.count == 1 ? "1 update" : "\(updates.packages.count) updates")
        }
    }
}

/// One sidebar destination.
private struct SidebarRow<Trailing: View>: View {
    let item: SidebarItem
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder var trailing: () -> Trailing
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: item.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Theme.accent : Theme.textSecondary)
                    .frame(width: 20)
                Text(item.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                trailing()
            }
            .padding(.horizontal, 10)
            .frame(height: 29)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Theme.accent.opacity(0.14) : (hovering ? Theme.cardHover : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Opens the Settings window.
private struct SettingsRow: View {
    @State private var hovering = false

    var body: some View {
        SettingsButton {
            HStack(spacing: 10) {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .medium)).frame(width: 20)
                Text("Settings").font(.system(size: 13.5))
                Spacer()
            }
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Theme.cardHover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// A button that opens Settings on every macOS version My Mac supports.
struct SettingsButton<Label: View>: View {
    @ViewBuilder var label: () -> Label

    var body: some View {
        if #available(macOS 14.0, *) {
            SettingsLink(label: label)
                .simultaneousGesture(TapGesture().onEnded { NSApp.activate(ignoringOtherApps: true) })
        } else {
            Button {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                NSApp.activate(ignoringOtherApps: true)
            } label: { label() }
        }
    }
}
