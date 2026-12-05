import AppKit
import Foundation

enum ActivityPage: String, CaseIterable, Hashable {
    case overview, processes, ports, history

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .processes: return "Processes"
        case .ports: return "Ports"
        case .history: return "RAM History"
        }
    }
    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .processes: return "cpu.fill"
        case .ports: return "network"
        case .history: return "chart.xyaxis.line"
        }
    }
}

/// Something the user asked to stop, waiting for confirmation.
enum ActivityAction: Identifiable {
    case processes([ProcessSample])
    case container(DockerContainer)
    case brewService(formula: String, process: ProcessSample?)

    var id: String {
        switch self {
        case .processes(let list): return "p:" + list.map { "\($0.pid)" }.joined(separator: ",")
        case .container(let c): return "c:" + c.id
        case .brewService(let f, _): return "b:" + f
        }
    }
}

struct ActivitySuggestion: Identifiable, Hashable {
    enum Kind: Hashable { case memory, cpu, longRunning }
    var kind: Kind
    var title: String
    var detail: String
    var target: ProcessSample
    var icon: String { kind == .memory ? "memorychip" : kind == .cpu ? "flame" : "clock.badge.exclamationmark" }
    var id: String { "\(kind)-\(target.pid)" }
}

struct LivePoint: Identifiable, Hashable {
    var date: Date
    var memoryUsed: Int64
    var memoryTotal: Int64
    var cpu: Double
    var id: Date { date }
}

@MainActor
final class ActivityModel: ObservableObject {
    // Live readings
    @Published private(set) var memory: SystemReadings.Memory?
    @Published private(set) var cores: [Double] = []
    @Published private(set) var cpuTotal: Double = 0
    @Published private(set) var processes: [ProcessSample] = []
    @Published private(set) var groups: [ProcessGroup] = []
    @Published private(set) var live: [LivePoint] = []
    @Published private(set) var suggestions: [ActivitySuggestion] = []
    @Published private(set) var lastSample: Date?

    // Ports
    @Published private(set) var ports: [ListeningPort] = []
    @Published private(set) var containers: [DockerContainer] = []
    @Published private(set) var isScanningPorts = false
    @Published var includeUDP = false { didSet { refreshPorts() } }

    // Stopping
    @Published var pendingAction: ActivityAction?
    @Published var isStopping = false
    @Published var lastStopReport: String?

    // History settings
    @Published var recordHistory: Bool {
        didSet { defaults.set(recordHistory, forKey: Key.record); wake() }
    }
    @Published var historyDays: Int {
        didSet { defaults.set(historyDays, forKey: Key.days); store.prune(keepingDays: historyDays) }
    }

    let store: ActivityHistoryStore
    private let sampler = ProcessSampler()
    private let shell: ShellRunner
    private let log: LogStore
    private let defaults: UserDefaults
    private var accumulator = MinuteAccumulator()
    private var groupCPU: [String: [Double]] = [:]
    private var lastStored: Date?
    private var lastPrune = Date.distantPast
    private var interest = 0
    private var wakeRequested = false
    private var loop: Task<Void, Never>?

    private enum Key { static let record = "activityRecordHistory", days = "activityHistoryDays" }
    static let liveWindow: TimeInterval = 600
    static let historyInterval: TimeInterval = 10

    init(shell: ShellRunner, log: LogStore, store: ActivityHistoryStore? = nil, defaults: UserDefaults = .standard) {
        self.shell = shell
        self.log = log
        self.defaults = defaults
        self.store = store ?? ActivityHistoryStore()
        defaults.register(defaults: [Key.record: true, Key.days: 7])
        recordHistory = defaults.bool(forKey: Key.record)
        historyDays = min(30, max(1, defaults.integer(forKey: Key.days)))
    }

    // MARK: Sampling loop

