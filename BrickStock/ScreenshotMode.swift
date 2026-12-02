import BrickStoreKit
import SwiftUI

/// Deterministic demo state for App Store screenshots, switched on by the `-screenshotMode` launch
/// argument the UI test passes.
///
/// The app has no database of its own: user data is the library (`.bsx` files in iCloud Documents),
/// recent files, the BrickLink account and its working copies. A screenshot run gets a workspace
/// whose every one of those is throwaway — a fresh library folder in `tmp`, recents in their own
/// defaults domain, the offline demo BrickLink account (`AccountClient.demoAccessToken`) — and seeds the library there.
/// The catalog, pictures, price guides and exchange rates are public caches and stay shared, so a
/// run doesn't download the catalog again.
enum ScreenshotMode {

    /// Whether this launch is a screenshot run.
    static var isActive: Bool {
        ProcessInfo.processInfo.arguments.contains("-screenshotMode")
    }

    /// No lock screen in this app; kept for the shared contract.
    static var bypassesAuthentication: Bool { isActive }

    /// The inventory the walk opens first.
    static let featuredInventory = "Modular Building Parts"

    /// A workspace that can't reach the user's data, with the demo library written into it.
    @MainActor
    static func workspace() -> Workspace {
        let root = URL.temporaryDirectory.appending(path: "ScreenshotMode/\(UUID().uuidString)", directoryHint: .isDirectory)
        let libraryURL = root.appending(path: "Library", directoryHint: .isDirectory)
        let brickLinkURL = root.appending(path: "BrickLink", directoryHint: .isDirectory)
        let recentsSuite = "ScreenshotMode.RecentFiles"
        UserDefaults.standard.removePersistentDomain(forName: recentsSuite)
        let recentsDefaults = UserDefaults(suiteName: recentsSuite) ?? .standard
        // Pick progress stays out of iCloud; `-keepPickProgress` keeps the last run's (the relaunch test).
        let pickSuite = "ScreenshotMode.PickProgress"
        if !ProcessInfo.processInfo.arguments.contains("-keepPickProgress") {
            UserDefaults.standard.removePersistentDomain(forName: pickSuite)
        }
        let pickDefaults = UserDefaults(suiteName: pickSuite) ?? .standard
        let workspace = Workspace(
            library: Library(folderURL: libraryURL),
            recents: RecentFiles(defaults: recentsDefaults),
            account: BrickLinkAccount(credentials: BrickLink.InMemoryCredentialStore(accessToken: BrickLink.AccountClient.demoAccessToken),
                                      orderCacheURL: nil),
            pickProgress: PickProgress(store: DefaultsPickProgressStore(defaults: pickDefaults)),
            brickLinkFolderURL: brickLinkURL)
        guard verify(folders: [libraryURL, brickLinkURL], recents: recentsDefaults),
              recentsDefaults !== pickDefaults, pickDefaults !== UserDefaults.standard else { return workspace }
        seed(libraryURL)
        workspace.requestedInventory = .library("\(featuredInventory).\(Library.fileExtension)")
        return workspace
    }

    /// Writes the demo inventories. Enough lots to fill a tall window; items resolve against the
    /// catalog when the documents load, so only ids are written.
    private static func seed(_ folder: URL) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var lotCount = 0
            for inventory in DemoInventory.all {
                let lots = inventory.lots.map(\.lot)
                lotCount += lots.count
                var demo = BrickLink.Inventory(lots: lots)
                demo.purpose = inventory.purpose
                let data = demo.bsxData(changelogID: 0)
                try data.write(to: folder.appending(path: "\(inventory.name).\(Library.fileExtension)"), options: .atomic)
            }
            report("ready — library in tmp, demo BrickLink account; seeded \(DemoInventory.all.count) inventories, \(lotCount) lots")
        } catch {
            report("FAILED — couldn't write the demo library: \(error)")
        }
    }

    /// Whether everything the seed writes is throwaway, checked before the first write.
    private static func verify(folders: [URL], recents: UserDefaults) -> Bool {
        let tmp = URL.temporaryDirectory.standardizedFileURL.path(percentEncoded: false)
        let outside = folders.filter { !$0.standardizedFileURL.path(percentEncoded: false).hasPrefix(tmp) }
        guard outside.isEmpty else {
            report("REFUSED — \(outside.map { $0.path(percentEncoded: false) }.joined(separator: ", ")) is outside tmp, so seeding would write into real user data.")
            return false
        }
        guard recents !== UserDefaults.standard else {
            report("REFUSED — recent files would share the app's own defaults.")
            return false
        }
        return true
    }

    // MARK: - Saying what happened

    /// What this launch did, in one line, for the walk and for the runner.
    private(set) static var status = "the seed has not run"

    private static func report(_ line: String) {
        status = line
        print("SCREENSHOT MODE: \(line)")
    }
}

