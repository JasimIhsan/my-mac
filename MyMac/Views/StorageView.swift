import AppKit
import SwiftUI

extension Theme {
    static func color(forStorage kind: StorageKind) -> Color {
        switch kind {
        case .applications: return .dynamic(light: 0xE5484D, dark: 0xFF6B70)
        case .documents: return .dynamic(light: 0xE8870C, dark: 0xFFA23D)
        case .downloads: return .dynamic(light: 0x0F9E8E, dark: 0x2EC4B2)
        case .media: return .dynamic(light: 0xD6409F, dark: 0xF06BBF)
        case .developer: return .dynamic(light: 0x3E63DD, dark: 0x7B93FF)
        case .appData: return .dynamic(light: 0x8E4EC6, dark: 0xB47EF0)
        case .caches: return .dynamic(light: 0xD9A400, dark: 0xFFD23D)
        case .docker: return .dynamic(light: 0x1D8CE0, dark: 0x4BA8F5)
        case .system: return .dynamic(light: 0x6E7B91, dark: 0x8C97AB)
        }
    }
}

/// How much disk is free, how much is used, and what the used part is made of.
struct StorageView: View {
    @EnvironmentObject var model: AppViewModel
    @ObservedObject var storage: StorageModel
    let go: (SidebarSelection) -> Void

