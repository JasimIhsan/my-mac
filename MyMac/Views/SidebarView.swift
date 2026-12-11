import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var model: AppViewModel
    @Binding var selection: SidebarSelection?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                SidebarSummary().padding(.bottom, 12)

                SidebarRow(title: "All Items", icon: "square.stack.3d.up.fill", color: Theme.accent,
                           detail: .size(model.totalReclaimable), scanning: model.isScanning,
                           isSelected: isSelected(.all)) { selection = .all }

                SidebarRow(title: "Storage", icon: "internaldrive.fill", color: Theme.color(forStorage: .applications),
                           detail: .none, isSelected: isSelected(.storage)) { selection = .storage }

                sectionTitle("Cleaners")
                ForEach(model.cleaners, id: \.id) { cleaner in
                    let state = model.states[cleaner.id] ?? CategoryState()
                    SidebarRow(title: cleaner.name, icon: cleaner.icon, color: Theme.color(forCategory: cleaner.id),
                               detail: !cleaner.isImplemented ? .soon
                                   : (state.notice.map { $0.kind != .info } ?? false) ? .warning
                                   : .size(state.cleanableBytes),
                               scanning: state.isScanning, dimmed: !cleaner.isImplemented,
                               isSelected: isSelected(.category(cleaner.id))) { selection = .category(cleaner.id) }
                }

                sectionTitle("Activity")
                ActivitySidebarSection(activity: model.activity, selection: $selection)

                sectionTitle("Tools")
                SidebarRow(title: "Utilities", icon: "wrench.and.screwdriver.fill", color: Theme.accent,
                           detail: .none, isSelected: isSelected(.devTools)) { selection = .devTools }
                SidebarRow(title: "Keep Awake", icon: "cup.and.saucer.fill", color: Theme.caution,
                           detail: .none, isSelected: isSelected(.awake)) { selection = .awake }
                SidebarRow(title: "Battery & Temp", icon: "bolt.batteryblock.fill", color: Theme.safe,
                           detail: .none, isSelected: isSelected(.power)) { selection = .power }
                SidebarRow(title: "Tool Updates", icon: "arrow.up.circle.fill", color: Theme.accent,
                           detail: .none, isSelected: isSelected(.updates)) { selection = .updates }
                SidebarRow(title: "Large Files", icon: "doc.on.doc.fill", color: Theme.accent,
                           detail: .none, isSelected: isSelected(.files)) { selection = .files }
                SidebarRow(title: "Services", icon: "server.rack", color: Theme.activity,
                           detail: .none, isSelected: isSelected(.services)) { selection = .services }
                SidebarRow(title: "Git Accounts", icon: "person.2.fill", color: Theme.accent,
                           detail: .none, isSelected: isSelected(.git)) { selection = .git }
                SidebarRow(title: "Uninstaller", icon: "xmark.app.fill", color: Theme.color(forCategory: "uninstaller"),
                           detail: .none, isSelected: isSelected(.uninstaller)) { selection = .uninstaller }
                SidebarRow(title: "History", icon: "clock.arrow.circlepath", color: Theme.color(forCategory: "history"),
                           detail: .none, isSelected: isSelected(.history)) { selection = .history }
            }
            .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 12)
        }
        .background(Theme.sidebar)
    }

    private func isSelected(_ item: SidebarSelection) -> Bool { (selection ?? .all) == item }


    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased()).font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textTertiary)
            .padding(.leading, 10).padding(.top, 14).padding(.bottom, 4)
    }
}

/// The Activity pages; Overview shows how much memory is in use.
private struct ActivitySidebarSection: View {
    @ObservedObject var activity: ActivityModel
    @Binding var selection: SidebarSelection?

    var body: some View {
        ForEach(ActivityPage.allCases, id: \.self) { page in
            SidebarRow(title: page.title, icon: page.icon, color: Theme.activity,
                       detail: page == .overview ? memoryDetail : .none,
                       isSelected: (selection ?? .all) == .activity(page)) { selection = .activity(page) }
        }
    }

    private var memoryDetail: SidebarRow.Detail {
        guard let memory = activity.memory else { return .none }
        return .text("\(Int(memory.usedFraction * 100))% RAM")
    }
}

/// One sidebar destination. The selected row gets a soft accent background, a solid icon and bold text,
/// so it reads clearly whether or not the window is focused.
struct SidebarRow: View {
    enum Detail { case size(Int64), text(String), warning, soon, none }

    let title: String
    let icon: String
    let color: Color
    let detail: Detail
    var scanning = false
    var dimmed = false
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                IconChip(systemName: icon, color: color, size: 26, filled: isSelected)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                trailing
            }
            .padding(.horizontal, 8)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? color.opacity(0.16) : (hovering ? Theme.cardHover : .clear)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? color.opacity(0.35) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(dimmed ? 0.55 : 1)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(.easeOut(duration: 0.12), value: isSelected)
    }

    @ViewBuilder private var trailing: some View {
        if scanning {
            ProgressView().controlSize(.mini)
        } else {
            switch detail {
            case .size(let bytes):
                Text(ByteFormat.string(bytes))
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
            case .text(let text):
                Text(text)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
            case .warning:
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Theme.caution)
            case .soon:
                Text("Soon").font(Theme.caption).foregroundStyle(Theme.textTertiary)
            case .none:
                EmptyView()
            }
        }
    }
}

/// The reclaimable total, split by category, with Smart Clean.
private struct SidebarSummary: View {
    @EnvironmentObject var model: AppViewModel

    private var segments: [SegmentBar.Segment] {
        model.cleaners.map { cleaner in
            SegmentBar.Segment(id: cleaner.id, value: Double(model.states[cleaner.id]?.cleanableBytes ?? 0),
                               color: Theme.color(forCategory: cleaner.id))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("RECLAIMABLE").font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
                Spacer()
                if model.isScanning {
                    Text("\(Int(model.scanProgress * 100))%").font(Theme.overline.monospacedDigit())
                        .foregroundStyle(Theme.accent)
                }
            }
            Text(ByteFormat.string(model.totalReclaimable))
                .font(Theme.number(28))
                .foregroundStyle(Theme.accentGradient)
                .contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.6)
            if model.isScanning {
                MeterBar(fraction: model.scanProgress, color: Theme.accent, height: 6)
            } else {
                SegmentBar(segments: segments, height: 6)
            }
            Button { model.smartClean() } label: {
                Label("Smart Clean", systemImage: "sparkles").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(model.isScanning || model.isCleaning)
            .help("Select only Safe items and review them before cleaning")
        }
        .card(padding: 14)
    }
}
