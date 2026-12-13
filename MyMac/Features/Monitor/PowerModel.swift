import AppKit

/// Battery, temperatures and the apps using the most energy, read while the page is open.
@MainActor
final class PowerModel: ObservableObject {
    @Published private(set) var battery: BatteryInfo?
    @Published private(set) var health: BatteryHealth?
    @Published private(set) var temperatures = Temperatures()
    @Published private(set) var thermalState = ProcessInfo.ThermalState.nominal
    /// Nil until the first measurement finishes.
    @Published private(set) var energyUsers: [EnergyUser]?
    @Published private(set) var hasRead = false

    private let shell: ShellRunner

    init(shell: ShellRunner) { self.shell = shell }

    /// Battery and temperatures: cheap, so every few seconds.
    func readSensors() async {
        let reading = await Task.detached { (PowerReader.battery(), SensorReader.temperatures()) }.value
        battery = reading.0
        temperatures = reading.1
        thermalState = ProcessInfo.processInfo.thermalState
        hasRead = true
    }

    /// Health changes over months, and asking for it is slow, so once is enough.
    func readHealth() async {
        guard health == nil else { return }
        let result = await shell.run("system_profiler", ["SPPowerDataType", "-json"], timeout: 30, quiet: true)
        if result.succeeded { health = BatteryHealth.parse(result.stdout) }
    }

    func readEnergy() async {
        let result = await shell.run("top", ["-l", "2", "-n", "20", "-o", "power", "-stats", "pid,power,command"],
                                     timeout: 30, quiet: true)
        guard result.succeeded else { return }
        energyUsers = EnergyUser.parse(result.stdout).map { user in
            // top cuts names short; apps know their full name.
            var user = user
            if let full = NSRunningApplication(processIdentifier: user.pid)?.localizedName { user.name = full }
            return user
        }
    }
}
