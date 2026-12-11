import SwiftUI

/// Start and stop the things a developer keeps running: Homebrew services and Docker containers.
struct ServicesView: View {
    @ObservedObject var model: ServicesModel
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Services", subtitle: "Start, stop and restart Homebrew services and Docker containers.",
                       icon: "server.rack", color: Theme.activity) {
                Button { Task { await model.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.isRefreshing)
            }
            if let message = model.errorMessage {
                Banner(style: .error, title: "That didn't work", message: message,
                       onDismiss: { model.errorMessage = nil })
                    .padding(.horizontal, 24).padding(.bottom, 12)
            }
            if model.brewAvailability == .unknown && model.dockerAvailability == .unknown {
                EmptyState(icon: "server.rack", title: "Looking for services…", loading: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionTitle("Homebrew services")
                        brewSection
                        sectionTitle("Docker").padding(.top, 12)
                        dockerSection
                    }
                    .padding(.horizontal, 24).padding(.bottom, 20)
                }
            }
        }
        .task {
            // Keep the list current while the page is open.
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased()).font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.caption).foregroundStyle(Theme.textSecondary).padding(.vertical, 4)
    }

    @ViewBuilder private var brewSection: some View {
        switch model.brewAvailability {
        case .notInstalled: note("Homebrew isn't installed.")
        case .notRunning: note("Couldn't read Homebrew's services. See the log for details.")
        default:
            if model.brew.isEmpty { note("No Homebrew services installed.") }
            ForEach(model.brew) { service in
                ServiceRow(name: service.name,
                           detail: service.needsAdmin ? "\(service.statusText) · runs as root, manage it with sudo in Terminal"
                                                      : service.statusText,
                           color: service.hasError ? Theme.danger : service.isRunning ? Theme.safe : Theme.textTertiary,
                           isRunning: service.isRunning, isBusy: model.busy.contains(service.id),
                           locked: service.needsAdmin) { action in
                    Task { await model.perform(action, on: service) }
                }
                .serviceCard()
            }
        }
    }

    @ViewBuilder private var dockerSection: some View {
        switch model.dockerAvailability {
        case .notInstalled: note("Docker isn't installed.")
        case .notRunning: note("Docker isn't running. Start Docker Desktop or OrbStack, then Refresh.")
        default:
            if model.groups.isEmpty { note("No containers.") }
            ForEach(model.groups) { group in
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        if group.isProject {
                            Button {
                                if expanded.contains(group.id) { expanded.remove(group.id) } else { expanded.insert(group.id) }
                            } label: {
                                Image(systemName: expanded.contains(group.id) ? "chevron.down" : "chevron.right")
                            }
                            .buttonStyle(GhostIconButtonStyle())
                            .help("Show containers")
                        }
                        ServiceRow(name: group.name,
                                   detail: group.isProject ? "\(group.runningCount) of \(group.containers.count) containers running"
                                                           : group.containers[0].status,
                                   color: group.isFullyRunning ? Theme.safe : group.isRunning ? Theme.caution : Theme.textTertiary,
                                   isRunning: group.isRunning, isBusy: model.busy.contains(group.id),
                                   canStart: !group.isFullyRunning) { action in
                            Task { await model.perform(action, on: group) }
                        }
                    }
                    if group.isProject && expanded.contains(group.id) {
                        ForEach(group.containers) { container in
                            Rectangle().fill(Theme.stroke).frame(height: 1)
                            ServiceRow(name: container.name, detail: container.status,
                                       color: container.isRunning ? Theme.safe : Theme.textTertiary,
                                       isRunning: container.isRunning, isBusy: model.busy.contains(container.id)) { action in
                                Task { await model.perform(action, on: container) }
                            }
                            .padding(.leading, 34)
                        }
                    }
                }
                .serviceCard()
            }
        }
    }
}

private struct ServiceRow: View {
    let name: String
    let detail: String
    let color: Color
    let isRunning: Bool
    let isBusy: Bool
    var locked = false
    /// Whether Start is offered; by default only when nothing is running.
    var canStart: Bool?
    let perform: (ServiceAction) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer()
            if isBusy { ProgressView().controlSize(.small) }
            if locked {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    .frame(width: 26, height: Theme.controlHeight)
            } else {
                if canStart ?? !isRunning {
                    Button("Start") { perform(.start) }.buttonStyle(SecondaryButtonStyle(tint: Theme.safe))
                }
                if isRunning {
                    Button("Restart") { perform(.restart) }.buttonStyle(SecondaryButtonStyle())
                    Button("Stop") { perform(.stop) }.buttonStyle(SecondaryButtonStyle(tint: Theme.danger))
                }
            }
        }
        .disabled(isBusy)
    }
}

private extension View {
    func serviceCard() -> some View {
        padding(.horizontal, 12).padding(.vertical, 9)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
    }
}
