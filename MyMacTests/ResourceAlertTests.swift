import XCTest
@testable import MyMac

final class ResourceAlertTests: XCTestCase {
    private func state(ram: Double = 0.9, cpu: Double = 0.9) -> ResourceAlertState {
        ResourceAlertState(ramThreshold: ram, cpuThreshold: cpu)
    }

    func testMemoryAlertTriggersAtTheThresholdAndClearsBelowIt() {
        var s = state()
        XCTAssertEqual(s.update(memoryFraction: 0.89, cpu: 0.1, pressure: 1), [])
        XCTAssertEqual(s.update(memoryFraction: 0.90, cpu: 0.1, pressure: 1), [.memory])
        // Already active: not reported as new again, and a small dip doesn't clear it.
        XCTAssertEqual(s.update(memoryFraction: 0.92, cpu: 0.1, pressure: 1), [])
        _ = s.update(memoryFraction: 0.88, cpu: 0.1, pressure: 1)
        XCTAssertTrue(s.active.contains(.memory))
        _ = s.update(memoryFraction: 0.80, cpu: 0.1, pressure: 1)
        XCTAssertFalse(s.active.contains(.memory))
    }

    func testCustomThreshold() {
        var s = state(ram: 0.7)
        XCTAssertEqual(s.update(memoryFraction: 0.72, cpu: 0, pressure: 1), [.memory])
    }

    func testCPUNeedsSeveralSamplesInARow() {
        var s = state()
        XCTAssertEqual(s.update(memoryFraction: 0.5, cpu: 0.95, pressure: 1), [])
        XCTAssertEqual(s.update(memoryFraction: 0.5, cpu: 0.95, pressure: 1), [])
        // A dip resets the streak.
        XCTAssertEqual(s.update(memoryFraction: 0.5, cpu: 0.2, pressure: 1), [])
        XCTAssertEqual(s.update(memoryFraction: 0.5, cpu: 0.95, pressure: 1), [])
        XCTAssertEqual(s.update(memoryFraction: 0.5, cpu: 0.95, pressure: 1), [])
        XCTAssertEqual(s.update(memoryFraction: 0.5, cpu: 0.95, pressure: 1), [.cpu])
        _ = s.update(memoryFraction: 0.5, cpu: 0.3, pressure: 1)
        XCTAssertFalse(s.active.contains(.cpu))
    }

    func testCriticalPressureTriggersEvenWithLowUsage() {
        var s = state()
        XCTAssertEqual(s.update(memoryFraction: 0.5, cpu: 0, pressure: 2), [])
        XCTAssertEqual(s.update(memoryFraction: 0.5, cpu: 0, pressure: 4), [.pressure])
        _ = s.update(memoryFraction: 0.5, cpu: 0, pressure: 2)
        XCTAssertTrue(s.active.contains(.pressure))
        _ = s.update(memoryFraction: 0.5, cpu: 0, pressure: 1)
        XCTAssertTrue(s.active.isEmpty)
    }

    func testResetClearsEverything() {
        var s = state()
        _ = s.update(memoryFraction: 0.95, cpu: 0, pressure: 4)
        s.reset()
        XCTAssertTrue(s.active.isEmpty)
    }

    func testAlertImageIsAColouredNonTemplate() {
        let image = MenuBarAlertImage.make(text: "RAM 93%", pulse: true)
        XCTAssertFalse(image.isTemplate)
        XCTAssertEqual(image.size.height, 18)
        XCTAssertGreaterThan(image.size.width, 40)
    }
}