/// The seeded library: a parts inventory for a modular building (the one the walk shows), and a few
/// more so the sidebar reads like a real library.
private struct DemoInventory {
    let name: String
    var purpose = InventoryPurpose.collection
    let lots: [DemoLot]

    static let all: [DemoInventory] = [
        DemoInventory(name: ScreenshotMode.featuredInventory, purpose: .store, lots: [
            DemoLot("3001", color: 5, quantity: 120, price: 0.12, remarks: "A01", tiers: [(50, 0.11), (100, 0.10)]),
            DemoLot("3001", color: 1, quantity: 84, price: 0.11, remarks: "A01"),
            DemoLot("3004", color: 88, quantity: 350, price: 0.06, remarks: "A02", tiers: [(100, 0.05)]),
            DemoLot("3010", color: 2, quantity: 140, price: 0.09, remarks: "A03"),
            DemoLot("3622", color: 86, quantity: 96, price: 0.07, remarks: "A03"),
            DemoLot("60593", color: 11, quantity: 24, price: 0.35, remarks: "B01", comments: "Includes glass"),
            DemoLot("60601", color: 12, quantity: 24, price: 0.18, remarks: "B01"),
            DemoLot("60592", color: 1, quantity: 18, price: 0.22, remarks: "B02"),
            DemoLot("60596", color: 1, quantity: 4, price: 0.45, remarks: "B02"),
            DemoLot("2357", color: 59, quantity: 40, price: 0.15, remarks: "A04"),
            DemoLot("3040", color: 88, quantity: 72, price: 0.08, remarks: "A05"),
            DemoLot("3069", color: 85, quantity: 200, price: 0.05, remarks: "C01", tiers: [(100, 0.04)]),
            DemoLot("3068", color: 1, quantity: 64, price: 0.10, condition: .used, remarks: "C01"),
            DemoLot("3070", color: 3, quantity: 150, price: 0.08, remarks: "C02"),
            DemoLot("87087", color: 86, quantity: 110, price: 0.05, remarks: "C02"),
            DemoLot("3062", color: 2, quantity: 60, price: 0.04, remarks: "C03"),
            DemoLot("4073", color: 5, quantity: 100, price: 0.03, remarks: "C03"),
            DemoLot("98138", color: 36, quantity: 48, price: 0.06, remarks: "C03"),
            DemoLot("3024", color: 85, quantity: 400, price: 0.02, remarks: "D01", tiers: [(200, 0.018)]),
            DemoLot("3023", color: 11, quantity: 300, price: 0.03, remarks: "D01"),
            DemoLot("15573", color: 2, quantity: 50, price: 0.04, remarks: "D02"),
            DemoLot("3020", color: 6, quantity: 30, price: 0.14, remarks: "D02"),
            DemoLot("3958", color: 86, quantity: 6, price: 0.85, condition: .used, remarks: "D03", comments: "Light play wear"),
            DemoLot("3005", color: 4, quantity: 30, price: 0.06, remarks: "A06", sale: 10),
        ]),
        DemoInventory(name: "Modular Sets", lots: [
            DemoLot("10297-1", type: "S", color: 0, quantity: 1, price: 189.99),
            DemoLot("10312-1", type: "S", color: 0, quantity: 1, price: 229.99),
            DemoLot("10270-1", type: "S", color: 0, quantity: 1, price: 179.99, condition: .used, comments: "Complete with box"),
            DemoLot("10278-1", type: "S", color: 0, quantity: 2, price: 199.99),
            DemoLot("10255-1", type: "S", color: 0, quantity: 1, price: 349.99, condition: .used),
        ]),
        DemoInventory(name: "Bulk Plates", purpose: .store, lots: [
            DemoLot("3023", color: 86, quantity: 1200, price: 0.02),
            DemoLot("3022", color: 1, quantity: 400, price: 0.04),
            DemoLot("3710", color: 85, quantity: 650, price: 0.03),
            DemoLot("3020", color: 11, quantity: 220, price: 0.12),
            // Scope bar: one lot needs attention (unpriced), one is excluded.
            DemoLot("3021", color: 5, quantity: 90, price: 0),
            DemoLot("3795", color: 2, quantity: 35, price: 0.06, status: .exclude),
        ]),
        DemoInventory(name: "Spring Restock", purpose: .purchase, lots: [
            DemoLot("3001", color: 7, quantity: 60, price: 0.12, have: 60),
            DemoLot("3003", color: 3, quantity: 80, price: 0.08, have: 50),
            DemoLot("3039", color: 5, quantity: 40, price: 0.09),
        ]),
        DemoInventory(name: "Corner Café MOC", purpose: .build, lots: [
            DemoLot("3001", color: 5, quantity: 48, price: 0, have: 48),
            DemoLot("3010", color: 2, quantity: 64, price: 0, have: 40),
            DemoLot("60593", color: 11, quantity: 12, price: 0, have: 12),
            DemoLot("60601", color: 12, quantity: 12, price: 0, have: 6),
            DemoLot("3069", color: 85, quantity: 80, price: 0, have: 25),
            DemoLot("87087", color: 86, quantity: 30, price: 0),
            DemoLot("3024", color: 85, quantity: 120, price: 0, have: 120),
            // Enough parts to fill the build screenshot.
            DemoLot("3004", color: 88, quantity: 96, price: 0, have: 96),
            DemoLot("3622", color: 86, quantity: 40, price: 0, have: 18),
            DemoLot("2357", color: 59, quantity: 16, price: 0, have: 16),
            DemoLot("60592", color: 1, quantity: 10, price: 0, have: 4),
            DemoLot("60596", color: 1, quantity: 2, price: 0, have: 2),
            DemoLot("3040", color: 88, quantity: 36, price: 0),
            DemoLot("3068", color: 1, quantity: 24, price: 0, have: 24),
            DemoLot("3070", color: 3, quantity: 12, price: 0, have: 7),
            DemoLot("4073", color: 5, quantity: 30, price: 0, have: 30),
            DemoLot("98138", color: 36, quantity: 20, price: 0, have: 8),
            DemoLot("3023", color: 11, quantity: 60, price: 0, have: 60),
            DemoLot("15573", color: 2, quantity: 44, price: 0, have: 20),
            DemoLot("3020", color: 6, quantity: 8, price: 0, have: 8),
            DemoLot("3958", color: 86, quantity: 2, price: 0),
            DemoLot("3062", color: 2, quantity: 18, price: 0, have: 18),
        ]),
    ]
}

