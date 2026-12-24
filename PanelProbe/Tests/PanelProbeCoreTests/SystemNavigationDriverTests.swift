import ApplicationServices
import Foundation
import PanelProbeCore

@MainActor
enum SystemNavigationDriverTests {
    static let tests: [TestCase] = [
        ("disable go-to posting", disableGoToPosting),
        ("disable path write and focus", disablePathWriteAndFocus),
        ("disable Return creation and posting", disableReturnCreationAndPosting)
    ]

    static func disableGoToPosting() throws {
        let driver = SystemNavigationDriver(processIdentifier: 999_999, targetPath: "/tmp")
        do {
            try driver.sendGoToShortcut()
            throw TestFailure(description: "D1 go-to posting must be disabled")
        } catch NavigationError.realEventsDisabled {}
    }

    static func disablePathWriteAndFocus() throws {
        let driver = SystemNavigationDriver(processIdentifier: 999_999, targetPath: "/tmp")
        let field = AXElementIdentity(element: AXUIElementCreateApplication(0))
        do {
            try driver.writePath("/tmp", to: field)
            throw TestFailure(description: "D1 path write must be disabled")
        } catch NavigationError.realEventsDisabled {}
        do {
            try driver.focus(field: field)
            throw TestFailure(description: "D1 focus mutation must be disabled")
        } catch NavigationError.realEventsDisabled {}
    }

    static func disableReturnCreationAndPosting() throws {
        let driver = SystemNavigationDriver(processIdentifier: 999_999, targetPath: "/tmp")
        do {
            _ = try driver.makeReturnEvents()
            throw TestFailure(description: "D1 Return creation must be disabled")
        } catch NavigationError.realEventsDisabled {}
        let events = NavigationReturnEvents()
        do {
            try driver.postReturnDown(events)
            throw TestFailure(description: "D1 Return down must be disabled")
        } catch NavigationError.realEventsDisabled {}
        do {
            try driver.postReturnUp(events)
            throw TestFailure(description: "D1 Return up must be disabled")
        } catch NavigationError.realEventsDisabled {}
    }
}