    private var dockerBytes: Int64? {
        func find(_ list: [StorageInsight]) -> Int64? {
            for insight in list {
                if insight.id == "docker", let size = insight.size { return size }
                if let found = find(insight.children) { return found }
            }
            return nil
        }
        return find(model.states["system-data"]?.insights ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Storage", subtitle: "Free and used space, and what the used space is made of.",
                       icon: "internaldrive.fill", color: Theme.accent) {
                Button { storage.measure(dockerBytes: dockerBytes) } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(storage.isMeasuring)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    diskCard
                    quickCleanCard
                    VStack(spacing: 8) {
                        ForEach(storage.categories.sorted { ($0.size ?? -1) > ($1.size ?? -1) }) { category in
                            CategoryRow(category: category, usedTotal: storage.disk?.used ?? 0, action: action(for: category.kind))
                        }
                    }
                    Text("Sizes are measured for your user account. “System & other” is whatever is left of the used space: "
                         + "macOS, system files, other users, snapshots and anything outside the folders above.")
                        .font(Theme.caption).foregroundStyle(Theme.textTertiary)
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
            }
        }
        .task {
            if storage.measuredAt == nil { storage.measure(dockerBytes: dockerBytes) }
        }
        .onChange(of: dockerBytes) { storage.setDocker($0) }
        .onChange(of: model.isCleaning) { cleaning in if !cleaning { storage.refreshDisk() } }
    }

    // MARK: Disk bar

    private var diskCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let disk = storage.disk {
                HStack(alignment: .firstTextBaseline) {
                    Text(storage.volumeName).font(Theme.headline)
                    Spacer()
                    Text("\(ByteFormat.string(disk.used)) of \(ByteFormat.string(disk.total)) used")
                        .font(Theme.number(13, weight: .medium)).foregroundStyle(Theme.textSecondary)
                }
                StorageBar(segments: segments(disk))
                HStack(spacing: 18) {
                    stat("Available", ByteFormat.string(disk.available), disk.usedFraction > 0.9 ? Theme.danger : Theme.safe)
                    stat("Used", ByteFormat.string(disk.used), Theme.accent)
                    stat("Total", ByteFormat.string(disk.total), Theme.textSecondary)
                    Spacer()
                    if storage.isMeasuring { ProgressView().controlSize(.small); Text("Measuring…").font(Theme.caption).foregroundStyle(Theme.textSecondary) }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(storage.categories.sorted { ($0.size ?? -1) > ($1.size ?? -1) }) { c in
                        HStack(spacing: 6) {
                            Circle().fill(Theme.color(forStorage: c.kind)).frame(width: 8, height: 8)
                            Text(c.kind.title).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                        }
                    }
                }
            } else {
                Text("Couldn't read the disk.").font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
        }
        .card(padding: 16)
    }

    private func segments(_ disk: DiskUsage) -> [StorageBar.Segment] {
        var result = storage.categories.sorted { ($0.size ?? -1) > ($1.size ?? -1) }.map {
            StorageBar.Segment(id: $0.id, label: $0.kind.title, bytes: $0.size ?? 0, color: Theme.color(forStorage: $0.kind))
        }
        // Until the numbers arrive, show the used space as one block.
        if result.allSatisfy({ $0.bytes == 0 }) {
            result = [StorageBar.Segment(id: "used", label: "Used", bytes: disk.used, color: Theme.accent.opacity(0.5))]
        }
        result.append(StorageBar.Segment(id: "free", label: "Available", bytes: disk.available, color: Theme.stroke))
        return result
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased()).font(Theme.overline).tracking(0.7).foregroundStyle(Theme.textSecondary)
            Text(value).font(Theme.number(17)).foregroundStyle(color)
        }
    }

    // MARK: Quick Clean

    private var quickCleanCard: some View {
        HStack(spacing: 14) {
            IconChip(systemName: "bolt.fill", color: Theme.color(forStorage: .caches), size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text("Quick Clean").font(Theme.headline)
                if model.isScanning {
                    Text("Looking for caches…").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                } else if model.quickCleanItems.isEmpty {
                    Text("No safe caches found right now.").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    Text("\(model.quickCleanItems.count) safe caches, \(ByteFormat.string(model.quickCleanBytes)). "
                         + "Removed for good, no review: apps and tools rebuild them on their own.")
                        .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
                if let report = model.lastQuickClean {
                    Label("Freed \(ByteFormat.string(report.freedBytes)) \(report.date.formatted(.relative(presentation: .named)))"
                          + (report.failureCount > 0 ? ", \(report.failureCount) couldn't be removed" : ""),
                          systemImage: report.failureCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(Theme.caption).foregroundStyle(report.failureCount > 0 ? Theme.caution : Theme.safe)
                }
            }
            Spacer(minLength: 12)
            if model.isCleaning { ProgressView().controlSize(.small) }
            Button { model.quickCleanCaches() } label: {
                Label(model.quickCleanBytes > 0 ? "Clean \(ByteFormat.string(model.quickCleanBytes))" : "Clean Caches",
                      systemImage: "bolt.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!model.canQuickClean)
        }
        .card(padding: 14)
    }

    // MARK: Rows

    private func action(for kind: StorageKind) -> RowAction? {
        func finder(_ name: String) -> RowAction {
            RowAction(title: "Show in Finder") {
                NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(name))
            }
        }
        switch kind {
        case .applications: return RowAction(title: "Uninstaller") { go(.uninstaller) }
        case .documents: return finder("Documents")
        case .downloads: return finder("Downloads")
        case .media: return finder("Pictures")
        case .developer: return RowAction(title: "Xcode") { go(.category("xcode")) }
        case .appData: return RowAction(title: "System Data") { go(.category("system-data")) }
        case .caches: return RowAction(title: "System Data") { go(.category("system-data")) }
        case .docker: return RowAction(title: "Docker") { go(.category("docker")) }
        case .system: return RowAction(title: "System Data") { go(.category("system-data")) }
        }
    }

    struct RowAction {
        let title: String
        let run: () -> Void
        init(title: String, run: @escaping () -> Void) { self.title = title; self.run = run }
    }
}

private struct CategoryRow: View {
    let category: StorageCategory
    let usedTotal: Int64
    let action: StorageView.RowAction?

    private var color: Color { Theme.color(forStorage: category.kind) }
    private var fraction: Double {
        guard let size = category.size, usedTotal > 0 else { return 0 }
        return min(1, Double(size) / Double(usedTotal))
    }

    var body: some View {
        HStack(spacing: 12) {
            IconChip(systemName: category.kind.icon, color: color, size: 34)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(category.kind.title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if let size = category.size {
                        Text(ByteFormat.string(size) + (category.partial ? "+" : ""))
                            .font(Theme.number(13, weight: .semibold))
                        Text("\(Int((fraction * 100).rounded()))%").font(Theme.number(11.5, weight: .medium))
                            .foregroundStyle(Theme.textSecondary).frame(width: 36, alignment: .trailing)
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                }
                MeterBar(fraction: fraction, color: color, height: 4)
                Text(category.kind.detail).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            if let action {
                Button(action.title, action: action.run).buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
    }
}

/// The disk bar. Hover a part to see what it is and how big it is.
private struct StorageBar: View {
    struct Segment: Identifiable {
        let id: String
        let label: String
        let bytes: Int64
        let color: Color
    }
    let segments: [Segment]
    @State private var hovered: String?

    private let barHeight: CGFloat = 14
    private let tipHeight: CGFloat = 44

    var body: some View {
        GeometryReader { geo in
            let visible = segments.filter { $0.bytes > 0 }
            let total = Double(max(visible.reduce(0) { $0 + $1.bytes }, 1))
            let gaps = CGFloat(max(visible.count - 1, 0)) * 2
            let widths = visible.map { max(3, (geo.size.width - gaps) * CGFloat(Double($0.bytes) / total)) }
            ZStack(alignment: .topLeading) {
                HStack(spacing: 2) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, seg in
                        Capsule().fill(seg.color)
                            .frame(width: widths[index], height: barHeight)
                            .opacity(hovered == nil || hovered == seg.id ? 1 : 0.45)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside { hovered = seg.id } else if hovered == seg.id { hovered = nil }
                            }
                    }
                }
                .frame(width: geo.size.width, alignment: .leading)
                .offset(y: tipHeight)

                if let id = hovered, let index = visible.firstIndex(where: { $0.id == id }) {
                    let start = widths[..<index].reduce(0, +) + CGFloat(index) * 2
                    let center = start + widths[index] / 2
                    tip(visible[index])
                        .fixedSize()
                        .position(x: min(max(center, 70), geo.size.width - 70), y: tipHeight / 2 - 2)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.1), value: hovered)
        }
        .frame(height: tipHeight + barHeight)
    }

    private func tip(_ seg: Segment) -> some View {
        VStack(spacing: 1) {
            Text(seg.label).font(.system(size: 12, weight: .semibold))
            Text(ByteFormat.string(seg.bytes)).font(Theme.number(12, weight: .medium)).foregroundStyle(Theme.textSecondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.card)
            .shadow(color: .black.opacity(0.35), radius: 8, y: 2))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.strongStroke))
    }
}
