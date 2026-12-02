import XCTest

/// Open as Inventory pushes the order's lot table over its page; the window's toolbar swaps without crashing.
@MainActor
final class OpenOrderInventoryUITests: XCTestCase {
    func testOpenOrderAsInventory() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }

        let orders = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Orders Received' OR value == 'Orders Received'")).element(boundBy: 0)
        XCTAssertTrue(orders.waitForExistence(timeout: 30))
        orders.click()
        sleep(4)
        XCTAssertEqual(app.state, .runningForeground, "survived Orders Received")
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'modular_mike' OR value CONTAINS 'modular_mike'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        row.doubleClick()
        sleep(4)
        XCTAssertEqual(app.state, .runningForeground, "survived opening the order")

        if !app.buttons["Open as Inventory"].firstMatch.waitForExistence(timeout: 5) {
            app.toolbars.firstMatch.menuButtons.allElementsBoundByIndex.last?.click() // Overflow
        }
        let open = app.descendants(matching: .any)["Open as Inventory"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.click()
        sleep(5)
        XCTAssertEqual(app.state, .runningForeground, "the app survived opening the lot table")
        XCTAssertTrue(app.tables.firstMatch.waitForExistence(timeout: 10) || app.outlines.firstMatch.exists)
    }
}
