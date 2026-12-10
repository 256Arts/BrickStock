import AppIntentsTesting
import XCTest

/// Siri and Apple Intelligence resolve "this inventory" / "this order" to the shown one: the inventory and
/// order pages annotate their entity. Runs against the throwaway demo library and account (`-screenshotMode`).
@MainActor
final class OnScreenEntityUITests: XCTestCase {
    private let app = XCUIApplication()
    private let definitions = IntentDefinitions(bundleIdentifier: "com.256arts.brickstock")

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-screenshotMode"]
        app.launch()
        #if os(macOS)
        app.activate()
        if !app.windows.firstMatch.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: .command) }
        #endif
    }

    func testShownInventoryIsAnnotated() async throws {
        let inventory = text("Bulk Plates")
        XCTAssertTrue(inventory.waitForExistence(timeout: 30), "the Bulk Plates sidebar item")
        press(inventory)
        XCTAssertTrue(app.descendants(matching: .any)["Lots"].waitForExistence(timeout: 30), "the lots")

        let annotations = try await definitions.entities["InventoryEntity"].viewAnnotations()
        let titles: [String] = try annotations.map { try $0.entity.title }
        XCTAssertEqual(titles, ["Bulk Plates"])
    }

    func testShownOrderIsAnnotated() async throws {
        let orders = text("Orders Received")
        XCTAssertTrue(orders.waitForExistence(timeout: 30))
        press(orders)
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'modular_mike' OR value CONTAINS 'modular_mike'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        #if os(macOS)
        row.doubleClick()
        #else
        row.tap()
        #endif

        // The order page annotates its order once it shows.
        var annotations: [ViewAnnotation] = []
        for _ in 0 ..< 30 where annotations.isEmpty {
            annotations = try await definitions.entities["OrderEntity"].viewAnnotations()
            if annotations.isEmpty { try await Task.sleep(for: .seconds(1)) }
        }
        XCTAssertEqual(annotations.map(\.entity.identifier.instanceIdentifier), ["31800391"])
        let order = try XCTUnwrap(annotations.first)
        let buyer: String = try order.entity.otherParty
        XCTAssertEqual(buyer, "modular_mike")
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    /// Text as SwiftUI exposes it: the label on iOS, the value on macOS.
    private func text(_ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR value == %@ OR title == %@", string, string, string))
            .element(boundBy: 0)
    }
}
