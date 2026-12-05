import Foundation
import SQLite3

/// RAM and CPU history in a small SQLite database (`~/Library/Application Support/My Mac/activity.sqlite`).
///
/// - `system`: one row per sample (every 10 s): memory, swap, pressure and CPU.
/// - `process`: one row per app or process per minute, for the top memory and CPU users of that minute.
final class ActivityHistoryStore: @unchecked Sendable {
    struct SystemPoint: Hashable, Sendable {
        var date: Date
        var used: Int64
        var compressed: Int64
        var swap: Int64
        var total: Int64
        var pressure: Int
        /// 0…1 across all cores.
        var cpu: Double
    }

    struct ProcessMinute: Hashable, Sendable {
        var key: String
        var name: String
        var avgMemory: Int64
        var peakMemory: Int64
        var avgCPU: Double
        var peakCPU: Double
    }

    struct Consumer: Identifiable, Hashable, Sendable {
        var key: String
        var name: String
        var avgMemory: Int64
        var peakMemory: Int64
        var avgCPU: Double
        var peakCPU: Double
        /// Minutes it was among the top users in the range.
        var minutes: Int
        var id: String { key }
    }

    private var db: OpaquePointer?
    private let lock = NSLock()
    let url: URL

    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("My Mac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("activity.sqlite")
        if sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            db = nil
            return
        }
        execute("PRAGMA journal_mode=WAL")
        execute("""
            CREATE TABLE IF NOT EXISTS system (
                ts INTEGER PRIMARY KEY, used INTEGER, compressed INTEGER, swap INTEGER, total INTEGER,
                pressure INTEGER, cpu REAL)
            """)
        execute("""
            CREATE TABLE IF NOT EXISTS process (
                minute INTEGER, key TEXT, name TEXT, avg_mem INTEGER, peak_mem INTEGER, avg_cpu REAL, peak_cpu REAL,
                PRIMARY KEY (minute, key))
            """)
        execute("CREATE INDEX IF NOT EXISTS process_minute ON process(minute)")
    }

    deinit { sqlite3_close(db) }

    var isOpen: Bool { db != nil }

    // MARK: Writing

    func insert(_ p: SystemPoint) {
        withStatement("INSERT OR REPLACE INTO system VALUES (?,?,?,?,?,?,?)") { s in
            sqlite3_bind_int64(s, 1, Int64(p.date.timeIntervalSince1970))
            sqlite3_bind_int64(s, 2, p.used)
            sqlite3_bind_int64(s, 3, p.compressed)
            sqlite3_bind_int64(s, 4, p.swap)
            sqlite3_bind_int64(s, 5, p.total)
            sqlite3_bind_int(s, 6, Int32(p.pressure))
            sqlite3_bind_double(s, 7, p.cpu)
            sqlite3_step(s)
        }
    }

    func insert(minute: Date, rows: [ProcessMinute]) {
        guard !rows.isEmpty else { return }
        let ts = Int64(minute.timeIntervalSince1970)
        lock.lock(); defer { lock.unlock() }
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        for r in rows {
            withStatementLocked("INSERT OR REPLACE INTO process VALUES (?,?,?,?,?,?,?)") { s in
                sqlite3_bind_int64(s, 1, ts)
                bindText(s, 2, r.key)
                bindText(s, 3, r.name)
                sqlite3_bind_int64(s, 4, r.avgMemory)
                sqlite3_bind_int64(s, 5, r.peakMemory)
                sqlite3_bind_double(s, 6, r.avgCPU)
                sqlite3_bind_double(s, 7, r.peakCPU)
                sqlite3_step(s)
            }
        }
        sqlite3_exec(db, "COMMIT", nil, nil, nil)
    }

    /// Deletes everything older than `days`.
    func prune(keepingDays days: Int, now: Date = Date()) {
        let cutoff = Int64(now.addingTimeInterval(-Double(days) * 86_400).timeIntervalSince1970)
        withStatement("DELETE FROM system WHERE ts < ?") { s in sqlite3_bind_int64(s, 1, cutoff); sqlite3_step(s) }
        withStatement("DELETE FROM process WHERE minute < ?") { s in sqlite3_bind_int64(s, 1, cutoff); sqlite3_step(s) }
    }

    func clear() {
        execute("DELETE FROM system")
        execute("DELETE FROM process")
        execute("VACUUM")
    }

    // MARK: Reading

    /// System history between two dates, averaged into buckets of `bucket` seconds (pressure and swap: peak).
    func systemSeries(from: Date, to: Date, bucket: Int) -> [SystemPoint] {
        var points: [SystemPoint] = []
        let sql = """
            SELECT (ts / ?) * ?, AVG(used), AVG(compressed), MAX(swap), MAX(total), MAX(pressure), AVG(cpu)
            FROM system WHERE ts BETWEEN ? AND ? GROUP BY ts / ? ORDER BY 1
            """
        withStatement(sql) { s in
            let b = Int64(max(1, bucket))
            sqlite3_bind_int64(s, 1, b)
            sqlite3_bind_int64(s, 2, b)
            sqlite3_bind_int64(s, 3, Int64(from.timeIntervalSince1970))
            sqlite3_bind_int64(s, 4, Int64(to.timeIntervalSince1970))
            sqlite3_bind_int64(s, 5, b)
            while sqlite3_step(s) == SQLITE_ROW {
                points.append(SystemPoint(
                    date: Date(timeIntervalSince1970: Double(sqlite3_column_int64(s, 0))),
                    used: Int64(sqlite3_column_double(s, 1)), compressed: Int64(sqlite3_column_double(s, 2)),
                    swap: sqlite3_column_int64(s, 3), total: sqlite3_column_int64(s, 4),
                    pressure: Int(sqlite3_column_int(s, 5)), cpu: sqlite3_column_double(s, 6)))
            }
        }
        return points
    }

    /// The apps and processes that used the most memory (or CPU) between two dates.
    func topConsumers(from: Date, to: Date, byCPU: Bool = false, limit: Int = 30) -> [Consumer] {
        var result: [Consumer] = []
        let order = byCPU ? "AVG(avg_cpu)" : "MAX(peak_mem)"
        let sql = """
            SELECT key, MAX(name), AVG(avg_mem), MAX(peak_mem), AVG(avg_cpu), MAX(peak_cpu), COUNT(*)
            FROM process WHERE minute BETWEEN ? AND ? GROUP BY key ORDER BY \(order) DESC LIMIT ?
            """
        withStatement(sql) { s in
            sqlite3_bind_int64(s, 1, Int64(from.timeIntervalSince1970))
            sqlite3_bind_int64(s, 2, Int64(to.timeIntervalSince1970))
            sqlite3_bind_int(s, 3, Int32(limit))
            while sqlite3_step(s) == SQLITE_ROW {
                result.append(Consumer(key: text(s, 0), name: text(s, 1),
                                       avgMemory: Int64(sqlite3_column_double(s, 2)), peakMemory: sqlite3_column_int64(s, 3),
                                       avgCPU: sqlite3_column_double(s, 4), peakCPU: sqlite3_column_double(s, 5),
                                       minutes: Int(sqlite3_column_int(s, 6))))
            }
        }
        return result
    }

    /// The top users in the recorded minute closest to (at or before) `date`.
    func processes(near date: Date) -> (minute: Date, rows: [ProcessMinute])? {
        var minute: Int64?
        withStatement("SELECT minute FROM process WHERE minute <= ? ORDER BY minute DESC LIMIT 1") { s in
            sqlite3_bind_int64(s, 1, Int64(date.timeIntervalSince1970) + 59)
            if sqlite3_step(s) == SQLITE_ROW { minute = sqlite3_column_int64(s, 0) }
        }
        guard let minute else { return nil }
        var rows: [ProcessMinute] = []
        withStatement("SELECT key, name, avg_mem, peak_mem, avg_cpu, peak_cpu FROM process WHERE minute = ? ORDER BY peak_mem DESC") { s in
            sqlite3_bind_int64(s, 1, minute)
            while sqlite3_step(s) == SQLITE_ROW {
                rows.append(ProcessMinute(key: text(s, 0), name: text(s, 1), avgMemory: sqlite3_column_int64(s, 2),
                                          peakMemory: sqlite3_column_int64(s, 3), avgCPU: sqlite3_column_double(s, 4),
                                          peakCPU: sqlite3_column_double(s, 5)))
            }
        }
        return (Date(timeIntervalSince1970: Double(minute)), rows)
    }

    func fileSize() -> Int64 {
        ["", "-wal", "-shm"].reduce(0) { total, suffix in
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path + suffix)[.size] as? NSNumber)?.int64Value
            return total + (size ?? 0)
        }
    }

    // MARK: SQLite helpers

    private func execute(_ sql: String) {
        lock.lock(); defer { lock.unlock() }
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func withStatement(_ sql: String, _ body: (OpaquePointer) -> Void) {
        lock.lock(); defer { lock.unlock() }
        withStatementLocked(sql, body)
    }

    private func withStatementLocked(_ sql: String, _ body: (OpaquePointer) -> Void) {
        guard let db else { return }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        body(statement)
        sqlite3_finalize(statement)
    }

    private func text(_ s: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(s, column).map { String(cString: $0) } ?? ""
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private func bindText(_ s: OpaquePointer, _ index: Int32, _ value: String) {
        sqlite3_bind_text(s, index, value, -1, Self.transient)
    }
}

/// Collects samples for the current minute and turns them into one summary row per app or process.
struct MinuteAccumulator: Sendable {
    private(set) var minute: Date?
    private var memory: [String: [Int64]] = [:]
    private var cpu: [String: [Double]] = [:]
    private var names: [String: String] = [:]

    /// Adds one sample of grouped usage. Returns the finished previous minute's rows when a new minute starts.
    mutating func add(date: Date, groups: [(key: String, name: String, memory: Int64, cpu: Double)],
                      keepTop: Int = 20) -> (minute: Date, rows: [ActivityHistoryStore.ProcessMinute])? {
        let thisMinute = Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 60) * 60)
        var finished: (Date, [ActivityHistoryStore.ProcessMinute])?
        if let minute, minute != thisMinute {
            finished = (minute, summary(keepTop: keepTop))
            memory = [:]; cpu = [:]; names = [:]
        }
        minute = thisMinute
        for g in groups {
            memory[g.key, default: []].append(g.memory)
            cpu[g.key, default: []].append(g.cpu)
            names[g.key] = g.name
        }
        return finished
    }

    /// The top users by peak memory plus the top users by average CPU.
    func summary(keepTop: Int) -> [ActivityHistoryStore.ProcessMinute] {
        let rows = memory.keys.map { key -> ActivityHistoryStore.ProcessMinute in
            let mems = memory[key] ?? [], cpus = cpu[key] ?? []
            return ActivityHistoryStore.ProcessMinute(
                key: key, name: names[key] ?? key,
                avgMemory: mems.isEmpty ? 0 : mems.reduce(0, +) / Int64(mems.count),
                peakMemory: mems.max() ?? 0,
                avgCPU: cpus.isEmpty ? 0 : cpus.reduce(0, +) / Double(cpus.count),
                peakCPU: cpus.max() ?? 0)
        }
        let byMemory = rows.sorted { $0.peakMemory > $1.peakMemory }.prefix(keepTop)
        let byCPU = rows.sorted { $0.avgCPU > $1.avgCPU }.prefix(keepTop)
        var seen = Set<String>()
        return (Array(byMemory) + Array(byCPU)).filter { seen.insert($0.key).inserted }
    }
}