private struct DemoLot {
    var lot: BrickLink.Lot

    init(_ itemID: String, type: Character = "P", color: UInt32, quantity: Int, price: Double,
         condition: BrickLink.Condition = .new, remarks: String = "", comments: String = "",
         tiers: [(Int, Double)] = [], sale: Int = 0, have: Int = 0, status: BrickLink.Status = .include) {
        var incomplete = BrickLink.Incomplete()
        incomplete.itemID = itemID
        incomplete.itemTypeID = type
        incomplete.colorID = color
        var lot = BrickLink.Lot()
        lot.incomplete = incomplete
        lot.quantity = quantity
        lot.price = price
        lot.condition = condition
        lot.remarks = remarks
        lot.comments = comments
        lot.sale = sale
        lot.have = have
        lot.status = status
        for (index, tier) in tiers.prefix(3).enumerated() {
            lot.tierPrices[index] = .init(quantity: tier.0, price: tier.1)
        }
        self.lot = lot
    }
}

extension View {

    /// Carries `ScreenshotMode.status` into the accessibility tree, where the walk reads it.
    @ViewBuilder
    func screenshotModeStatus() -> some View {
        if ScreenshotMode.isActive {
            overlay(alignment: .topLeading) {
                Text(ScreenshotMode.status)
                    .font(.system(size: 1))
                    .opacity(0.001)
                    .accessibilityIdentifier("ScreenshotMode.Status")
                    .allowsHitTesting(false)
            }
        } else {
            self
        }
    }
}
