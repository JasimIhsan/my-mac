import Charts
import SwiftUI

struct ActivityHistoryView: View {
    @ObservedObject var model: ActivityModel

    enum Range: String, CaseIterable, Identifiable {
        case hour = "1 hour", day = "24 hours", week = "7 days"
        var id: String { rawValue }
        var seconds: TimeInterval { self == .hour ? 3600 : self == .day ? 86_400 : 7 * 86_400 }
        /// Chart bucket: raw samples for an hour, 2 minutes for a day, 15 minutes for a week.
        var bucket: Int { self == .hour ? 10 : self == .day ? 120 : 900 }
    }

    @State private var range: Range = .day
    @State private var byCPU = false
    @State private var series: [ActivityHistoryStore.SystemPoint] = []
    @State private var consumers: [ActivityHistoryStore.Consumer] = []
    @State private var selectedDate: Date?
    @State private var moment: (minute: Date, rows: [ActivityHistoryStore.ProcessMinute])?
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "RAM History",
                       subtitle: "Memory and CPU over time, and which apps used them. Click the chart to see any moment.",
                       icon: ActivityPage.history.icon, color: Theme.activity) {
                Picker("Range", selection: $range) {
                    ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if !model.recordHistory {
                Banner(style: .info, title: "History recording is off",
                       message: "Turn it on to record memory and CPU every 10 seconds while My Mac is open.",
                       actionTitle: "Turn On", action: { model.recordHistory = true })
                    .padding(.horizontal, 24).padding(.bottom, 12)
            }
            if series.isEmpty {
                EmptyState(icon: "chart.xyaxis.line", title: loaded ? "No history yet" : "Loading…",
                           message: loaded ? "My Mac records memory and CPU every 10 seconds while it's open "
                               + "(also from the menu bar). Check back in a few minutes." : nil,
                           loading: !loaded)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        charts
                        HStack(alignment: .top, spacing: 12) {
                            momentCard
                            consumersCard
                        }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 20)
                }
            }
        }
        .task(id: range) {
            // Load now, then refresh every 30 seconds while the page is open.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        .onChange(of: byCPU) { _ in Task { await load() } }
        .onChange(of: selectedDate) { date in
            guard let date else { moment = nil; return }
            let store = model.store
            Task {
                let result = await Task.detached { store.processes(near: date) }.value
                moment = result
            }
        }
    }

    private func load() async {
        let store = model.store, range = range, byCPU = byCPU
        let to = Date(), from = to.addingTimeInterval(-range.seconds)
        let (points, top) = await Task.detached(priority: .userInitiated) {
            (store.systemSeries(from: from, to: to, bucket: range.bucket),
             store.topConsumers(from: from, to: to, byCPU: byCPU, limit: 25))
        }.value
        series = points
        consumers = top
        loaded = true
    }

    // MARK: Charts

    private var maxMemory: Double {
        Double(series.map(\.total).max() ?? 0) / 1_073_741_824
    }

    private var charts: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("MEMORY USED").font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
                Spacer()
                legend("Used", Theme.accent)
                legend("Compressed", Theme.caution)
                legend("Swap", Theme.danger)
                legend("High pressure", Theme.danger, dot: true)
            }
            Chart {
                ForEach(series, id: \.date) { p in
                    AreaMark(x: .value("Time", p.date), y: .value("GB", gb(p.used)), series: .value("Kind", "Used"))
                        .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.4), Theme.accent.opacity(0.03)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Time", p.date), y: .value("GB", gb(p.used)), series: .value("Kind", "Used"))
                        .foregroundStyle(Theme.accent)
                    LineMark(x: .value("Time", p.date), y: .value("GB", gb(p.compressed)), series: .value("Kind", "Compressed"))
                        .foregroundStyle(Theme.caution)
                    LineMark(x: .value("Time", p.date), y: .value("GB", gb(p.swap)), series: .value("Kind", "Swap"))
                        .foregroundStyle(Theme.danger.opacity(0.8))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    if p.pressure >= 2 {
                        PointMark(x: .value("Time", p.date), y: .value("GB", gb(p.used)))
                            .foregroundStyle(Theme.pressureColor(p.pressure)).symbolSize(18)
                    }
                }
                if let selectedDate {
                    RuleMark(x: .value("Selected", selectedDate)).foregroundStyle(Theme.textSecondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartYScale(domain: 0...max(1, maxMemory))
            .chartYAxis { AxisMarks { v in
                AxisGridLine().foregroundStyle(Theme.stroke)
                AxisValueLabel { Text("\(v.as(Double.self).map { String(format: "%.0f", $0) } ?? "") GB").font(Theme.caption) }
            } }
            .chartXAxis { xAxis }
            .chartOverlay { proxy in selectionOverlay(proxy) }
            .frame(height: 200)

            Text("CPU").font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
            Chart {
                ForEach(series, id: \.date) { p in
                    AreaMark(x: .value("Time", p.date), y: .value("CPU", p.cpu * 100))
                        .foregroundStyle(LinearGradient(colors: [Theme.activity.opacity(0.35), Theme.activity.opacity(0.03)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Time", p.date), y: .value("CPU", p.cpu * 100)).foregroundStyle(Theme.activity)
                }
                if let selectedDate {
                    RuleMark(x: .value("Selected", selectedDate)).foregroundStyle(Theme.textSecondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0, 50, 100]) { v in
                AxisGridLine().foregroundStyle(Theme.stroke)
                AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").font(Theme.caption) }
            } }
            .chartXAxis { xAxis }
            .chartOverlay { proxy in selectionOverlay(proxy) }
            .frame(height: 100)
        }
        .card(padding: 16)
    }

    private var xAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 6)) { _ in
            AxisGridLine().foregroundStyle(Theme.stroke)
            if range == .week {
                AxisValueLabel(format: .dateTime.weekday(.abbreviated).hour()).font(Theme.caption)
            } else {
                AxisValueLabel(format: .dateTime.hour().minute()).font(Theme.caption)
            }
        }
    }

    private func selectionOverlay(_ proxy: ChartProxy) -> some View {
        GeometryReader { geo in
            Rectangle().fill(.clear).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let x = value.location.x - geo[proxy.plotAreaFrame].origin.x
                    if let date: Date = proxy.value(atX: x) { selectedDate = date }
                })
        }
    }

    private func legend(_ text: String, _ color: Color, dot: Bool = false) -> some View {
        HStack(spacing: 4) {
            if dot { Circle().fill(color).frame(width: 6, height: 6) } else { Capsule().fill(color).frame(width: 12, height: 3) }
            Text(text).font(Theme.caption).foregroundStyle(Theme.textSecondary)
        }
    }

    private func gb(_ bytes: Int64) -> Double { Double(bytes) / 1_073_741_824 }

    // MARK: Tables

    private var momentCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let moment {
                HStack {
                    Text("AT \(moment.minute.formatted(date: .abbreviated, time: .shortened).uppercased())")
                        .font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button { selectedDate = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(GhostIconButtonStyle()).help("Clear")
                }
                let peak = moment.rows.map(\.peakMemory).max() ?? 1
                ForEach(moment.rows.prefix(15), id: \.key) { row in
                    consumerRow(name: row.name, key: row.key, memory: row.peakMemory, cpu: row.avgCPU,
                                fraction: Double(row.peakMemory) / Double(max(peak, 1)))
                }
            } else {
                Text("PICK A MOMENT").font(Theme.overline).tracking(0.8).foregroundStyle(Theme.textSecondary)
                Text("Click or drag on a chart to see which apps were using memory and CPU at that time.")
                    .font(Theme.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
    }

    private var consumersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TOP CONSUMERS · \(range.rawValue.uppercased())").font(Theme.overline).tracking(0.8)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Picker("", selection: $byCPU) {
                    Text("Memory").tag(false)
                    Text("CPU").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
            }
            if consumers.isEmpty {
                Text("Nothing recorded in this range yet.").font(Theme.caption).foregroundStyle(Theme.textSecondary)
            }
            let peak = byCPU ? (consumers.map(\.avgCPU).max() ?? 1) : Double(consumers.map(\.peakMemory).max() ?? 1)
            ForEach(consumers.prefix(15)) { c in
                consumerRow(name: c.name, key: c.key, memory: c.peakMemory, cpu: c.avgCPU,
                            fraction: byCPU ? c.avgCPU / max(peak, 1) : Double(c.peakMemory) / max(peak, 1),
                            extra: "avg \(ByteFormat.string(c.avgMemory)) · \(minutesText(c.minutes))")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
    }

    private func consumerRow(name: String, key: String, memory: Int64, cpu: Double, fraction: Double,
                             extra: String? = nil) -> some View {
        let app = key.hasSuffix(".app") ? key : nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ProcessIcon(appBundlePath: app.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }, size: 18)
                Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Spacer()
                Text("peak \(ByteFormat.string(memory))").font(Theme.number(11.5, weight: .semibold))
                Text(ActivityFormat.cpu(cpu)).font(Theme.number(11, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, alignment: .trailing)
            }
            MeterBar(fraction: fraction, color: byCPU ? Theme.activity : Theme.accent, height: 3)
            if let extra { Text(extra).font(.system(size: 10.5)).foregroundStyle(Theme.textTertiary) }
        }
    }

    private func minutesText(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m in the top" : "\(minutes) min in the top"
    }
}
