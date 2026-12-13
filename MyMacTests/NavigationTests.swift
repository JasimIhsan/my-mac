import XCTest
@testable import MyMac

@MainActor
final class NavigationTests: XCTestCase {
    func testEveryRowOpensAPageThatHighlightsIt() {
        let navigator = Navigator()
        for item in SidebarItem.allCases {
            navigator.select(item)
            XCTAssertEqual(navigator.item, item)
        }
    }

    func testEveryRowIsListedOnce() {
        XCTAssertEqual(SidebarGroup.all.flatMap(\.items), SidebarItem.allCases)
    }

    func testTabsKeepTheirRowHighlighted() {
        let navigator = Navigator()
        navigator.go(.cleanup(.history))
        XCTAssertEqual(navigator.item, .junk)
        navigator.go(.monitor(.processes))
        XCTAssertEqual(navigator.item, .activity)
    }

    func testClickingJunkFilesAgainClosesTheCategory() {
        let navigator = Navigator()
        navigator.go(.junk("docker"))
        navigator.select(.junk)
        XCTAssertNil(navigator.category)
    }
}
