import XCTest

/// Refreshing the store inventory merges BrickLink's copy into the working copy: a pending edit
/// survives, with no "discard changes" prompt. Runs against the offline demo account (`-screenshotMode`).
@MainActor
final class StoreRefreshUITests: XCTestCase {
    func testRefreshKeepsPendingEdit() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        #endif

        let store = text(app, "Store Inventory")
        XCTAssertTrue(store.waitForExistence(timeout: 30), "the Store Inventory sidebar item")
        press(store)

        // A demo store lot's remarks, editable in the table (the item name needs the catalog).
        let remarks = field(app, "A06")
        XCTAssertTrue(remarks.waitForExistence(timeout: 60), "the downloaded store lots")
        press(remarks)
        #if os(macOS)
        // The first click selects the row; the second edits the cell.
        if !(remarks.value(forKey: "hasKeyboardFocus") as? Bool ?? false) { Thread.sleep(forTimeInterval: 1); remarks.click() }
        remarks.typeKey("a", modifierFlags: .command)
        #endif
        remarks.typeText("Z99\n")
        let edited = field(app, "Z99")
        XCTAssertTrue(edited.waitForExistence(timeout: 10), "the edited remarks")

        // ⌘R: merges, never asks to discard.
        #if os(macOS)
        app.typeKey("r", modifierFlags: .command)
        #else
        app.swipeDown()
        #endif
        #if os(macOS)
        // The merge is one undo step.
        let undoMerge = app.menuBars.menuItems["Undo Update from BrickLink"]
        XCTAssertTrue(undoMerge.waitForExistence(timeout: 30), "the refresh merged")
        #else
        Thread.sleep(forTimeInterval: 5)
        #endif
        XCTAssertFalse(app.staticTexts["Download Again?"].exists, "no discard prompt")
        XCTAssertTrue(field(app, "Z99").waitForExistence(timeout: 10), "the edit survives the refresh")
        XCTAssertFalse(field(app, "A06").exists, "BrickLink's value didn't replace the edit")
    }

    /// Text as SwiftUI exposes it: the label on iOS, the value on macOS.
    private func text(_ app: XCUIApplication, _ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", string, string)).element(boundBy: 0)
    }

    private func field(_ app: XCUIApplication, _ value: String) -> XCUIElement {
        app.textFields.matching(NSPredicate(format: "value == %@", value)).element(boundBy: 0)
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }
}
