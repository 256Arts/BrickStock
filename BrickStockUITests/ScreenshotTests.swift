import XCTest

/// Drives the app through the screens that become App Store screenshots and attaches each one to the
/// result bundle, where the shared `screenshots` runner collects them.
///
/// The set tells the app's story in listing order: the BrickLink store, a lot with its price guide,
/// pricing the whole store at once, the orders to fulfil, picking one, a build's have/need progress,
/// and adding parts from the catalog. Everything runs against the offline demo account and the seeded
/// library (`ScreenshotMode`).
///
/// One test rather than one per screen: the shots are a walk through a single launch, and splitting
/// them would pay the launch — and the catalog load — every time.
@MainActor
final class ScreenshotTests: XCTestCase {

    private var app: XCUIApplication!

    /// Whether the walk turned the device on its side, which the capture has to undo.
    ///
    /// Tracked here rather than read back from `XCUIDevice.shared.orientation`, which a simulator
    /// answers as portrait however the UI is laid out.
    private var isLandscape = false

    func testCaptureAppStoreScreenshots() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // Pinned catalog browser state (the argument domain overrides, never writes, the user's choice).
        app.launchArguments = ["-screenshotMode", "-catalogItemType", "P", "-catalogOrder", "id"]
        app.launch()

        #if os(macOS)
        // A launch stays in the background unless its launcher is frontmost, and the shot is of the
        // frontmost window. Before the window check: activating can bring up the held window, so
        // pressing New Window first would make a second one, tabbed with it under "Prefer tabs: Always".
        app.activate()
        openWindowIfNeeded()
        showSidebarIfHidden()
        #elseif os(iOS)
        turnToRequestedOrientation()
        #endif

        checkSeedIsThrowaway()

        // The seeded library inventory opens by itself; its lots show once the catalog has loaded (a
        // fresh simulator downloads it first), so wait on a resolved item name before going anywhere.
        waitFor(text("Brick 2 x 4"), "the seeded lots, resolved against the catalog", shot: "01-store", timeout: 300)

