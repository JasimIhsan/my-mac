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
                } else if settings.dryRun {
                    Pill(text: "DRY RUN", color: Theme.accent)
                }
            }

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
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).foregroundStyle(Theme.textSecondary)
            }
            .font(.system(size: 12, weight: .medium))
        }
        .padding(16)
        .frame(width: 300)
    }

    private func showMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
