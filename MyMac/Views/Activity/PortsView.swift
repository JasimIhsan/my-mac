import AppKit
import SwiftUI

struct PortsView: View {
    @ObservedObject var model: ActivityModel
    @AppStorage("portsDevOnly") private var devOnly = true
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Ports",
                       subtitle: "What's listening on your Mac. Free a port by stopping the program, container or service behind it.",
                       icon: ActivityPage.ports.icon, color: Theme.activity) {
                Button { model.refreshPorts() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(model.isScanningPorts)
            }
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    TextField("Search port, program or container", text: $search).textFieldStyle(.plain).font(Theme.body)
                }
                .padding(.horizontal, 10)
                .frame(width: 260, height: Theme.controlHeight)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).strokeBorder(Theme.strongStroke))
                Toggle("Development ports only", isOn: $devOnly).toggleStyle(.switch).controlSize(.small)
                    .help("Ports \(PortScanner.devPortRange.lowerBound)–\(PortScanner.devPortRange.upperBound)")
                Toggle("Include UDP", isOn: $model.includeUDP).toggleStyle(.switch).controlSize(.small)
                Spacer()
                if model.isScanningPorts { ProgressView().controlSize(.small) }
                Text("\(shown.count) ports").font(Theme.caption).foregroundStyle(Theme.textTertiary)
            }
            .font(Theme.body)
            .padding(.horizontal, 24).padding(.bottom, 10)

            if model.ports.isEmpty && model.isScanningPorts {
                EmptyState(icon: "network", title: "Looking for listening ports…", loading: true)
            } else if shown.isEmpty {
                EmptyState(icon: "network", title: "Nothing is listening",
                           message: devOnly ? "Turn off “Development ports only” to see every port." : nil)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(shown) { port in PortRow(model: model, port: port) }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 16)
                }
            }
        }
        .liveActivity(model)
        .task {
            // Rescan every 5 seconds while the page is open.
            while !Task.isCancelled {
                model.refreshPorts()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private var shown: [ListeningPort] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return model.ports.filter { port in
            (!devOnly || PortScanner.devPortRange.contains(port.port))
                && (query.isEmpty || String(port.port).contains(query) || port.command.lowercased().contains(query)
                    || (model.container(forPort: port.port)?.name.lowercased().contains(query) ?? false))
        }
    }
}

private struct PortRow: View {
    @ObservedObject var model: ActivityModel
    let port: ListeningPort

    var body: some View {
        let process = model.process(pid: port.pid)
        let container = model.container(forPort: port.port)
        let formula = process.flatMap { p in p.ppid == 1 ? p.path.flatMap(HomebrewService.formula) : nil }
        let note = PortScanner.systemNote(port: port.port, command: port.command)

        HStack(spacing: 14) {
            VStack(spacing: 2) {
                Text(String(port.port)).font(Theme.number(17)).foregroundStyle(Theme.activity)
                Text(port.proto.rawValue).font(Theme.overline).foregroundStyle(Theme.textTertiary)
            }
            .frame(width: 64)

            ProcessIcon(appBundlePath: process?.isRegularApp == true ? process?.appBundlePath : nil,
                        isSystem: process?.isSystem ?? true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(container?.name ?? process?.displayName ?? port.command)
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if container != nil { Pill(text: "Docker", color: Theme.color(forCategory: "docker"), icon: "shippingbox.fill") }
                    if let formula { Pill(text: "brew: \(formula)", color: Theme.caution) }
                    Pill(text: port.isLocalOnly ? "This Mac only" : "Network", color: port.isLocalOnly ? Theme.textSecondary : Theme.caution)
                        .help(port.addressText)
                }
                Text(detail(process: process, container: container))
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1).truncationMode(.middle)
                if let note {
                    Text(note).font(.system(size: 10.5)).foregroundStyle(Theme.textTertiary).lineLimit(2)
                } else if container == nil, formula == nil, let reason = process?.verdict.reason {
                    Text(reason).font(.system(size: 10.5)).foregroundStyle(Theme.textTertiary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if container == nil, let process { VerdictBadge(verdict: process.verdict) }
            actions(process: process, container: container, formula: formula)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
    }

    private func detail(process: ProcessSample?, container: DockerContainer?) -> String {
        if let container { return "\(container.image) · container \(container.id.prefix(12)) · via \(port.command)" }
        var parts = ["\(port.command) · PID \(port.pid)"]
        if let cwd = LibProc.workingDirectory(port.pid), cwd != "/" {
            parts.append((cwd as NSString).abbreviatingWithTildeInPath)
        }
        if let process { parts.append("up \(ActivityFormat.uptime(since: process.startDate))") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func actions(process: ProcessSample?, container: DockerContainer?, formula: String?) -> some View {
        HStack(spacing: 8) {
            if PortScanner.isLikelyHTTP(port) {
                Button("Open") {
                    if let url = URL(string: "http://localhost:\(port.port)") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(SecondaryButtonStyle())
                .help("Open http://localhost:\(port.port) in your browser")
            }
            if let container {
                Button("Stop Container…") { model.pendingAction = .container(container) }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.danger))
            } else if let formula, let process, process.verdict.canQuit {
                Button("Stop Service…") { model.pendingAction = .brewService(formula: formula, process: process) }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.danger))
            } else if let process, process.verdict.canQuit {
                Button("Free Port…") { model.requestStop([process]) }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.danger))
                    .help("Quit \(process.displayName) to free port \(port.port)")
            } else {
                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    .frame(width: 26, height: Theme.controlHeight)
                    .help(process?.verdict.reason ?? "This program couldn't be checked, so it can't be stopped here.")
            }
        }
        .disabled(model.isStopping)
    }
}
