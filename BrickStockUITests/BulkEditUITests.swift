import XCTest

/// Bulk edits by direct manipulation: three selected lots get one Condition from the inspector, ⌘Z undoes it as one
/// step; Spread Cost opens in a popover over the lots and shows its proposed costs in place. Attaches screenshots.
/// Runs against the throwaway demo library (`-screenshotMode`).
@MainActor
final class BulkEditUITests: XCTestCase {
    func testEditConditionOfSelectionInInspectorThenUndo() throws {
        #if os(macOS)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        XCTAssertTrue(text(app, "Brick 2 x 4").waitForExistence(timeout: 300), "the demo library, resolved")

        // Modular Sets: New, New, Used, New, Used.
        let sidebarRow = app.outlines.firstMatch.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Modular Sets' OR value BEGINSWITH 'Modular Sets'")).firstMatch
        XCTAssertTrue(sidebarRow.waitForExistence(timeout: 10))
        sidebarRow.click()
        // SwiftUI tables are outlines on macOS; the other one is the sidebar.
        let table = app.outlines.matching(NSPredicate(format: "label != 'Sidebar'")).firstMatch
        XCTAssertTrue(table.outlineRows.element(boundBy: 4).waitForExistence(timeout: 10))
        XCTAssertEqual(usedCount(table), 2)

        table.outlineRows.element(boundBy: 0).cells.element(boundBy: 0).click()
        XCUIElement.perform(withKeyModifiers: .shift) { table.outlineRows.element(boundBy: 2).cells.element(boundBy: 0).click() }
        let inspector = app.toolbars.buttons["Inspector"].firstMatch
        XCTAssertTrue(inspector.waitForExistence(timeout: 5))
        let condition = app.popUpButtons["selection.condition"].firstMatch
        if !condition.waitForExistence(timeout: 2) { inspector.click() }
        XCTAssertTrue(condition.waitForExistence(timeout: 5), "the selection's Condition in the inspector")
        XCTAssertTrue(text(app, "3 lots selected").exists)
        XCTAssertEqual(condition.value as? String, "Multiple")

        condition.click()
        app.menuItems["Used"].firstMatch.click()
        XCTAssertTrue(waitFor { self.usedCount(table) == 4 }, "all three selected lots are used")
        XCTAssertEqual(condition.value as? String, "Used")
        attach(app, "condition set from the inspector")

        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitFor { self.usedCount(table) == 2 }, "one undo step restores all three")
        XCTAssertEqual(condition.value as? String, "Multiple")

        // Spread Cost: a popover over the lots, proposing each lot's cost until Apply. Show the Cost column first.
        func header(_ title: String) -> XCUIElement {
            table.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ OR title BEGINSWITH %@", title, title))
                .matching(NSPredicate(format: "elementType != %d", XCUIElement.ElementType.staticText.rawValue)).firstMatch
        }
        // The column layout is restored with the window, so Cost may already be showing.
        if !header("Cost").exists {
            header("Price").rightClick()
            app.menuItems.matching(NSPredicate(format: "title BEGINSWITH 'Cost'")).firstMatch.click()
            XCTAssertTrue(header("Cost").waitForExistence(timeout: 5))
        }
        app.menuBars.menuBarItems["Edit"].click()
        app.menuItems["Spread Cost…"].firstMatch.click()
        let popover = app.popovers.firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 5), "Spread Cost opens in a popover")
        let amount = popover.textFields.firstMatch
        amount.click()
        amount.typeKey("a", modifierFlags: .command)
        amount.typeText("30\t")
        XCTAssertTrue(popover.buttons["Apply"].firstMatch.waitForEnabled(), "the preview allows Apply")
        // 30 over 599.97 in prices: 5% of each lot's price.
        XCTAssertTrue(text(table, "11.50").waitForExistence(timeout: 5), "the proposed cost shows in the lot")
        attach(app, "spread cost proposed in place")
        popover.buttons["Cancel"].firstMatch.click()
        XCTAssertTrue(waitFor { !self.text(table, "11.50").exists }, "Cancel drops the proposal")
        XCTAssertFalse(app.menuBars.menuBarItems["Tools"].exists, "no Tools menu: the actions are in the Edit menu")
        #endif
    }

    private func usedCount(_ table: XCUIElement) -> Int {
        table.descendants(matching: .any).matching(NSPredicate(format: "label == 'Used' OR value == 'Used' OR title == 'Used'"))
            .count
    }

    private func waitFor(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func text(_ app: XCUIElement, _ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@", string, string)).element(boundBy: 0)
    }
}

private extension XCUIElement {
    func waitForEnabled(timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if exists, isEnabled { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return false
    }
}
