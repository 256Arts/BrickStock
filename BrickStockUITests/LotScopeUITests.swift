import XCTest

/// The scope bar over the lots: All · Needs Attention · Excluded on the demo "Bulk Plates" store inventory
/// (one unpriced lot, one excluded), each showing as many rows as its count says. Changed has no lots, so
/// it isn't offered. Runs against the throwaway demo library (`-screenshotMode`).
@MainActor
final class LotScopeUITests: XCTestCase {
    func testScopesShowTheirLots() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        #endif

        let inventory = text(app, "Bulk Plates")
        XCTAssertTrue(inventory.waitForExistence(timeout: 30), "the Bulk Plates sidebar item")
        press(inventory)

        // Until the catalog resolves the lots, every lot is "not in catalog".
        let attention = text(app, "Needs Attention (1)")
        XCTAssertTrue(attention.waitForExistence(timeout: 300), "one lot needs attention once resolved")
        XCTAssertFalse(text(app, "Changed (0)").exists, "empty scopes aren't offered")
        XCTAssertEqual(rowCount(app), 6, "All shows every lot")

        press(attention)
        XCTAssertTrue(waitForRows(app, 1), "Needs Attention: the unpriced lot")
        attach(app, "needs attention")

        press(text(app, "Excluded (1)"))
        XCTAssertTrue(waitForRows(app, 1), "Excluded: the excluded lot")

        press(text(app, "All (6)"))
        XCTAssertTrue(waitForRows(app, 6), "back to every lot")
    }

    private func rowCount(_ app: XCUIApplication) -> Int {
        let lots = app.descendants(matching: .any)["Lots"]
        #if os(macOS)
        return lots.tableRows.count + lots.outlineRows.count
        #else
        return lots.cells.count
        #endif
    }

    private func waitForRows(_ app: XCUIApplication, _ count: Int) -> Bool {
        for _ in 0 ..< 20 {
            if rowCount(app) == count { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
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
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@ OR title == %@", string, string, string))
            .element(boundBy: 0)
    }
}
