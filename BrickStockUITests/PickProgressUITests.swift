import XCTest

/// Orders open on To Do; Start Picking opens the picking sheet over the order, and pick progress outlives the app:
/// a lot picked on one launch is still picked after relaunching. Runs against the offline demo
/// account (`-screenshotMode`; `-keepPickProgress` keeps the first launch's progress).
@MainActor
final class PickProgressUITests: XCTestCase {
    func testPickedLotSurvivesRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        launch(app)

        openPaidOrder(app)
        let start = app.buttons["Start Picking"]
        XCTAssertTrue(start.waitForExistence(timeout: 30), "the order's next step is picking")
        press(start)

        let lot = app.descendants(matching: .any)["pickLot.0"].firstMatch
        XCTAssertTrue(lot.waitForExistence(timeout: 30), "the picking sheet's lots")
        XCTAssertEqual(lot.value as? String, "Not Picked")
        press(lot)
        XCTAssertTrue(waitForValue(lot, "Picked"), "the lot is picked")
        XCTAssertTrue(text(app, "1 of 7 lots picked").waitForExistence(timeout: 5), "the pick progress bar")
        attachScreenshot(app, "Order Picking")
        press(app.buttons["Done"].firstMatch)
        let orderLot = app.descendants(matching: .any)["orderLot.0"].firstMatch
        XCTAssertTrue(waitForValue(orderLot, "Picked"), "the order's page shows the lot picked")
        XCTAssertTrue(app.buttons["Continue Picking"].exists, "a partly picked order continues picking")

        app.terminate()
        app.launchArguments = ["-screenshotMode", "-keepPickProgress"]
        launch(app)

        openPaidOrder(app)
        let relaunchedLot = app.descendants(matching: .any)["orderLot.0"].firstMatch
        XCTAssertTrue(relaunchedLot.waitForExistence(timeout: 30), "the order's lots after relaunch")
        XCTAssertTrue(waitForValue(relaunchedLot, "Picked"), "the lot is still picked after relaunch")
        XCTAssertEqual(app.descendants(matching: .any)["orderLot.1"].firstMatch.value as? String, "Not Picked")
    }

    private func launch(_ app: XCUIApplication) {
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        #endif
    }

    /// Orders Received → To Do → the demo account's paid order (to pick).
    private func openPaidOrder(_ app: XCUIApplication) {
        let orders = text(app, "Orders Received")
        #if os(iOS)
        // iPhone opens on the featured inventory: back to the sidebar.
        if !orders.waitForExistence(timeout: 10) { app.navigationBars.buttons.element(boundBy: 0).tap() }
        #endif
        XCTAssertTrue(orders.waitForExistence(timeout: 30), "the Orders Received sidebar item")
        press(orders)
        let toDo = app.buttons["To Do"].firstMatch
        if toDo.waitForExistence(timeout: 10) { press(toDo) }
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'modular_mike' OR value CONTAINS 'modular_mike'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60), "the paid order under To Pick")
        attachScreenshot(app, "To Do")
        #if os(macOS)
        row.doubleClick() // Opens, like the app's other lists; a click selects.
        #else
        row.tap()
        #endif
    }

    private func attachScreenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForValue(_ element: XCUIElement, _ value: String) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)], timeout: 10) == .completed
    }

    /// Text as SwiftUI exposes it: the label on iOS, the value on macOS.
    private func text(_ app: XCUIApplication, _ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", string, string)).element(boundBy: 0)
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }
}
