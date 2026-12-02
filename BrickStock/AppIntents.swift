import AppIntents
import BrickStoreKit

/// The intents, entities and queries live in BrickStoreKit (shared with the Mac MCP server's action layer).
struct BrickStockAppIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [BrickStoreKitAppIntents.self] }
}

struct BrickStockShortcuts: AppShortcutsProvider {
    /// Refreshes the inventories in Spotlight and in phrases ("Open <inventory> in BrickStock").
    @MainActor static func update(for workspace: Workspace) async {
        await workspace.updateSpotlightIndex()
        updateAppShortcutParameters()
    }

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenInventoryIntent(),
                    phrases: ["Open \(\.$target) in \(.applicationName)", "Show my \(.applicationName) inventory"],
                    shortTitle: "Open Inventory", systemImageName: "shippingbox")
        AppShortcut(intent: SearchCatalogIntent(),
                    phrases: ["Search the \(.applicationName) catalog", "Find a part in \(.applicationName)"],
                    shortTitle: "Search Catalog", systemImageName: "magnifyingglass")
        AppShortcut(intent: GetPriceGuideIntent(),
                    phrases: ["Get a price guide in \(.applicationName)", "What is a part worth in \(.applicationName)"],
                    shortTitle: "Price Guide", systemImageName: "dollarsign.circle")
        AppShortcut(intent: AddLotIntent(),
                    phrases: ["Add a lot in \(.applicationName)", "Add a part to \(\.$inventory) in \(.applicationName)"],
                    shortTitle: "Add Lot", systemImageName: "plus.rectangle.on.rectangle")
        AppShortcut(intent: PartOutItemIntent(),
                    phrases: ["Part out a set in \(.applicationName)"],
                    shortTitle: "Part Out", systemImageName: "square.grid.3x3")
        AppShortcut(intent: CreateInventoryIntent(),
                    phrases: ["Create an inventory in \(.applicationName)", "New \(.applicationName) inventory"],
                    shortTitle: "New Inventory", systemImageName: "doc.badge.plus")
    }
}
