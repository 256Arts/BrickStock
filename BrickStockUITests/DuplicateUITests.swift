import XCTest

/// Inventories autosave, so the File menu has Duplicate and Export instead of Save / Save As, and the
/// sidebar is the recents. Duplicating copies an inventory into the library and continues with the copy.
/// Runs against the throwaway demo library (`-screenshotMode`).
@MainActor
final class DuplicateUITests: XCTestCase {
    func testDuplicateInventory() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        #endif

        // The demo launch shows this inventory.
        let original = text(app, "Modular Building Parts")
        XCTAssertTrue(original.waitForExistence(timeout: 30), "the demo inventory in the sidebar")

        #if os(macOS)
        let file = app.menuBars.menuBarItems["File"]
        file.click()
        XCTAssertTrue(app.menuBars.menuItems["Duplicate"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.menuBars.menuItems["Export…"].exists)
        XCTAssertTrue(app.menuBars.menuItems["Open…"].exists)
        for retired in ["Save", "Save As…", "Open Recent", "Import…"] {
            XCTAssertFalse(app.menuBars.menuItems[retired].exists, "File > \(retired) is gone")
        }
        app.menuBars.menuItems["Duplicate"].click()
        #else
        app.buttons["More"].firstMatch.tap()
        app.buttons["Duplicate"].firstMatch.tap()
        #endif

        // The window continues with the copy.
        let showsCopy = NSPredicate(format: "title BEGINSWITH %@ OR label BEGINSWITH %@", "Modular Building Parts copy", "Modular Building Parts copy")
        #if os(macOS)
        XCTAssertTrue(app.windows.matching(showsCopy).firstMatch.waitForExistence(timeout: 15), "the window shows the copy")
        // Only when it's hidden: the View menu's item toggles, and its title can lag the sidebar's state.
        if !app.outlines["Sidebar"].exists, app.menuBars.menuItems["Show Sidebar"].exists {
            app.menuBars.menuItems["Show Sidebar"].click()
        }
        #endif

        // In the library, next to the original; its name is ready to edit, like Pages.
        let copyName = NSPredicate(format: "value == %@ OR label == %@", "Modular Building Parts copy", "Modular Building Parts copy")
        let copyRow = app.descendants(matching: .any).matching(copyName).firstMatch
        XCTAssertTrue(copyRow.waitForExistence(timeout: 15), "the copy in the library")
        if app.textFields.matching(copyName).firstMatch.exists { app.typeText("\n") }
        XCTAssertTrue(text(app, "Modular Building Parts").waitForExistence(timeout: 5), "the original stays")
    }

    /// Text as SwiftUI exposes it: the label on iOS, the value on macOS.
    private func text(_ app: XCUIApplication, _ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", string, string)).element(boundBy: 0)
    }
}
