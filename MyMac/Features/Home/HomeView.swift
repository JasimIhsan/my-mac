import SwiftUI

/// The first screen: how the Mac is doing, and the few things worth doing about it.
struct HomeView: View {
    @EnvironmentObject var model: AppViewModel
    @EnvironmentObject var navigator: Navigator
    @ObservedObject var activity: ActivityModel
    @ObservedObject var storage: StorageModel
    @ObservedObject var power: PowerModel
    @ObservedObject var awake: KeepAwakeModel

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(health.title).font(Theme.largeTitle)
                    Text(health.message).font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
                cleanCard
                LazyVGrid(columns: columns, spacing: 12) {
                    diskTile
                    memoryTile
                    processorTile
                    batteryTile
                }
                if !activity.suggestions.isEmpty { suggestions }
                shortcuts
            }
            .padding(Theme.margin)
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .liveActivity(activity)
        .onAppear { storage.refreshDisk() }
        .onChange(of: model.isCleaning) { cleaning in if !cleaning { storage.refreshDisk() } }
        .task { await power.readSensors() }
    }

    private var health: (title: String, message: String) {
        if let disk = storage.disk, disk.usedFraction > 0.9 {
            return ("Your disk is almost full", "Only \(ByteFormat.string(disk.available)) is free. Cleaning up will help.")
        }
        if let memory = activity.memory, memory.pressureLevel >= 4 {
            return ("Your Mac is low on memory", "Quitting an app you aren't using will speed things up.")
        }
        return ("Your Mac is doing well", "Here's how things look right now.")
    }

    // MARK: Cleaning

    private var cleanCard: some View {
        HStack(spacing: 18) {
            IconChip(systemName: "sparkles", color: Theme.accent, size: 52)
            VStack(alignment: .leading, spacing: 4) {
                if model.isScanning {
                    Text("Looking for files you don't need…").font(Theme.title)
                    MeterBar(fraction: model.scanProgress, height: 6).frame(maxWidth: 300).padding(.top, 4)
                } else if model.isCleaning {
                    Text("Cleaning…").font(Theme.title)
                    Text("This can take a moment.").font(Theme.body).foregroundStyle(Theme.textSecondary)
                } else if model.safeBytes > 0 {
                    Text("\(ByteFormat.string(model.safeBytes)) can be safely removed").font(Theme.title)
                    Text("Temporary files that your apps and tools create again when they need them.")
                        .font(Theme.body).foregroundStyle(Theme.textSecondary)
                } else {
                    Text("Nothing to clean right now").font(Theme.title)
                    Text("Scan again after you've built or installed something.")
                        .font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !model.isScanning {
                Button("See Details") { navigator.go(.junk(nil)) }
                    .buttonStyle(SecondaryButtonStyle(large: true))
                if model.safeBytes > 0 {
                    Button("Clean Up…") { model.smartClean() }
                        .buttonStyle(PrimaryButtonStyle(large: true))
                        .disabled(model.isCleaning)
                        .help("Shows the list first. Nothing is removed until you confirm.")
                }
            }
        }
        .card(padding: 20)
    }

    // MARK: Status

    private var diskTile: some View {
        let disk = storage.disk
        let full = (disk?.usedFraction ?? 0) > 0.9
        return HomeTile(title: "Disk", icon: "internaldrive",
                        value: disk.map { ByteFormat.string($0.available) } ?? "—", caption: "free",
                        fraction: disk?.usedFraction ?? 0, color: full ? Theme.danger : Theme.accent) {
            navigator.go(.cleanup(.storage))
        }
    }

    private var memoryTile: some View {
        let memory = activity.memory
        let level = memory?.pressureLevel ?? 0
        return HomeTile(title: "Memory", icon: "memorychip",
                        value: memory.map { "\(Int($0.usedFraction * 100))%" } ?? "—",
                        caption: memory == nil ? "reading…" : Theme.pressureLabel(level).lowercased(),
                        fraction: memory?.usedFraction ?? 0,
                        color: level >= 2 ? Theme.pressureColor(level) : Theme.accent) {
            navigator.go(.monitor(.overview))
        }
    }

    private var processorTile: some View {
        let cpu = activity.cpuTotal
        return HomeTile(title: "Processor", icon: "cpu", value: "\(Int((cpu * 100).rounded()))%",
                        caption: cpu > 0.8 ? "busy" : "in use", fraction: cpu,
                        color: cpu > 0.8 ? Theme.caution : Theme.accent) {
            navigator.go(.monitor(.processes))
        }
    }

    private var batteryTile: some View {
        let battery = power.battery
        let low = battery.map { $0.percent <= 20 && !$0.onPower } ?? false
        return HomeTile(title: "Battery", icon: "battery.75",
                        value: battery.map { "\($0.percent)%" } ?? "—",
                        caption: battery.map { $0.isCharging ? "charging" : $0.onPower ? "plugged in" : "on battery" }
                            ?? (power.hasRead ? "no battery" : "reading…"),
                        fraction: Double(battery?.percent ?? 0) / 100, color: low ? Theme.danger : Theme.safe) {
            navigator.go(.monitor(.battery))
        }
    }

    // MARK: Suggestions

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Suggestions")
            ForEach(activity.suggestions.prefix(3)) { suggestion in
                SuggestionRow(model: activity, suggestion: suggestion)
            }
        }
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Do more")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                Shortcut(title: "Find large files", detail: "See what takes the most space",
                         icon: "doc.text.magnifyingglass") { navigator.go(.cleanup(.files)) }
                Shortcut(title: "Uninstall an app", detail: "Remove it with everything it left behind",
                         icon: "xmark.app") { navigator.go(.apps(.uninstall)) }
                Shortcut(title: "Update your tools", detail: "Homebrew, npm and Rust",
                         icon: "arrow.up.circle") { navigator.go(.apps(.updates)) }
                Shortcut(title: "Keep your Mac awake", detail: awake.isActive ? "On now" : "Stop it sleeping for a while",
                         icon: "cup.and.saucer") { navigator.go(.section(.awake)) }
            }
        }
    }
}

/// One reading on Home; click it for the details.
private struct HomeTile: View {
    let title: String
    let icon: String
    let value: String
    let caption: String
    let fraction: Double
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                    Text(title)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(value).font(Theme.number(22)).lineLimit(1).minimumScaleFactor(0.6)
                    Text(caption).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                MeterBar(fraction: fraction, color: color, height: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(CardButtonStyle(padding: 14))
        .accessibilityLabel("\(title): \(value) \(caption)")
    }
}

private struct Shortcut: View {
    let title: String
    let detail: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconChip(systemName: icon, color: Theme.accent, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.headline)
                    Text(detail).font(Theme.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .buttonStyle(CardButtonStyle(padding: 12))
    }
}
