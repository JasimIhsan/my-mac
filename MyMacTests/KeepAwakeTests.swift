import XCTest
@testable import MyMac

@MainActor
final class KeepAwakeTests: XCTestCase {
    private var blocked: Set<UInt32> = []
    private var displayFlags: [Bool] = []
    private var next: UInt32 = 0
    private var time = Date(timeIntervalSince1970: 1_000_000)
    private var power: BatteryInfo?
    private var suite = ""

    private func makeModel() throws -> KeepAwakeModel {
        suite = "awake-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let blocker = SleepBlocker(
            block: { [unowned self] display in
                next += 1
                blocked.insert(next)
                displayFlags.append(display)
                return next
            },
            release: { [unowned self] in blocked.remove($0) })
        return KeepAwakeModel(defaults: defaults, blocker: blocker,
                              battery: { [unowned self] in power }, now: { [unowned self] in time })
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func battery(_ percent: Int, onPower: Bool) -> BatteryInfo? {
        BatteryInfo(registry: ["CurrentCapacity": percent, "MaxCapacity": 100, "ExternalConnected": onPower])
    }

    func testTurnsOffWhenTheTimeIsUp() throws {
        let model = try makeModel()
        model.start(minutes: 15)
        XCTAssertTrue(model.isActive)
        XCTAssertEqual(blocked.count, 1)

        time += 14 * 60
        model.check()
        XCTAssertTrue(model.isActive)
        time += 60
        model.check()
        XCTAssertFalse(model.isActive)
        XCTAssertTrue(blocked.isEmpty)
    }

    func testNeverHoldsMoreThanOneBlock() throws {
        let model = try makeModel()
        model.start(minutes: nil)
        model.start(minutes: 60)
        model.keepDisplayOn = false
        XCTAssertEqual(blocked.count, 1)
        XCTAssertEqual(displayFlags.last, false)
        model.toggle()
        XCTAssertTrue(blocked.isEmpty)
    }

    func testLowBatteryTurnsItOffOnlyWhenUnplugged() throws {
        let model = try makeModel()
        power = battery(15, onPower: true)
        model.start(minutes: nil)
        XCTAssertTrue(model.isActive)

        power = battery(15, onPower: false)
        model.check()
        XCTAssertFalse(model.isActive)
        XCTAssertNotNil(model.message)

        model.start(minutes: nil)
        XCTAssertFalse(model.isActive)
        model.stopOnLowBattery = false
        model.start(minutes: nil)
        XCTAssertTrue(model.isActive)
        model.stop()
    }
}
