import AppKit
import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Reclaimable").font(.caption).foregroundStyle(.secondary)
                    Text(ByteFormat.string(model.totalReclaimable)).font(.title2.bold().monospacedDigit())
                }
                Spacer()
                if model.isScanning { ProgressView().controlSize(.small) }
            }

            ForEach(model.cleaners.filter(\.isImplemented), id: \.id) { cleaner in
                HStack {
                    Label(cleaner.name, systemImage: cleaner.icon)
                    Spacer()
                    Text(ByteFormat.string(model.states[cleaner.id]?.cleanableBytes ?? 0))
                        .foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.callout)
            }

            if settings.dryRun {
                Text("Dry run is on").font(.caption).foregroundStyle(.blue)
            }

            Divider()
            HStack {
                Button("Rescan") { model.rescan() }.disabled(model.isScanning)
                Spacer()
                Button("Smart Clean…") {
                    showMainWindow()
                    model.smartClean()
                }
                .disabled(model.isScanning || model.isCleaning)
            }
            HStack {
                Button("Open My Mac") { showMainWindow() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private func showMainWindow() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
