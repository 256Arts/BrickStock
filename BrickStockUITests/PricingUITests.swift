import XCTest

/// Pricing strategy: Apply Suggested Prices (⇧⌘G) previews the strategy on the selected lots, with the notable
/// changes, and can be cancelled; Settings has a Pricing tab with the strategy. Attaches screenshots.
/// Runs against the throwaway demo library (`-screenshotMode`).
@MainActor
final class PricingUITests: XCTestCase {
    func testApplySuggestedPricesAndSettings() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }

        let lot = text(app, "Brick 2 x 4")
        XCTAssertTrue(lot.waitForExistence(timeout: 300), "the store's lots, resolved")
        lot.click()
        let inspector = app.toolbars.buttons["Inspector"].firstMatch
        XCTAssertTrue(inspector.waitForExistence(timeout: 5))
        inspector.click()
        let history = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Price History'")).firstMatch
        if !history.waitForExistence(timeout: 5) { inspector.click() }
        XCTAssertTrue(history.waitForExistence(timeout: 30), "the lot's price history")
        sleep(5) // sales history
        sleep(3) // pictures
        attach(app, "store with inspector")

        lot.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeKey("g", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.staticTexts["Apply Suggested Prices"].firstMatch.waitForExistence(timeout: 10)
            || text(app, "Apply Suggested Prices").waitForExistence(timeout: 5), "the sheet opens")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Rounding' OR title == 'Rounding' OR value == 'Rounding'"))
            .firstMatch.waitForExistence(timeout: 5), "the strategy's options")
        // The most notable repricings (log-scaled score) preview with pictures once price guides are in.
        _ = text(app, "Notable Changes").waitForExistence(timeout: 30)
        sleep(3) // pictures
        attach(app, "apply suggested prices")
        app.buttons["Cancel"].firstMatch.click()

        app.typeKey(",", modifierFlags: .command)
        let pricing = app.toolbars.buttons["Pricing"].firstMatch
        XCTAssertTrue(pricing.waitForExistence(timeout: 10), "a Pricing settings tab")
        pricing.click()
        sleep(1)
        let settings = app.windows.matching(NSPredicate(format: "title == 'Pricing'")).firstMatch
        let attachment = XCTAttachment(screenshot: settings.exists ? settings.screenshot() : app.screenshot())
        attachment.name = "settings"
        attachment.lifetime = .keepAlways
        add(attachment)
        #endif
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Text as SwiftUI exposes it: the label on iOS, the value on macOS.
    private func text(_ app: XCUIApplication, _ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", string, string)).element(boundBy: 0)
    }
}
