import SwiftUI

/// The services in the menu bar panel: collapsed to one line until opened, with a play or stop button each.
struct ServicesMenuSection: View {
    @ObservedObject var services: ServicesModel
    @AppStorage("menuServicesExpanded") private var expanded = false

    private var rowCount: Int { services.brew.count + services.groups.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Text("SERVICES").font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text("\(services.runningCount) running").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                if rowCount == 0 {
                    Text(services.isRefreshing ? "Looking…" : "No services found.")
                        .font(Theme.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(services.brew) { s in
                                row(s.name, running: s.isRunning, busy: services.busy.contains(s.id), locked: s.needsAdmin) {
                                    Task { await services.perform(s.isRunning ? .stop : .start, on: s) }
                                }
                            }
                            ForEach(services.groups) { g in
                                row(g.name, running: g.isRunning, busy: services.busy.contains(g.id), locked: false) {
                                    Task { await services.perform(g.isRunning ? .stop : .start, on: g) }
                                }
                            }
                        }
                    }
                    // Tall enough for a few rows; the rest scrolls, so the panel stays on screen.
                    .frame(height: min(CGFloat(rowCount) * 25, 150))
                }
                if let message = services.errorMessage {
                    Text(message).font(Theme.caption).foregroundStyle(Theme.danger).lineLimit(3)
                }
            }
        }
        .onAppear { Task { await services.refresh() } }
    }

    private func row(_ name: String, running: Bool, busy: Bool, locked: Bool, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Circle().fill(running ? Theme.safe : Theme.textTertiary).frame(width: 7, height: 7)
            Text(name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Spacer()
            if busy {
                ProgressView().controlSize(.mini).frame(width: 20, height: 20)
            } else {
                Button(action: toggle) {
                    Image(systemName: locked ? "lock.fill" : running ? "stop.fill" : "play.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(locked ? Theme.textTertiary : running ? Theme.danger : Theme.safe)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(locked)
                .help(locked ? "Runs as root" : running ? "Stop \(name)" : "Start \(name)")
            }
        }
        .frame(height: 20)
    }
}