        storeInventory()
        lotDetails()
        suggestedPrices()
        orders()
        picking()
        build()
        addItems()
    }

    // MARK: - The walk

    /// The BrickLink store inventory, downloaded from the demo account: parts, minifigures and sets
    /// with pictures, conditions, quantities, prices and bins. The sidebar shows the signed-in store
    /// with its orders badge.
    private func storeInventory() {
        openInSidebar("Store Inventory", shot: "01-store")
        waitFor(title("Store Inventory"), "the store inventory's title", shot: "01-store")
        waitFor(text("Brick 2 x 4"), "the store's lots", shot: "01-store", timeout: 60)
        closeInspectorIfOpen(shot: "01-store")
        settle(seconds: 5)   // item pictures load from BrickLink
        capture("01-store")
    }

    /// A lot with its picture and details: on a Mac, selected with the inspector (price guide and
    /// all) beside the table; on iPhone and iPad a tap is the primary action, which opens the editor.
    private func lotDetails() {
        press(text("Brick 2 x 4"))
        #if os(macOS)
        activate(control("Inspector"), "the Inspector button", shot: "02-lot")
        #endif
        settle(seconds: 5)   // the price guide loads from BrickLink
        capture("02-lot")
        #if os(macOS)
        activate(control("Inspector"), "the Inspector button", shot: "03-suggested-prices")   // the table wide again
        #else
        activate(control("Done"), "the lot editor's Done button", shot: "03-suggested-prices")
        #endif
        settle()
    }

    /// Apply Suggested Prices over the whole store: the pricing strategy's options, with every
    /// proposed price tinted in place in the lots until Apply.
    private func suggestedPrices() {
        #if os(macOS)
        // The lot is still selected; the tool applies to the selection, so select them all.
        press(text("Brick 2 x 4"))
        app.typeKey("a", modifierFlags: .command)
        #endif
        activate(toolbarItem("More"), "the More menu", shot: "03-suggested-prices")
        activate(menuItem("Apply Suggested Prices…"), "Apply Suggested Prices in the More menu", shot: "03-suggested-prices")
        waitFor(text("Apply Suggested Prices"), "the Apply Suggested Prices popover", shot: "03-suggested-prices")
        settle(seconds: 6)   // price guides load from BrickLink, then the preview fills in
        capture("03-suggested-prices")
        activate(control("Cancel"), "the popover's Cancel button", shot: "04-orders")
        settle()
    }

    /// Orders Received on To Do, with the paid order to pick open beside the list: buyer, address,
    /// its lots as pictures and the totals.
    private func orders() {
        openInSidebar("Orders Received", shot: "04-orders")
        let toDo = app.buttons["To Do"]
        if toDo.waitForExistence(timeout: 5) { press(toDo) }
        let order = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'modular_mike' OR value CONTAINS 'modular_mike'")).element(boundBy: 0)
        guard waitFor(order, "the paid order under To Do", shot: "04-orders", timeout: 60) else { return }
        press(order)
        #if os(macOS)
        // A list row selects on click; if the page didn't follow, open it like the app's other lists.
        if !pickButton.waitForExistence(timeout: 5) { order.doubleClick() }
        #endif
        waitFor(pickButton, "the order page's Pick button", shot: "04-orders", timeout: 30)
        waitFor(app.descendants(matching: .any)["orderLot.0"], "the order's lots", shot: "04-orders", timeout: 30)
        settle(seconds: 5)   // pictures
        capture("04-orders")
    }

    /// Picking that order: its lots as cards in pick mode, in walking order by bin, checked off, and the progress bar.
    private func picking() {
        activate(pickButton, "the Pick button", shot: "05-picking")
        setViewMode("Cards", shot: "05-picking")
        let first = app.descendants(matching: .any)["pickLot.2"]   // A01, the first bin on the walk
        guard waitFor(first, "the pick mode's lots", shot: "05-picking") else { return }
        // A few lots in, so the shot shows both states and the progress bar under way.
        for position in [2, 3] {
            let check = app.buttons["pickLot.\(position)"]
            if check.value as? String != "Picked" { press(check) }
        }
        settle(seconds: 3)   // pictures, and the check marks' transition
        capture("05-picking")
        activate(control("Done"), "the pick bar's Done button", shot: "06-build")
        setViewMode("Table", shot: "06-build")
        settle()
    }

    /// View > Table, Rows or Cards from the toolbar (iPhone calls the table List).
    private func setViewMode(_ mode: String, shot: String) {
        activate(toolbarItem("View"), "the View menu", shot: shot)
        let item = menuItem(mode)
        if item.waitForExistence(timeout: 3) { press(item) } else { press(menuItem("List")) }
        settle()
    }

    /// A build (a MOC's parts list): Have/Need per lot and the build's progress.
    private func build() {
        openInSidebar("Corner Café MOC", shot: "06-build")
        waitFor(title("Corner Café MOC"), "the build's title", shot: "06-build")
        waitFor(text("Brick 2 x 4"), "the build's lots", shot: "06-build", timeout: 30)
        settle(seconds: 5)   // pictures
        capture("06-build")
    }

    /// Add Items: the catalog searched for 3001, with the first result's color, condition, quantity
    /// and price ready to add.
    private func addItems() {
        activate(toolbarItem("Add Items"), "the Add Items button", shot: "07-add-items")
        // Its label on iOS, only the prompt on macOS.
        let search = app.textFields.matching(NSPredicate(format: "label == %@ OR placeholderValue == %@",
                                                         "Search Catalog", "Item ID, name or part color code")).element(boundBy: 0)
        guard waitFor(search, "the catalog search field", shot: "07-add-items") else { return }
        press(search)
        // Return chooses the first result: its add form beside the results, or pushed on iPhone.
        // Waiting first: Return chooses from whatever results are showing, even a half-typed query's.
        search.typeText("3001")
        settle(seconds: 3)
        search.typeText("\n")
        settle(seconds: 2)
        #if os(iOS)
        // Choosing focuses the quantity; on iPad its keyboard would cover the sheet.
        for name in ["Hide keyboard", "dismiss"] where app.keyboards.buttons[name].exists {
            app.keyboards.buttons[name].tap()
            break
        }
        #endif
        settle(seconds: 4)   // pictures
        capture("07-add-items")
    }

    // MARK: - This app

    /// Text as SwiftUI exposes it: the label on iOS, the value on macOS.
    private func text(_ string: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@ OR value == %@", string, string)).element(boundBy: 0)
    }

    /// What the detail shows: the window's title on macOS ("Corner Café MOC – 7 lots"), the
    /// navigation bar on iOS. Diacritic-insensitive: file names come back decomposed.
    private func title(_ string: String) -> XCUIElement {
        #if os(macOS)
        app.windows.matching(NSPredicate(format: "title BEGINSWITH[d] %@", string)).element(boundBy: 0)
        #else
        app.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %d AND identifier ==[d] %@) OR (elementType == %d AND label ==[d] %@)",
            XCUIElement.ElementType.navigationBar.rawValue, string,
            XCUIElement.ElementType.staticText.rawValue, string)).element(boundBy: 0)
        #endif
    }

    /// The order page's picking button, whatever the order's progress calls it.
    private var pickButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label IN %@", ["Pick", "Start Picking", "Continue Picking"])).element(boundBy: 0)
    }

    /// A toolbar action, from the toolbar's overflow menu where iPhone puts what doesn't fit. The
    /// overflow button is itself labelled "More", like the app's own More menu, so it never counts
    /// as a match.
    private func toolbarItem(_ label: String) -> XCUIElement {
        #if os(iOS)
        let overflow = app.buttons["TopOverflowBarButtonItem"]
        let item = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@",
                                                    label, "TopOverflowBarButtonItem")).element(boundBy: 0)
        if !item.exists, overflow.exists {
            overflow.tap()
            settle(seconds: 1)
        }
        return item
        #else
        return control(label)
        #endif
    }

    /// An open menu's item: a menu item on macOS, a button on iOS.
    private func menuItem(_ label: String) -> XCUIElement {
        #if os(macOS)
        // The menu bar repeats the toolbar menus' items (Edit > Apply Suggested Prices…); take the one
        // showing.
        let items = app.menuItems.matching(NSPredicate(format: "title == %@", label))
        _ = items.element(boundBy: 0).waitForExistence(timeout: 5)
        return items.allElementsBoundByIndex.first(where: \.isHittable) ?? items.element(boundBy: 0)
        #else
        app.buttons[label]
        #endif
    }

    /// Selects a sidebar row, coming back to the sidebar first wherever the walk is: iPhone shows one
    /// column at a time, and iPad in landscape can hide the sidebar behind a list column.
    private func openInSidebar(_ name: String, shot: String) {
        // Badges and markers ride on the row's label, so match its start.
        let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[d] %@ OR value BEGINSWITH[d] %@", name, name))
        #if os(iOS)
        for _ in 0..<4 where !(row.element(boundBy: 0).exists && row.element(boundBy: 0).isHittable) {
            let showSidebar = app.buttons["Show Sidebar"]
            // Back by identifier: the iPhone Duo's outer screen lays the toolbar out down the side,
            // outside the navigation bar.
            let back = app.buttons.matching(identifier: "BackButton").element(boundBy: 0)
            if showSidebar.exists && showSidebar.isHittable {
                showSidebar.tap()
            } else if back.exists {
                back.tap()
            } else if app.navigationBars.buttons.element(boundBy: 0).exists {
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
            settle(seconds: 1)
        }
        #endif
        guard waitFor(row.element(boundBy: 0), "\(name) in the sidebar", shot: shot) else { return }
        press(row.element(boundBy: 0))
        settle()
    }

    #if os(macOS)
    /// The window restores whatever the last launch left, a hidden sidebar included, and every shot
    /// wants it. View > Show Sidebar only when it's hidden: the item toggles.
    private func showSidebarIfHidden() {
        guard !app.outlines["Sidebar"].waitForExistence(timeout: 5), !text("Parts Lists").exists else { return }
        app.menuBars.menuBarItems["View"].click()
        let show = app.menuBars.menuItems["Show Sidebar"]
        if show.waitForExistence(timeout: 2) { show.click() } else { app.typeKey(.escape, modifierFlags: []) }
        XCTAssertTrue(app.outlines["Sidebar"].waitForExistence(timeout: 5), "the sidebar stayed hidden")
    }
    #endif

    /// The inspector remembers whether it was open (scene storage); the table shots want it wide.
    private func closeInspectorIfOpen(shot: String) {
        if text("No Lot Selected").waitForExistence(timeout: 2) {
            activate(control("Inspector"), "the Inspector button", shot: shot)
            settle()
        }
    }

    private func press(_ element: XCUIElement) {
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    // MARK: - The seed

    /// What the app said it seeded, read out of the accessibility tree.
    ///
    /// The app hangs `ScreenshotMode.status` on its root view (`.screenshotModeStatus()`). A walk
    /// that cannot find it is running against an app that has not adopted that modifier, which is
    /// worth saying plainly rather than reporting as an empty seed.
    private var seedStatus: String {
        let label = app.descendants(matching: .any)["ScreenshotMode.Status"]
        guard label.waitForExistence(timeout: 30) else {
            return "no ScreenshotMode.Status element — add .screenshotModeStatus() to the app's root view"
        }
        // A SwiftUI `Text` reaches XCUITest as the element's *value* on macOS and as its *label* on
        // iOS, so take whichever is filled in rather than betting on one.
        if let value = label.value as? String, !value.isEmpty { return value }
        return label.label
    }

    /// Stops the walk when the app did not seed the throwaway store.
    ///
    /// `ScreenshotMode.seed` refuses to write to a store that is on disk or still synced with
    /// CloudKit, because a screenshot run that reached the real store writes demo data into the
    /// user's own — so the walk that follows would photograph an empty app, and the failure would
    /// read as a missing element. Read the reason instead, before the first shot.
    private func checkSeedIsThrowaway() {
        let status = seedStatus
        print("SCREENSHOT MODE: \(status)")
        XCTAssertTrue(status.hasPrefix("ready"),
                      "the app did not seed a throwaway store, so there is nothing to photograph — \(status)")
    }

    // MARK: - Driving

    /// Waits for an element the walk needs, and says everything worth knowing when it never arrives.
    ///
    /// "seeded content never appeared" on its own is equally true of a store that never seeded, a
    /// screen that never opened, and an identifier renamed last week. So a miss reports which
    /// platform and device it was on, which shot it was heading for, what the app said it seeded,
    /// and attaches the accessibility tree as the runner's `hierarchy-<shot>` — the one view of the
    /// screen anybody gets after the simulator is gone.
    @discardableResult
    private func waitFor(_ element: XCUIElement, _ description: String,
                         shot: String, timeout: TimeInterval = 30) -> Bool {
        if element.waitForExistence(timeout: timeout) { return true }

        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "hierarchy-\(shot)"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)

        XCTFail("""
            \(shot): never found \(description) in \(Int(timeout))s on \(Self.platform), \
            \(Self.device).
            The app reported: \(seedStatus)
            The screen at the time is attached as hierarchy-\(shot).
            """)
        return false
    }

    private static var platform: String {
        #if os(macOS)
        "macOS"
        #elseif targetEnvironment(macCatalyst)
        "Mac Catalyst"
        #elseif os(watchOS)
        "watchOS"
        #elseif os(visionOS)
        "visionOS"
        #else
        "iOS"
        #endif
    }

    /// Which simulator this was, for a failure read days later. The runner picks the device by name,
    /// and the runner's own log is gone by the time anybody opens the result bundle.
    private static var device: String {
        ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "this machine"
    }

    #if os(iOS)
    /// Turns the device the way the runner asked (`IPAD_ORIENTATION`, landscape by default on iPad).
    ///
    /// After `launch()`, not before: a rotation set before the app is up is silently dropped, and
    /// the set comes back portrait. The runner checks every shot's shape, so that fails the run.
    private func turnToRequestedOrientation() {
        guard ProcessInfo.processInfo.environment["SCREENSHOT_ORIENTATION"] == "landscape" else { return }
        XCUIDevice.shared.orientation = .landscapeLeft
        isLandscape = true
        settle()
    }
    #endif

    #if os(macOS)
    /// Opens a window when the launch came up without one.
    ///
    /// `XCUIApplication.launch()` launches a Mac app in the *background*, and AppKit gives a
    /// background launch no window — it holds it until the user arrives. The app comes up as a menu
    /// bar and nothing else, every lookup in the walk comes back empty, and the run dies on the
    /// first wait with the seed sitting in a store no window is showing. `activate()` is not what
    /// AppKit waits for: only a reopen, the event a Dock icon click sends, builds the window, and a
    /// test runner has no way to send one — so the walk asks for the window itself, with the app's
    /// own New Window.
    ///
    /// Whether a launch gets away without this depends on who started the run: LaunchServices
    /// activates a launched app only while the process that launched it is frontmost, so the same
    /// walk comes up with a window when it is run by hand from a frontmost Terminal and with
    /// nothing but a menu bar when an agent runs it in the background.
    ///
    /// Waiting first rather than counting windows straight after `launch()`, which returns on idle
    /// and can beat the window into the accessibility tree — New Window would then open a second one
    /// and the walk would photograph that.
    ///
    /// New Window is ⌥⌘N here: ⌘N is New Inventory, which opens an empty inventory in its own window.
    private func openWindowIfNeeded() {
        if app.windows.firstMatch.waitForExistence(timeout: 10) { return }
        app.typeKey("n", modifierFlags: [.command, .option])
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15),
                      "the app launched with no window and New Window (⌥⌘N) opened none")
    }
    #endif

    /// Tabs, toolbar segments and menus surface as different element types per platform — a tab is a
    /// `Button` on iOS and a `RadioButton` on macOS, a toolbar menu a `MenuButton` there — so look
    /// through the types that can actually be activated rather than guessing one.
    private func control(_ label: String) -> XCUIElement {
        // The first match, not the subscript: a sheet over a window can repeat a label ("Done"), and
        // a subscript matching two elements fails the tap.
        let named = NSPredicate(format: "label == %@ OR title == %@ OR identifier == %@", label, label, label)
        for query in [app.buttons, app.radioButtons, app.menuButtons, app.popUpButtons, app.descendants(matching: .tab)] {
            let element = query.matching(named).element(boundBy: 0)
            if element.exists { return element }
        }
        return app.buttons.matching(named).element(boundBy: 0)   // nothing matched; let the caller's assertion name the miss
    }

    private func activate(_ element: XCUIElement, _ description: String, shot: String = "walk") {
        guard waitFor(element, description, shot: shot, timeout: 15) else { return }
        #if os(macOS)
        element.click()
        #else
        element.tap()
        #endif
    }

    /// Animations and async content have no element to wait on, so the shots pause instead. Give
    /// anything drawn by RealityKit, a web view, or a network call a longer settle.
    private func settle(seconds: TimeInterval = 2) {
        Thread.sleep(forTimeInterval: seconds)
    }

    // MARK: - Capturing

    private func capture(_ name: String) {
        // Every capture below photographs the whole screen, or the frontmost window — never this
        // app in particular. So an app that has lost the foreground yields another app's UI, filed
        // under this app's name, at the right size, with nothing to notice. The shared runner holds
        // a machine-wide lock so that cannot happen; this is the check that it held.
        XCTAssertEqual(app.state, .runningForeground,
                       "\(name): the app under test was not frontmost — another app has this device")
        #if os(macOS)
        captureExternally(named: name)
        #elseif os(visionOS)
        // visionOS has no screen for `XCUIScreen.main.screenshot()` to return — it comes back 1x1 —
        // so the runner takes the shot from outside with `simctl io screenshot`.
        captureExternally(named: name)
        #else
        // The simulator's screen already *is* the store's canvas, at the exact required pixel size.
        attach(upright(XCUIScreen.main.screenshot()), named: name)
        #endif
    }

    #if os(iOS)
    /// The screenshot, turned the way the device is being held.
    ///
    /// `XCUIScreen.main.screenshot()` photographs the *physical* screen: a rotated device comes back
    /// as a portrait buffer carrying its quarter turn as metadata, which `XCTAttachment(screenshot:)`
    /// writes out content-on-its-side. Redrawing bakes the metadata into the pixels — `UIImage.size`
    /// is already the turned size and `draw(at:)` honours the orientation, so no manual rotation.
    private func upright(_ screenshot: XCUIScreenshot) -> XCTAttachment {
        guard isLandscape else { return XCTAttachment(screenshot: screenshot) }
        let image = screenshot.image
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale   // keep the pixel count the store checks against
        format.opaque = true
        return XCTAttachment(image: UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(at: .zero)
        })
    }
    #endif

    private func attach(_ attachment: XCTAttachment, named name: String) {
        attachment.name = name
        attachment.lifetime = .keepAlways   // attachments on a passing test are discarded otherwise
        add(attachment)
    }

    #if os(macOS) || os(visionOS)

    /// Asks the shell running the tests to photograph the window (on visionOS, the whole simulated
    /// view), and waits for it.
    ///
    /// The good capture is `screencapture -l`, which reads the window's own buffer: correctly masked
    /// to the rounded corners, with real alpha and the system's own shadow. (`XCUIElement.screenshot()`
    /// crops the *screen* to the window's frame, so it loses the shadow — drawn outside that frame —
    /// and leaves desktop inside the corners.) But `screencapture` needs Screen Recording, which the
    /// test runner has no grant for and the terminal running the script does. So the test drives the
    /// UI and the script takes the picture.
    ///
    /// They meet in a plain directory under /tmp, which works only because the runner is deliberately
    /// unsandboxed (UITests.entitlements): a sandboxed runner cannot write /tmp, and its own container
    /// is unreadable to the script, so the two would have nowhere to meet.
    private static let handshakeDirectory = URL(fileURLWithPath: "/tmp/app-store-screenshots")

    private func captureExternally(named name: String) {
        let files = FileManager.default
        let handshake = Self.handshakeDirectory
        let done = handshake.appendingPathComponent("done-\(name)")
        try? files.removeItem(at: done)

        let request = handshake.appendingPathComponent("request-\(name)")
        guard files.createFile(atPath: request.path, contents: nil) else {
            return XCTFail("could not write a capture request to \(request.path)")
        }

        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if files.fileExists(atPath: done.path) { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTFail("timed out waiting for the script to capture \(name) — is the runner watching \(handshake.path)?")
    }

    #endif
}
