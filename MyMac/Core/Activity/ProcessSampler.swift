import Foundation

/// One process at one moment.
struct ProcessSample: Identifiable, Hashable, Sendable {
    var pid: Int32
    var ppid: Int32
    var uid: UInt32
    var name: String
    var path: String?
    var startMicros: UInt64
    /// Physical footprint, as Activity Monitor's Memory column. Nil when macOS won't say (other users' processes).
    var memory: Int64?
    /// Percent of one core (can pass 100 for multi-threaded work, like Activity Monitor).
    var cpu: Double
    var threads: Int?
    var appBundlePath: String?
    var isRegularApp: Bool
    var isAppleSigned: Bool
    var verdict: ProcessPolicy.Verdict

    var id: Int32 { pid }
    var startDate: Date { Date(timeIntervalSince1970: Double(startMicros) / 1_000_000) }
    var appName: String? {
        appBundlePath.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }
    }
    var displayName: String { isRegularApp ? (appName ?? name) : name }
    var isSystem: Bool { verdict.isProtected }

    var facts: ProcessPolicy.Facts {
        ProcessPolicy.Facts(pid: pid, ppid: ppid, uid: uid, name: name, path: path, isRegularApp: isRegularApp,
                            isAppleSigned: isAppleSigned, appBundlePath: appBundlePath)
    }
}

/// An app with all its helper processes, or a single process that isn't part of an app.
struct ProcessGroup: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var appBundlePath: String?
    var processes: [ProcessSample]

    var memory: Int64 { processes.reduce(0) { $0 + ($1.memory ?? 0) } }
    var cpu: Double { processes.reduce(0) { $0 + $1.cpu } }
    /// The app's own process (the one with the Dock icon), if it is running.
    var main: ProcessSample? {
        processes.first(where: \.isRegularApp) ?? (processes.count == 1 ? processes.first : nil)
    }
    /// What can be done to the group as a whole: through its main process.
    var verdict: ProcessPolicy.Verdict {
        main?.verdict ?? .caution("Helpers of an app that isn't open. Quit them one by one.")
    }
    var isSystem: Bool { processes.allSatisfy(\.isSystem) }

    /// Groups helpers under their outermost app bundle.
    static func make(_ processes: [ProcessSample]) -> [ProcessGroup] {
        var groups: [String: ProcessGroup] = [:]
        for p in processes {
            let key = p.appBundlePath ?? "pid:\(p.pid)"
            if groups[key] == nil {
                groups[key] = ProcessGroup(id: key, name: p.appName ?? p.name, appBundlePath: p.appBundlePath, processes: [])
            }
            groups[key]?.processes.append(p)
        }
        return Array(groups.values)
    }
}

/// Reads every process, keeping the previous CPU times to turn them into percentages.
actor ProcessSampler {
    struct Snapshot: Sendable {
        var date: Date
        var memory: SystemReadings.Memory
        /// Busy fraction per core, 0…1.
        var cores: [Double]
        var processes: [ProcessSample]

        var cpuTotal: Double { cores.isEmpty ? 0 : cores.reduce(0, +) / Double(cores.count) }
    }

    private var previousTicks: [(busy: UInt64, total: UInt64)] = []
    private var previousCPU: [Int32: (startMicros: UInt64, nanos: UInt64)] = [:]
    private var previousDate: Date?
    private let context = ProcessPolicy.Context.current()

    /// `regularApps` are the pids of apps with a Dock icon (read from NSWorkspace on the main thread).
    func sample(regularApps: Set<Int32>) -> Snapshot {
        let now = Date()
        let elapsedNanos = previousDate.map { max(1, now.timeIntervalSince($0) * 1e9) }
        let ticks = SystemReadings.cpuTicks()
        let cores = previousTicks.isEmpty ? ticks.map { _ in 0.0 }
            : SystemReadings.coreUsage(previous: previousTicks, current: ticks)
        previousTicks = ticks

        var processes: [ProcessSample] = []
        var seenCPU: [Int32: (UInt64, UInt64)] = [:]
        for pid in LibProc.allPIDs() {
            guard let info = LibProc.bsdInfo(pid) else { continue }
            let path = LibProc.path(pid)
            let usage = LibProc.usage(pid)
            var cpu = 0.0
            if let usage {
                seenCPU[pid] = (info.startMicros, usage.cpuNanos)
                if let elapsedNanos, let old = previousCPU[pid], old.startMicros == info.startMicros {
                    cpu = Self.cpuPercent(previousNanos: old.nanos, currentNanos: usage.cpuNanos, elapsedNanos: elapsedNanos)
                }
            }
            let isRegular = regularApps.contains(pid)
            // Signatures only change the verdict for the user's own programs outside macOS's folders and /Applications.
            var apple = false
            if info.uid == context.currentUID, let path, !path.hasPrefix("/Applications/"),
               !ProcessPolicy.systemPrefixes.contains(where: path.hasPrefix) {
                apple = LibProc.isAppleSigned(path)
            }
            var sample = ProcessSample(
                pid: pid, ppid: info.ppid, uid: info.uid, name: info.name, path: path,
                startMicros: info.startMicros, memory: usage?.footprint, cpu: cpu,
                threads: LibProc.threadCount(pid),
                appBundlePath: path.flatMap(LibProc.outermostAppBundle), isRegularApp: isRegular,
                isAppleSigned: apple, verdict: .allowed)
            sample.verdict = ProcessPolicy.evaluate(sample.facts, in: context)
            processes.append(sample)
        }
        previousCPU = seenCPU.mapValues { (startMicros: $0.0, nanos: $0.1) }
        previousDate = now
        return Snapshot(date: now, memory: SystemReadings.memory(), cores: cores, processes: processes)
    }

    /// CPU use between two readings as a percent of one core.
    static func cpuPercent(previousNanos: UInt64, currentNanos: UInt64, elapsedNanos: Double) -> Double {
        guard currentNanos >= previousNanos, elapsedNanos > 0 else { return 0 }
        return Double(currentNanos - previousNanos) / elapsedNanos * 100
    }
}
