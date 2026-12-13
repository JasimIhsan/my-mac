import AppKit
import SwiftUI

/// Whether a program can be quit, with the reason on hover.
struct VerdictBadge: View {
    let verdict: ProcessPolicy.Verdict

    var body: some View {
        Group {
            switch verdict {
            case .protected: Pill(text: "Protected", color: Theme.textSecondary, icon: "lock.fill")
            case .caution: Pill(text: "Be careful", color: Theme.caution, icon: "exclamationmark.triangle.fill")
            case .allowed: Pill(text: "Can quit", color: Theme.safe)
            }
        }
        .help(verdict.reason ?? "Your own program. It can be quit or force quit.")
    }
}

/// Something worth quitting, with the button to do it.
struct SuggestionRow: View {
    @ObservedObject var model: ActivityModel
    let suggestion: ActivitySuggestion

    var body: some View {
        HStack(spacing: 12) {
            IconChip(systemName: suggestion.icon, color: suggestion.kind == .memory ? Theme.accent : Theme.caution, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title).font(Theme.headline)
                Text(suggestion.detail).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer()
            Button("Quit…") { model.requestStop([suggestion.target]) }
                .buttonStyle(SecondaryButtonStyle(tint: Theme.danger))
                .disabled(model.isStopping)
                .help(suggestion.target.verdict.reason ?? "Asks before quitting")
        }
        .rowCard()
    }
}

/// App icon for a process: the app's icon, or a generic symbol.
struct ProcessIcon: View {
    let appBundlePath: String?
    var isSystem = false
    var size: CGFloat = 26

    var body: some View {
        if let appBundlePath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: appBundlePath))
                .resizable().frame(width: size, height: size)
        } else {
            IconChip(systemName: isSystem ? "gearshape.fill" : "terminal.fill",
                     color: isSystem ? Theme.textSecondary : Theme.activity, size: size)
        }
    }
}

/// Speeds the sampler up to every 2 seconds while the view is on screen.
struct LiveActivity: ViewModifier {
    let model: ActivityModel
    func body(content: Content) -> some View {
        content
            .onAppear { model.setLive(true) }
            .onDisappear { model.setLive(false) }
    }
}

extension View {
    func liveActivity(_ model: ActivityModel) -> some View { modifier(LiveActivity(model: model)) }
}

enum ActivityFormat {
    static func cpu(_ percent: Double) -> String {
        percent >= 10 ? "\(Int(percent.rounded()))%" : String(format: "%.1f%%", percent)
    }

    static func uptime(since date: Date) -> String {
        let seconds = max(0, Date().timeIntervalSince(date))
        let days = Int(seconds / 86_400), hours = Int(seconds.truncatingRemainder(dividingBy: 86_400) / 3600)
        let minutes = Int(seconds.truncatingRemainder(dividingBy: 3600) / 60)
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(max(1, minutes))m"
    }
}

/// Presents the stop confirmation and the result for any Activity page.
struct ActivitySheetHost: ViewModifier {
    @ObservedObject var model: ActivityModel

    func body(content: Content) -> some View {
        content
            .sheet(item: $model.pendingAction) { action in ActivityStopSheet(model: model, action: action) }
            .alert("Activity", isPresented: Binding(get: { model.lastStopReport != nil },
                                                    set: { if !$0 { model.lastStopReport = nil } })) {
                Button("OK") { model.lastStopReport = nil }
            } message: {
                Text(model.lastStopReport ?? "")
            }
    }
}

/// Confirms stopping processes, a Docker container or a Homebrew service.
struct ActivityStopSheet: View {
    @ObservedObject var model: ActivityModel
    let action: ActivityAction
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                IconChip(systemName: icon, color: Theme.danger, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 18, weight: .bold)).lineLimit(2)
                    Text(message).font(Theme.body).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if case .processes(let list) = action {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, p in
                            if index > 0 { Rectangle().fill(Theme.stroke).frame(height: 1) }
                            HStack(spacing: 10) {
                                ProcessIcon(appBundlePath: p.isRegularApp ? p.appBundlePath : nil, size: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.displayName).font(.system(size: 12.5, weight: .medium))
                                    Text("PID \(p.pid) · \(p.path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "unknown")")
                                        .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                                        .lineLimit(1).truncationMode(.middle)
                                    if let reason = p.verdict.reason {
                                        Text(reason).font(Theme.caption).foregroundStyle(Theme.caution).lineLimit(2)
                                    }
                                }
                                Spacer()
                                Text(p.memory.map(ByteFormat.string) ?? "—").font(Theme.number(12, weight: .semibold))
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                        }
                    }
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
                }
                .frame(maxHeight: 220)
            }

            Label(note, systemImage: "info.circle").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                if canForceQuit {
                    Button("Force Quit") { model.perform(action, force: true) }
                        .buttonStyle(PrimaryButtonStyle(tint: Theme.danger))
                        .help("Stops it immediately (SIGKILL). Unsaved work is lost.")
                }
                Button(confirmTitle) { model.perform(action, force: false) }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 540)
        .background(Theme.background)
    }

    private var canForceQuit: Bool {
        if case .processes(let list) = action { return list.allSatisfy(\.verdict.canForceQuit) }
        return false
    }

    private var icon: String {
        switch action {
        case .processes: return "xmark.octagon"
        case .container: return "shippingbox"
        case .brewService: return "mug"
        }
    }

    private var title: String {
        switch action {
        case .processes(let list):
            return list.count == 1 ? "Quit \(list[0].displayName)?" : "Quit \(list.count) processes?"
        case .container(let c): return "Stop the \(c.name) container?"
        case .brewService(let f, _): return "Stop the \(f) service?"
        }
    }

    private var message: String {
        switch action {
        case .processes(let list):
            if list.count == 1, list[0].isRegularApp {
                return "\(list[0].displayName) is asked to quit normally, so it can save first."
            }
            return "Each process is asked to exit (SIGTERM) so it can clean up."
        case .container(let c):
            return "Runs docker stop \(c.name). The container (\(c.image)) keeps its data and can be started again."
        case .brewService(let f, _):
            return "Runs brew services stop \(f), so launchd won't start it again until you run brew services start."
        }
    }

    private var confirmTitle: String {
        switch action {
        case .processes: return "Quit"
        case .container: return "Stop Container"
        case .brewService: return "Stop Service"
        }
    }

    private var note: String {
        switch action {
        case .processes:
            return "Before stopping, My Mac checks again that each one is the same program and that it's allowed to "
                + "stop it. macOS's own processes are never touched."
        case .container, .brewService:
            return "Nothing is deleted. You can start it again at any time."
        }
    }
}
