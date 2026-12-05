import Darwin
import Foundation
import Security

/// Thin wrappers around libproc, Mach and sysctl. Nothing here spawns a process.
enum LibProc {
    struct BSDInfo: Hashable, Sendable {
        var pid: Int32
        var ppid: Int32
        var uid: UInt32
        var name: String
        /// Start time in microseconds since 1970: with the pid, it identifies one process run.
        var startMicros: UInt64
        /// Exited but not yet collected by its parent.
        var isZombie: Bool
        var startDate: Date { Date(timeIntervalSince1970: Double(startMicros) / 1_000_000) }
    }

    static func allPIDs() -> [Int32] {
        var capacity = Int(proc_listallpids(nil, 0)) + 64
        while true {
            var pids = [Int32](repeating: 0, count: capacity)
            let count = Int(pids.withUnsafeMutableBytes {
                proc_listallpids($0.baseAddress, Int32($0.count))
            })
            if count <= 0 { return [] }
            if count < capacity { return Array(pids.prefix(count)).filter { $0 >= 0 } }
            capacity *= 2
        }
    }

    static func bsdInfo(_ pid: Int32) -> BSDInfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        var name = withUnsafeBytes(of: info.pbi_name) { cString($0) }
        if name.isEmpty { name = withUnsafeBytes(of: info.pbi_comm) { cString($0) } }
        return BSDInfo(pid: Int32(info.pbi_pid), ppid: Int32(info.pbi_ppid), uid: info.pbi_uid, name: name,
                       startMicros: UInt64(info.pbi_start_tvsec) * 1_000_000 + UInt64(info.pbi_start_tvusec),
                       isZombie: info.pbi_status == UInt32(SZOMB))
    }

    static func path(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    /// Memory as Activity Monitor's "Memory" column (physical footprint) and total CPU time in nanoseconds.
    static func usage(_ pid: Int32) -> (footprint: Int64, cpuNanos: UInt64)? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { return nil }
        let ticks = info.ri_user_time &+ info.ri_system_time
        return (Int64(info.ri_phys_footprint), machToNanos(ticks))
    }

    static func threadCount(_ pid: Int32) -> Int? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        return Int(info.pti_threadnum)
    }

    /// The process's working directory: for a dev server, usually its project folder.
    static func workingDirectory(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { cString($0) }
        return path.isEmpty ? nil : path
    }

    static func isRunning(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    // MARK: Code signing

    private static let signatureLock = NSLock()
    private static var signatureCache: [String: Bool] = [:]
    private static let appleRequirement: SecRequirement? = {
        var req: SecRequirement?
        return SecRequirementCreateWithString("anchor apple" as CFString, [], &req) == errSecSuccess ? req : nil
    }()

    /// Whether the executable is signed by Apple itself (macOS components and Apple's apps).
    static func isAppleSigned(_ path: String) -> Bool {
        signatureLock.lock()
        if let cached = signatureCache[path] { signatureLock.unlock(); return cached }
        signatureLock.unlock()
        var result = false
        var code: SecStaticCode?
        if let requirement = appleRequirement,
           SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code {
            // Check who signed it without hashing the whole bundle, which can take seconds for big apps.
            let flags = SecCSFlags(rawValue: kSecCSDoNotValidateExecutable | kSecCSDoNotValidateResources)
            result = SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
        }
        signatureLock.lock()
        signatureCache[path] = result
        signatureLock.unlock()
        return result
    }

    /// "/Applications/Google Chrome.app" for any executable inside Chrome, including its helper apps.
    static func outermostAppBundle(_ path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    // MARK: Helpers

    private static func cString(_ raw: UnsafeRawBufferPointer) -> String {
        let bytes = raw.prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func machToNanos(_ ticks: UInt64) -> UInt64 {
        guard timebase.denom != 0 else { return ticks }
        return ticks / UInt64(timebase.denom) * UInt64(timebase.numer)
            + ticks % UInt64(timebase.denom) * UInt64(timebase.numer) / UInt64(timebase.denom)
    }
}

/// System-wide memory, swap, pressure and CPU readings.
enum SystemReadings {
    struct Memory: Hashable, Sendable {
        var total: Int64
        var app: Int64
        var wired: Int64
        var compressed: Int64
        var cached: Int64
        var free: Int64
        var swapUsed: Int64
        var swapTotal: Int64
        /// 1 normal, 2 warning, 4 critical (the kernel's memory pressure level).
        var pressureLevel: Int

        var used: Int64 { app + wired + compressed }
        var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
    }

    static func memory() -> Memory {
        let total = sysctlInt64("hw.memsize") ?? 0
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let page = Int64(vm_kernel_page_size)
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)
        var level: Int32 = 1
        var levelSize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0)

        guard result == KERN_SUCCESS else {
            return Memory(total: total, app: 0, wired: 0, compressed: 0, cached: 0, free: 0,
                          swapUsed: Int64(swap.xsu_used), swapTotal: Int64(swap.xsu_total), pressureLevel: Int(level))
        }
        let internalPages = Int64(stats.internal_page_count)
        let purgeable = Int64(stats.purgeable_count)
        return Memory(
            total: total,
            app: max(0, internalPages - purgeable) * page,
            wired: Int64(stats.wire_count) * page,
            compressed: Int64(stats.compressor_page_count) * page,
            cached: (Int64(stats.external_page_count) + purgeable) * page,
            free: Int64(stats.free_count) * page,
            swapUsed: Int64(swap.xsu_used), swapTotal: Int64(swap.xsu_total), pressureLevel: Int(level))
    }

    /// Cumulative CPU ticks per core: (busy, total).
    static func cpuTicks() -> [(busy: UInt64, total: UInt64)] {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
                == KERN_SUCCESS, let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var result: [(UInt64, UInt64)] = []
        for i in 0..<Int(cpuCount) {
            let base = i * Int(CPU_STATE_MAX)
            let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let system = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            result.append((user + system + nice, user + system + nice + idle))
        }
        return result
    }

    /// Per-core busy fraction between two tick readings.
    static func coreUsage(previous: [(busy: UInt64, total: UInt64)], current: [(busy: UInt64, total: UInt64)]) -> [Double] {
        guard previous.count == current.count else { return current.map { _ in 0 } }
        return zip(previous, current).map { old, new in
            let total = new.total &- old.total
            guard total > 0, new.total >= old.total else { return 0 }
            return min(1, Double(new.busy &- old.busy) / Double(total))
        }
    }

    private static func sysctlInt64(_ name: String) -> Int64? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }
}
