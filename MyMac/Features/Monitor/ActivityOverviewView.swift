import Charts
import SwiftUI

struct ActivityOverviewView: View {
    @ObservedObject var model: ActivityModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageIntro("How hard your Mac is working right now, and which apps are responsible.")
            if let memory = model.memory {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if memory.pressureLevel >= 2 {
                            Banner(style: memory.pressureLevel >= 4 ? .error : .warning,
                                   title: "Memory is \(Theme.pressureLabel(memory.pressureLevel).lowercased())",
                                   message: "This can make your Mac feel slow. Quitting one of the apps below "
                                       + "frees memory straight away.")
                        }
                        HStack(alignment: .top, spacing: 12) {
                            MemoryCard(memory: memory)
                            CPUCard(total: model.cpuTotal, cores: model.cores)
                        }
                        LiveChartsCard(points: model.live)
                        if !model.suggestions.isEmpty { suggestions }
                        HStack(alignment: .top, spacing: 12) {
                            TopList(title: "Using the most memory", icon: "memorychip", model: model,
                                    groups: Array(visibleGroups.sorted { $0.memory > $1.memory }.prefix(6)),
                                    value: { ByteFormat.string($0.memory) })
                            TopList(title: "Using the most processor", icon: "cpu", model: model,
                                    groups: Array(visibleGroups.sorted { $0.cpu > $1.cpu }.prefix(6)),
                                    value: { ActivityFormat.cpu($0.cpu) })
                        }
                    }
                    .padding(.horizontal, Theme.margin).padding(.bottom, 20)
                }
            } else {
                EmptyState(icon: "gauge", title: "Reading memory and CPU…", loading: true)
            }
        }
        .liveActivity(model)
        .task { if model.ports.isEmpty { model.refreshPorts() } }
    }

    private var visibleGroups: [ProcessGroup] { model.groups.filter { $0.memory > 0 || $0.cpu > 0 } }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Suggestions")
            ForEach(model.suggestions) { SuggestionRow(model: model, suggestion: $0) }
        }
    }
}

private struct MemoryCard: View {
    let memory: SystemReadings.Memory

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Theme.stroke, lineWidth: 10)
                Circle().trim(from: 0, to: memory.usedFraction)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(Int(memory.usedFraction * 100))%").font(Theme.number(20))
                    Text("used").font(Theme.caption).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(width: 96, height: 96)
            .animation(.easeOut(duration: 0.4), value: memory.usedFraction)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SectionTitle("Memory")
                    Spacer()
                    Pill(text: Theme.pressureLabel(memory.pressureLevel),
                         color: Theme.pressureColor(memory.pressureLevel))
                }
                Text("\(ByteFormat.string(memory.used)) of \(ByteFormat.string(memory.total))").font(Theme.number(18))
                row("Apps", memory.app, Theme.accent)
                row("macOS itself", memory.wired, Theme.textSecondary)
                row("Squeezed to fit", memory.compressed, Theme.caution)
                row("Recently used files", memory.cached, Theme.safe)
                row("Overflow to disk", memory.swapUsed, Theme.danger)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16)
    }

    private func row(_ label: String, _ bytes: Int64, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(Theme.caption).foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(ByteFormat.string(bytes)).font(Theme.number(11.5, weight: .medium))
        }
    }
}

private struct CPUCard: View {
    let total: Double
    let cores: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle("Processor")
                Spacer()
                Text("\(cores.count) cores").font(Theme.caption).foregroundStyle(Theme.textTertiary)
            }
            Text("\(Int((total * 100).rounded()))%").font(Theme.number(30)).foregroundStyle(Theme.activity)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(cores.enumerated()), id: \.offset) { _, value in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2).fill(Theme.stroke)
                        RoundedRectangle(cornerRadius: 2).fill(value > 0.8 ? Theme.caution : Theme.activity)
                            .frame(height: max(2, 56 * value))
                    }
                    .frame(height: 56)
                }
            }
            .animation(.easeOut(duration: 0.3), value: cores)
        }
        .frame(width: 260)
        .card(padding: 16)
    }
}

private struct LiveChartsCard: View {
    let points: [LivePoint]

    var body: some View {
        HStack(spacing: 16) {
            chart(title: "Memory used", color: Theme.accent, unit: "%") { p in
                p.memoryTotal > 0 ? Double(p.memoryUsed) / Double(p.memoryTotal) * 100 : 0
            }
            chart(title: "Processor", color: Theme.activity, unit: "%") { $0.cpu * 100 }
        }
        .card(padding: 16)
    }

    private func chart(title: String, color: Color, unit: String, value: @escaping (LivePoint) -> Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionTitle(title)
                Spacer()
                Text("Last 10 minutes").font(Theme.caption).foregroundStyle(Theme.textTertiary)
            }
            Chart(points) { p in
                AreaMark(x: .value("Time", p.date), y: .value(title, value(p)))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", p.date), y: .value(title, value(p)))
                    .foregroundStyle(color)
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in
                AxisGridLine().foregroundStyle(Theme.stroke)
                AxisValueLabel { Text("\(v.as(Int.self) ?? 0)\(unit)").font(Theme.caption) }
            } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.hour().minute()).font(Theme.caption)
            } }
            .frame(height: 110)
        }
    }
}

private struct TopList: View {
    let title: String
    let icon: String
    @ObservedObject var model: ActivityModel
    let groups: [ProcessGroup]
    let value: (ProcessGroup) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(Theme.headline)
            ForEach(groups) { g in
                HStack(spacing: 10) {
                    ProcessIcon(appBundlePath: g.appBundlePath, isSystem: g.isSystem, size: 22)
                    Text(g.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    if g.processes.count > 1 {
                        Text("\(g.processes.count)").font(Theme.caption).foregroundStyle(Theme.textTertiary)
                    }
                    Spacer()
                    Text(value(g)).font(Theme.number(12, weight: .semibold))
                    if let main = g.main, main.verdict.canQuit {
                        Button { model.requestStop([main]) } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(GhostIconButtonStyle(tint: Theme.danger))
                            .help("Quit \(g.name)…")
                    } else {
                        Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Theme.textTertiary)
                            .frame(width: 26).help(g.verdict.reason ?? "Protected")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
    }
}