    /// Starts the background loop (history recording and live data). Call once at launch.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.interest > 0 || self.recordHistory { await self.tick() }
                await self.sleep(seconds: self.interest > 0 ? 2 : Self.historyInterval)
            }
        }
    }

    func stop() { loop?.cancel(); loop = nil }

    /// Views showing live data call this on appear/disappear: sampling speeds up to every 2 seconds.
    func setLive(_ on: Bool) {
        interest = max(0, interest + (on ? 1 : -1))
        if on { wake() }
    }

    private func wake() { wakeRequested = true }

    private func sleep(seconds: TimeInterval) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !wakeRequested, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        wakeRequested = false
    }

    /// Takes one sample now.
    func tick() async {
        let regular = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .map(\.processIdentifier))
        let snap = await sampler.sample(regularApps: regular)
        apply(snap)
    }

    private func apply(_ snap: ProcessSampler.Snapshot) {
        memory = snap.memory
        cores = snap.cores
        cpuTotal = snap.cpuTotal
        processes = snap.processes
        groups = ProcessGroup.make(snap.processes)
        lastSample = snap.date

        live.append(LivePoint(date: snap.date, memoryUsed: snap.memory.used, memoryTotal: snap.memory.total,
                              cpu: snap.cpuTotal))
        live.removeAll { snap.date.timeIntervalSince($0.date) > Self.liveWindow }

        for g in groups {
            groupCPU[g.id, default: []].append(g.cpu)
            if groupCPU[g.id]!.count > 15 { groupCPU[g.id]!.removeFirst() }
        }
        let present = Set(groups.map(\.id))
        groupCPU = groupCPU.filter { present.contains($0.key) }

        suggestions = makeSuggestions()
        if recordHistory { record(snap) }
    }

    // MARK: History

    private func record(_ snap: ProcessSampler.Snapshot) {
        if let lastStored, snap.date.timeIntervalSince(lastStored) < Self.historyInterval - 0.5 { return }
        lastStored = snap.date
        let point = ActivityHistoryStore.SystemPoint(
            date: snap.date, used: snap.memory.used, compressed: snap.memory.compressed, swap: snap.memory.swapUsed,
            total: snap.memory.total, pressure: snap.memory.pressureLevel, cpu: snap.cpuTotal)
        let entries = groups.map { g in
            (key: Self.historyKey(g), name: g.name, memory: g.memory, cpu: g.cpu)
        }
        let finished = accumulator.add(date: snap.date, groups: entries)
        let store = store, days = historyDays
        let prune = Date().timeIntervalSince(lastPrune) > 3600
        if prune { lastPrune = Date() }
        Task.detached(priority: .utility) {
            store.insert(point)
            if let finished { store.insert(minute: finished.minute, rows: finished.rows) }
            if prune { store.prune(keepingDays: days) }
        }
    }

    /// Apps are recorded by bundle, other processes by name, so restarts of the same program add up.
    static func historyKey(_ g: ProcessGroup) -> String {
        g.appBundlePath ?? "proc:" + g.name
    }

    func clearHistory() {
        let store = store
        Task.detached { store.clear() }
    }

    // MARK: Suggestions

    private func makeSuggestions() -> [ActivitySuggestion] {
        guard let memory else { return [] }
        var result: [ActivitySuggestion] = []
        let memoryThreshold = max(Int64(1_500_000_000), memory.total / 12)
        for g in groups where g.memory >= memoryThreshold {
            guard let main = g.main, main.verdict.canQuit else { continue }
            result.append(ActivitySuggestion(
                kind: .memory, title: "\(g.name) is using \(ByteFormat.string(g.memory)) of memory",
                detail: g.processes.count > 1 ? "Across \(g.processes.count) processes." : "One process.",
                target: main))
        }
        for g in groups {
            guard let samples = groupCPU[g.id], samples.count >= 5 else { continue }
            let average = samples.reduce(0, +) / Double(samples.count)
            guard average >= 60, let main = g.main, main.verdict.canQuit else { continue }
            result.append(ActivitySuggestion(
                kind: .cpu, title: "\(g.name) has been using \(Int(average))% CPU",
                detail: "Steadily, over the last \(samples.count) readings.", target: main))
        }
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        for port in ports where port.proto == .tcp && PortScanner.devPortRange.contains(port.port) {
            guard let p = byPID[port.pid], !p.isRegularApp, p.verdict.canQuit,
                  Date().timeIntervalSince(p.startDate) > 86_400 else { continue }
            let days = Int(Date().timeIntervalSince(p.startDate) / 86_400)
            result.append(ActivitySuggestion(
                kind: .longRunning, title: "\(p.name) on port \(port.port) has been running for \(days) day\(days == 1 ? "" : "s")",
                detail: LibProc.workingDirectory(p.pid).map { "In \(($0 as NSString).abbreviatingWithTildeInPath)." }
                    ?? "A development server you may have forgotten.",
                target: p))
        }
        var seen = Set<Int32>()
        return result.filter { seen.insert($0.target.pid).inserted }
    }

    // MARK: Ports

    func refreshPorts() {
        guard !isScanningPorts else { return }
        isScanningPorts = true
        let shell = shell, udp = includeUDP
        Task {
            async let tcp = shell.run("lsof", PortScanner.tcpArguments, timeout: 20, quiet: true)
            async let udpResult = udp ? shell.run("lsof", PortScanner.udpArguments, timeout: 20, quiet: true) : nil
            async let docker = shell.which("docker") != nil
                ? shell.run("docker", PortScanner.dockerArguments, timeout: 10, quiet: true) : nil
            var found = PortScanner.parseLsof(await tcp.stdout)
            if let u = await udpResult { found += PortScanner.parseLsof(u.stdout) }
            let dockerResult = await docker
            containers = dockerResult.map { $0.succeeded ? PortScanner.parseDockerPs($0.stdout) : [] } ?? []
            ports = found
            isScanningPorts = false
            if processes.isEmpty { await tick() }
            suggestions = makeSuggestions()
        }
    }

    func container(forPort port: Int) -> DockerContainer? {
        containers.first { $0.hostPorts.contains(port) }
    }

    func process(pid: Int32) -> ProcessSample? { processes.first { $0.pid == pid } }

    // MARK: Stopping

    /// Asks for confirmation. Only processes the policy allows are accepted; protected ones are dropped.
    func requestStop(_ list: [ProcessSample]) {
        let allowed = list.filter(\.verdict.canQuit)
        guard !allowed.isEmpty else { return }
        // Caution items are stopped one at a time: a batch only keeps the fully allowed ones.
        if allowed.count > 1, allowed.contains(where: { $0.verdict != .allowed }) {
            let safe = allowed.filter { $0.verdict == .allowed }
            pendingAction = .processes(safe.isEmpty ? [allowed[0]] : safe)
        } else {
            pendingAction = .processes(allowed)
        }
    }

    func perform(_ action: ActivityAction, force: Bool) {
        pendingAction = nil
        isStopping = true
        Task {
            var lines: [String] = []
            switch action {
            case .processes(let list):
                for p in list {
                    let mode: ProcessStopper.Mode = (force && p.verdict.canForceQuit) ? .forceQuit : .quit
                    let result = await ProcessStopper.stop(p, mode: mode)
                    let verb = mode == .forceQuit ? "Force quit" : "Quit"
                    log.append(LogEntry(kind: result.succeeded ? .info : .error,
                                        text: "\(verb) \(p.displayName) (PID \(p.pid), \(p.path ?? "unknown path")): \(result.message)"))
                    lines.append("\(p.displayName): \(result.message)")
                }
            case .container(let c):
                let r = await shell.run("docker", ["stop", c.id], timeout: 60)
                lines.append(r.succeeded ? "Stopped container \(c.name)." : "Couldn't stop \(c.name): \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
            case .brewService(let formula, _):
                let r = await shell.run("brew", ["services", "stop", formula], timeout: 60)
                lines.append(r.succeeded ? "Stopped the \(formula) service." : "Couldn't stop \(formula): \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            isStopping = false
            lastStopReport = lines.joined(separator: "\n")
            await tick()
            if !ports.isEmpty || action.isPortRelated { refreshPorts() }
        }
    }
}

private extension ActivityAction {
    var isPortRelated: Bool {
        switch self {
        case .processes: return false
        case .container, .brewService: return true
        }
    }
}
