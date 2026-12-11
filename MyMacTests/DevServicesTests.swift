import XCTest
@testable import MyMac

final class DevServicesTests: XCTestCase {
    func testReadsBrewServicesEvenAfterANotice() {
        let services = DevServicesParser.brewServices("""
        ==> Auto-updating Homebrew...
        [
          {"name": "redis", "status": "started", "user": "me", "file": "/x.plist", "exit_code": null},
          {"name": "nginx", "status": "started", "user": "root", "file": "/y.plist", "exit_code": null},
          {"name": "postgresql@14", "status": "none", "user": null, "file": "/z.plist", "exit_code": null}
        ]
        """)
        XCTAssertEqual(services.map(\.name), ["nginx", "postgresql@14", "redis"])
        XCTAssertEqual(services.map(\.isRunning), [true, false, true])
        XCTAssertEqual(services.map(\.needsAdmin), [true, false, false])
        XCTAssertEqual(services[1].statusText, "Stopped")
    }

    func testBadBrewOutputGivesNothing() {
        XCTAssertTrue(DevServicesParser.brewServices("Error: something").isEmpty)
    }

    private let output = """
    aaa\tshop-api-1\trunning\tUp 2 hours (healthy)\tshop
    bbb\tshop-migrate-1\texited\tExited (0) 2 hours ago\tshop
    ccc\told_db\texited\tExited (255) 2 days ago\tbackend
    ddd\tbuilder\trunning\tUp 2 hours\t
    """

    func testReadsContainersWithAndWithoutAProject() {
        let containers = DevServicesParser.containers(output)
        XCTAssertEqual(containers.count, 4)
        XCTAssertEqual(containers[0].project, "shop")
        XCTAssertNil(containers[3].project)
        XCTAssertTrue(containers[3].isRunning)
    }

    func testGroupsByProjectWithRunningOnesFirst() {
        let groups = DevServicesParser.group(DevServicesParser.containers(output))
        XCTAssertEqual(groups.map(\.name), ["shop", "builder", "backend"])
        XCTAssertEqual(groups[0].runningCount, 1)
        XCTAssertFalse(groups[0].isFullyRunning)
        XCTAssertFalse(groups[1].isProject)
        XCTAssertFalse(groups[2].isRunning)
    }

    func testActionsOnlyTouchContainersThatNeedThem() {
        let shop = DevServicesParser.group(DevServicesParser.containers(output))[0]
        XCTAssertEqual(DevServicesParser.targets(.start, in: shop.containers), ["bbb"])
        XCTAssertEqual(DevServicesParser.targets(.stop, in: shop.containers), ["aaa"])
        XCTAssertEqual(DevServicesParser.targets(.restart, in: shop.containers), ["aaa"])
    }
}
