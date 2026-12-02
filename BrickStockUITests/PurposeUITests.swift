import XCTest

/// An inventory's purpose decides what shows first: a store shows Status, Bulk, Sale and Remarks and an
/// Upload action; a collection hides them; a build shows have/need progress. Attaches a screenshot of
/// each. Runs against the throwaway demo library (`-screenshotMode`).
@MainActor
final class PurposeUITests: XCTestCase {
    func testPurposeDrivesColumnsAndActions() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        #endif

        // Store (the demo launch shows it): store columns and Upload.
        XCTAssertTrue(text(app, "Brick 2 x 4").waitForExistence(timeout: 300), "the store's lots, resolved")
        XCTAssertTrue(app.buttons["Upload to Store"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(header(app, "Remarks").exists, "a store shows Remarks")
        sleep(4) // pictures
        attach(app, "store")

        // Collection: no store columns, no Upload.
        open(app, "Modular Sets")
        XCTAssertTrue(text(app, "Modular Sets").waitForExistence(timeout: 10))
        sleep(4)
        XCTAssertFalse(header(app, "Remarks").exists, "a collection hides Remarks")
        XCTAssertFalse(header(app, "Bulk").exists, "a collection hides Bulk")
        XCTAssertFalse(app.buttons["Upload to Store"].firstMatch.exists)
        attach(app, "collection")

        // Build: have/need columns and progress.
        open(app, "Corner Caf")
        XCTAssertTrue(header(app, "Need").waitForExistence(timeout: 10), "a build needs quantities")
        XCTAssertTrue(header(app, "Have").exists)
        XCTAssertTrue(app.descendants(matching: .any)["Build Progress"].firstMatch.exists)
        sleep(4)
        attach(app, "build")
    }

    private func open(_ app: XCUIApplication, _ name: String) {
        let row = app.outlines.firstMatch.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR value BEGINSWITH %@", name, name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "\(name) in the sidebar")
        #if os(macOS)
        row.click()
        #else
        row.tap()
        #endif
    }

    private func header(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "(label BEGINSWITH %@ OR title BEGINSWITH %@) AND elementType != %d",
                                                             title, title, XCUIElement.ElementType.staticText.rawValue)).firstMatch
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        #if os(macOS)
        let screenshot = app.windows.firstMatch.screenshot()
        #else
        let screenshot = XCUIScreen.main.screenshot()
        #endif
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Text as SwiftUI exposes it: the label on iOS, the value on macOS.
    private func text(_ app: XCUIApplication, _ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", string, string)).element(boundBy: 0)
    }
}
