import XCTest
@testable import MyMac

final class PowerInfoTests: XCTestCase {
    func testReadsTheBatteryRegistry() throws {
        let battery = try XCTUnwrap(BatteryInfo(registry: [
            "CurrentCapacity": 80, "MaxCapacity": 100, "IsCharging": false, "ExternalConnected": false,
            "CycleCount": 172, "TimeRemaining": 135, "AdapterDetails": ["Watts": 30],
        ]))
        XCTAssertEqual(battery.percent, 80)
        XCTAssertEqual(battery.cycleCount, 172)
        XCTAssertEqual(battery.minutesRemaining, 135)
        XCTAssertNil(battery.adapterWatts, "No adapter while unplugged")
        XCTAssertEqual(battery.statusText, "On battery")
    }

    func testUnknownTimeRemainingAndMissingCapacity() throws {
        let battery = try XCTUnwrap(BatteryInfo(registry: [
            "CurrentCapacity": 100, "MaxCapacity": 100, "ExternalConnected": true, "FullyCharged": true,
            "TimeRemaining": 65535, "AdapterDetails": ["Watts": 30],
        ]))
        XCTAssertNil(battery.minutesRemaining)
        XCTAssertEqual(battery.adapterWatts, 30)
        XCTAssertEqual(battery.statusText, "Charged")
        XCTAssertNil(BatteryInfo(registry: [:]))
    }

    func testReadsBatteryHealth() {
        let health = BatteryHealth.parse("""
        {"SPPowerDataType": [{"_name": "spbattery_information", "sppower_battery_health_info":
          {"sppower_battery_cycle_count": 172, "sppower_battery_health": "Good",
           "sppower_battery_health_maximum_capacity": "96%"}}]}
        """)
        XCTAssertEqual(health, BatteryHealth(maximumCapacity: "96%", condition: "Normal"))
    }

    func testSummarizesSensorsAndDropsImpossibleValues() {
        let temperatures = Temperatures.summarize([
            ("PMU tdie1", 40), ("PMU tdie2", 50), ("PMU tdev1", -22), ("PMU tcal", 51),
            ("gas gauge battery", 31), ("NAND CH0 temp", 41),
        ])
        XCTAssertEqual(temperatures, Temperatures(chip: 45, chipHottest: 50, battery: 31, storage: 41))
        XCTAssertTrue(Temperatures.summarize([]).isEmpty)
    }

    func testUsesTheSecondSampleFromTop() {
        let users = EnergyUser.parse("""
        PID    POWER COMMAND
        1      0.0   launchd

        PID    POWER COMMAND
        422    12.5  WindowServer
        32801  25.7  OrbStack Helper
        99     8.0   top
        1      0.0   launchd
        """)
        XCTAssertEqual(users.map(\.name), ["OrbStack Helper", "WindowServer"])
    }
}
