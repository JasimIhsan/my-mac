import SwiftUI

/// Battery health, temperatures, and which apps are using the most energy.
struct PowerView: View {
    @ObservedObject var model: PowerModel

    private let columns = [GridItem(.adaptive(minimum: 140), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageIntro("Your battery's health, how warm your Mac is, and what is draining it.")
            if !model.hasRead {
                EmptyState(icon: "bolt.batteryblock", title: "Reading sensors…", loading: true)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        batterySection
                        temperatureSection
                        energySection
                    }
                    .padding(.horizontal, Theme.margin).padding(.bottom, 20)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await model.readSensors()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        .task { await model.readHealth() }
        .task {
            while !Task.isCancelled {
                await model.readEnergy()
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    private func tile(_ label: String, _ value: String, color: Color = Theme.textPrimary) -> some View {
        StatTile(label: label, value: value, color: color).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var batterySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Battery")
            if let battery = model.battery {
                LazyVGrid(columns: columns, spacing: 10) {
                    tile("Charge", "\(battery.percent)%",
                         color: battery.percent <= 20 && !battery.onPower ? Theme.danger : Theme.textPrimary)
                    tile("Capacity left", model.health?.maximumCapacity ?? (model.healthUnavailable ? "Not available" : "…"))
                    tile("Condition", model.health?.condition ?? (model.healthUnavailable ? "Not available" : "…"),
                         color: model.health?.condition.map { $0 == "Normal" ? Theme.safe : Theme.caution } ?? Theme.textPrimary)
                    tile("Charge cycles", battery.cycleCount.map(String.init) ?? "—")
                }
                MeterBar(fraction: Double(battery.percent) / 100,
                         color: battery.percent <= 20 && !battery.onPower ? Theme.danger : Theme.safe, height: 6)
                Text(detail(battery)).font(Theme.caption).foregroundStyle(Theme.textSecondary)
            } else {
                Text("This Mac has no battery.").font(Theme.caption).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func detail(_ battery: BatteryInfo) -> String {
        var parts = [battery.statusText]
        if let watts = battery.adapterWatts { parts.append("\(watts) W adapter") }
        if let minutes = battery.minutesRemaining, !battery.isFull, battery.isCharging || !battery.onPower {
            parts.append("\(minutes / 60) h \(minutes % 60) min " + (battery.isCharging ? "until full" : "left"))
        }
        if let rated = battery.ratedCycles { parts.append("battery is rated for \(rated) cycles") }
        return parts.joined(separator: " · ")
    }

    private var temperatureSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Temperature")
            LazyVGrid(columns: columns, spacing: 10) {
                if let value = model.temperatures.chip { tile("Chip", degrees(value), color: heat(value)) }
                if let value = model.temperatures.chipHottest { tile("Hottest spot", degrees(value), color: heat(value)) }
                if let value = model.temperatures.battery { tile("Battery", degrees(value)) }
                if let value = model.temperatures.storage { tile("SSD", degrees(value)) }
                tile("Overall", thermal.text, color: thermal.color)
            }
            if model.temperatures.isEmpty {
                Text("The temperature sensors can't be read on this Mac.")
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func degrees(_ value: Double) -> String { "\(Int(value.rounded()))°C" }

    private func heat(_ value: Double) -> Color {
        value >= 95 ? Theme.danger : value >= 80 ? Theme.caution : Theme.textPrimary
    }

    private var thermal: (text: String, color: Color) {
        switch model.thermalState {
        case .nominal: return ("Normal", Theme.safe)
        case .fair: return ("Warm", Theme.textPrimary)
        case .serious: return ("High", Theme.caution)
        case .critical: return ("Critical", Theme.danger)
        @unknown default: return ("Unknown", Theme.textSecondary)
        }
    }

    private var energySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Using the most energy now")
            if let users = model.energyUsers {
                if users.isEmpty {
                    Text("Nothing is using much energy.").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
                ForEach(users) { user in
                    VStack(spacing: 5) {
                        HStack {
                            Text(user.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                            Spacer()
                            Text(String(format: "%.1f", user.impact)).font(Theme.number(12, weight: .medium))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        MeterBar(fraction: user.impact / max(users[0].impact, 1), color: Theme.caution, height: 3)
                    }
                }
                Text("Energy impact, the same score Activity Monitor shows.")
                    .font(Theme.caption).foregroundStyle(Theme.textTertiary)
            } else if model.energyUnavailable {
                Text("macOS didn't share energy figures this time. They'll appear on the next refresh.")
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary)
            } else {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Measuring…").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }
}
