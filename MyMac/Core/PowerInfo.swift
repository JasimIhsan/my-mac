import Foundation
import IOKit

struct BatteryInfo: Equatable, Sendable {
    var percent: Int
    var isCharging: Bool
    var onPower: Bool
    var isFull: Bool
    var cycleCount: Int?
    var ratedCycles: Int?
    /// Minutes until empty, or until full while charging. Nil while macOS is still estimating.
    var minutesRemaining: Int?
    var adapterWatts: Int?

    var statusText: String {
        if isCharging { return "Charging" }
        if onPower { return isFull ? "Charged" : "Plugged in, not charging" }
        return "On battery"
    }

    /// From the AppleSmartBattery registry entry.
    init?(registry: [String: Any]) {
        guard let current = registry["CurrentCapacity"] as? Int, let max = registry["MaxCapacity"] as? Int, max > 0 else {
            return nil
        }
        percent = min(100, current * 100 / max)
        isCharging = registry["IsCharging"] as? Bool ?? false
        onPower = registry["ExternalConnected"] as? Bool ?? false
        isFull = registry["FullyCharged"] as? Bool ?? false
        cycleCount = registry["CycleCount"] as? Int
        ratedCycles = registry["DesignCycleCount9C"] as? Int
        // 65535 means "don't know yet".
        let minutes = registry["TimeRemaining"] as? Int
        minutesRemaining = minutes.flatMap { $0 > 0 && $0 < 65535 ? $0 : nil }
        adapterWatts = onPower ? (registry["AdapterDetails"] as? [String: Any])?["Watts"] as? Int : nil
    }
}

struct BatteryHealth: Equatable, Sendable {
    /// What a full charge holds now compared with when new, as macOS reports it.
    var maximumCapacity: String?
    var condition: String?

    /// From `system_profiler SPPowerDataType -json`.
    static func parse(_ json: String) -> BatteryHealth? {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let sections = root["SPPowerDataType"] as? [[String: Any]],
              let info = sections.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first else { return nil }
        let condition = info["sppower_battery_health"] as? String
        return BatteryHealth(maximumCapacity: info["sppower_battery_health_maximum_capacity"] as? String,
                             condition: condition == "Good" ? "Normal" : condition)
    }
}

struct Temperatures: Equatable, Sendable {
    var chip: Double?
    var chipHottest: Double?
    var battery: Double?
    var storage: Double?

    var isEmpty: Bool { chip == nil && battery == nil && storage == nil }

    /// Groups raw sensor readings by name. Readings outside a believable range are dropped.
    static func summarize(_ readings: [(name: String, celsius: Double)]) -> Temperatures {
        let valid = readings.filter { $0.celsius > 0 && $0.celsius < 130 }
        func values(_ matches: (String) -> Bool) -> [Double] { valid.filter { matches($0.name.lowercased()) }.map(\.celsius) }
        func average(_ list: [Double]) -> Double? { list.isEmpty ? nil : list.reduce(0, +) / Double(list.count) }
        let die = values { $0.contains("tdie") }
        return Temperatures(chip: average(die), chipHottest: die.max(),
                            battery: average(values { $0.contains("battery") }),
                            storage: average(values { $0.contains("nand") }))
    }
}

struct EnergyUser: Identifiable, Equatable, Sendable {
    let pid: Int32
    var name: String
    /// macOS's energy impact score, as in Activity Monitor.
    let impact: Double
    var id: Int32 { pid }

    /// From `top -l 2 -o power -stats pid,power,command`. Only the second sample has real numbers.
    static func parse(_ output: String, limit: Int = 8) -> [EnergyUser] {
        let lines = output.components(separatedBy: "\n")
        guard let header = lines.lastIndex(where: { $0.hasPrefix("PID") }) else { return [] }
        return lines[(header + 1)...].compactMap { line -> EnergyUser? in
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count == 3, let pid = Int32(fields[0]), let impact = Double(fields[1]), impact >= 0.5 else {
                return nil
            }
            let name = fields[2].trimmingCharacters(in: .whitespaces)
            // top itself shows up because it is the one measuring.
            return name == "top" ? nil : EnergyUser(pid: pid, name: name, impact: impact)
        }
        .sorted { $0.impact > $1.impact }
        .prefix(limit).map { $0 }
    }
}

enum PowerReader {
    static func battery() -> BatteryInfo? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let registry = properties?.takeRetainedValue() as? [String: Any] else { return nil }
        return BatteryInfo(registry: registry)
    }
}

/// Reads the temperature sensors through the HID event system. Apple doesn't document these calls,
/// so each is looked up at run time and the reader simply returns nothing if one is missing.
enum SensorReader {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatching = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias CopyServices = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyProperty = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias CopyEvent = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias FloatValue = @convention(c) (AnyObject, Int32) -> Double

    private static let temperatureEvent: Int64 = 15

    static func temperatures() -> Temperatures {
        guard let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return Temperatures() }
        func function<T>(_ name: String, _ type: T.Type) -> T? {
            dlsym(library, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let create = function("IOHIDEventSystemClientCreate", Create.self),
              let setMatching = function("IOHIDEventSystemClientSetMatching", SetMatching.self),
              let copyServices = function("IOHIDEventSystemClientCopyServices", CopyServices.self),
              let copyProperty = function("IOHIDServiceClientCopyProperty", CopyProperty.self),
              let copyEvent = function("IOHIDServiceClientCopyEvent", CopyEvent.self),
              let floatValue = function("IOHIDEventGetFloatValue", FloatValue.self),
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return Temperatures() }
        // Apple's vendor page, temperature sensors.
        _ = setMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        guard let services = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return Temperatures() }
        let readings: [(name: String, celsius: Double)] = services.compactMap { service in
            guard let name = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String,
                  let event = copyEvent(service, temperatureEvent, 0, 0)?.takeRetainedValue() else { return nil }
            return (name, floatValue(event, Int32(temperatureEvent << 16)))
        }
        return Temperatures.summarize(readings)
    }
}
