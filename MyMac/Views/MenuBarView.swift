import AppKit
import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    private var cleaners: [any Cleaner] { model.cleaners.filter(\.isImplemented) }
    private var largest: Int64 { cleaners.map { model.states[$0.id]?.cleanableBytes ?? 0 }.max() ?? 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("RECLAIMABLE").font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
                    Text(ByteFormat.string(model.totalReclaimable)).font(Theme.number(30))
                        .foregroundStyle(Theme.accentGradient)
                }
                Spacer()
                if model.isScanning {
                    ProgressView().controlSize(.small)
                }
            }

            GitAccountsMenuSection(git: model.git)
            Rectangle().fill(Theme.stroke).frame(height: 1)

            KeepAwakeMenuSection(awake: model.awake)
            Rectangle().fill(Theme.stroke).frame(height: 1)

            ServicesMenuSection(services: model.services)
            Rectangle().fill(Theme.stroke).frame(height: 1)

            QuickCleanSection(storage: model.storage)
            Rectangle().fill(Theme.stroke).frame(height: 1)

            ActivityMenuSection(activity: model.activity)
            Rectangle().fill(Theme.stroke).frame(height: 1)

            VStack(spacing: 9) {
                ForEach(cleaners, id: \.id) { cleaner in
                    let bytes = model.states[cleaner.id]?.cleanableBytes ?? 0
                    let color = Theme.color(forCategory: cleaner.id)
                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            IconChip(systemName: cleaner.icon, color: color, size: 20)
                            Text(cleaner.name).font(.system(size: 12, weight: .medium))
                            Spacer()
                            Text(ByteFormat.string(bytes)).font(Theme.number(11.5, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        MeterBar(fraction: largest > 0 ? Double(bytes) / Double(largest) : 0, color: color, height: 3)
                            .padding(.leading, 28)
                    }
                }
            }

            HStack(spacing: 8) {
                Button { model.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.isScanning)
                Button {
                    showMainWindow()
                    model.smartClean()
                } label: {
                    Label("Smart Clean", systemImage: "sparkles").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.isScanning || model.isCleaning)
            }

            Rectangle().fill(Theme.stroke).frame(height: 1)
            HStack {
                Button("Open My Mac") { showMainWindow() }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                Spacer()
                Button("Quit") { AppQuit.now() }.buttonStyle(.plain).foregroundStyle(Theme.textSecondary)
            }
            .font(.system(size: 12, weight: .medium))
        }
        .padding(16)
        .frame(width: 300)
        .onAppear { model.scanIfNeeded() }
    }

    private func showMainWindow() {
        BackgroundLaunch.becomeRegular()
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Free disk space and the one-click cache clean for when the disk is nearly full.
private struct QuickCleanSection: View {
    @EnvironmentObject var model: AppViewModel
    @ObservedObject var storage: StorageModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let disk = storage.disk {
                HStack(alignment: .firstTextBaseline) {
                    Text("DISK").font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text("\(ByteFormat.string(disk.available)) free of \(ByteFormat.string(disk.total))")
                        .font(Theme.number(11.5, weight: .medium))
                        .foregroundStyle(disk.usedFraction > 0.9 ? Theme.danger : Theme.textSecondary)
                }
                MeterBar(fraction: disk.usedFraction, color: disk.usedFraction > 0.9 ? Theme.danger : Theme.accent, height: 5)
            }
            Button { model.quickCleanCaches() } label: {
                HStack {
                    Image(systemName: "bolt.fill")
                    Text(label).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(tint: Theme.color(forStorage: .caches)))
            .disabled(!model.canQuickClean)
            .help("Removes safe caches for good, without a review. Apps and tools rebuild them on their own.")
            if let report = model.lastQuickClean, !model.isCleaning {
                Text("Freed \(ByteFormat.string(report.freedBytes)) \(report.date.formatted(.relative(presentation: .named)))"
                     + (report.failureCount > 0 ? " · \(report.failureCount) failed" : ""))
                    .font(Theme.caption).foregroundStyle(report.failureCount > 0 ? Theme.caution : Theme.safe)
            }
        }
        .onAppear { storage.refreshDisk() }
    }

    private var label: String {
        if model.isCleaning { return "Cleaning…" }
        if model.isScanning { return "Looking for caches…" }
        return model.quickCleanBytes > 0 ? "Quick Clean · \(ByteFormat.string(model.quickCleanBytes))" : "No safe caches to clean"
    }
}

/// Memory, CPU and pressure, plus the three biggest memory users.
private struct ActivityMenuSection: View {
    @ObservedObject var activity: ActivityModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let memory = activity.memory {
                HStack(spacing: 14) {
                    stat("RAM", "\(Int(memory.usedFraction * 100))%", Theme.accent)
                    stat("CPU", "\(Int((activity.cpuTotal * 100).rounded()))%", Theme.activity)
                    stat("Pressure", Theme.pressureLabel(memory.pressureLevel), Theme.pressureColor(memory.pressureLevel))
                }
                MeterBar(fraction: memory.usedFraction, color: Theme.accent, height: 4)
                ForEach(activity.groups.sorted { $0.memory > $1.memory }.prefix(3)) { g in
                    HStack(spacing: 8) {
                        ProcessIcon(appBundlePath: g.appBundlePath, isSystem: g.isSystem, size: 16)
                        Text(g.name).font(.system(size: 11.5)).lineLimit(1)
                        Spacer()
                        Text(ByteFormat.string(g.memory)).font(Theme.number(11, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            } else {
                Text("Reading memory and CPU…").font(Theme.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .liveActivity(activity)
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased()).font(Theme.overline).tracking(0.6).foregroundStyle(Theme.textSecondary)
            Text(value).font(Theme.number(14)).foregroundStyle(color)
        }
    }
}
