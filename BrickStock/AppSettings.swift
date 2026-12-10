import BrickStoreKit
import Foundation

/// Preference keys (`@AppStorage` in views, `UserDefaults` elsewhere) and the values they hold.
enum AppSettings {
    static let defaultCurrency = "defaultCurrency"
    static let defaultCondition = "defaultCondition"
    static let priceGuideVAT = "priceGuide.vat"
    static let priceGuideMaxAge = "priceGuide.maxAgeDays"
    /// `BrickLink.PricingStrategy` (JSON): Add Items' suggested price and Apply Suggested Prices.
    static let pricingStrategy = "pricing.strategy"
    /// Uploads and finished picks so far; the review request comes on the third.
    static let reviewMoments = "review.moments"
    static let pictureMaxAge = "pictures.maxAgeDays"
    static let mcpEnabled = "mcp.enabled"
    /// Notify about new received orders and badge the app icon (`OrderAlerts`); off until turned on.
    static let newOrderNotifications = "orders.notifications"
    /// Upload Changes splits more than `BrickLink.Upload.defaultBatchSize` lots into batches; on until turned off.
    static let uploadInBatches = "upload.inBatches"
    /// `LotViewMode`: how an inventory shows its lots (Table, Rows or Cards).
    static let lotViewMode = "lots.viewMode"
    /// Joins remarks and comments when lots are consolidated, and splits a lot's remarks into its locations
    /// for picking; `BrickLink.Lot.defaultTagSeparator` (", ") until changed.
    static let tagSeparator = "lots.tagSeparator"
    /// Create Listing (`MarketplaceListing`): its own Adjust By (%) and Minimum Price on top of the pricing strategy,
    /// how lots group into listings, and `DiscountTiers` (JSON).
    static let listingAdjustment = "listing.adjustment"
    static let listingMinimumPrice = "listing.minimumPrice"
    static let listingCombinesSets = "listing.combinesSets"
    static let listingSplitsByTheme = "listing.splitsByTheme"
    static let listingMinimumSetsPerTheme = "listing.minimumSetsPerTheme"
    static let listingMinimumMinifiguresPerTheme = "listing.minimumMinifiguresPerTheme"
    static let listingTiers = "listing.discountTiers"
    static let listingFirmPrices = "listing.firmPrices"
    static let mcpPort = "mcp.port"
    static let mcpPermissions = "mcp.permissions"

    /// `MCPPermissions` raw value: catalog and inventory reading, until the user allows more.
    static let defaultMCPPermissions = 0x03

    static let defaultPriceGuideMaxAge = Int(BrickLink.PriceGuideCache.defaultUpdateInterval / 86_400)
    static let defaultPictureMaxAge = Int(BrickLink.PictureCache.defaultUpdateInterval / 86_400)

    /// The currency of new inventories: the chosen one, else the system's.
    static var newInventoryCurrency: String? {
        let code = UserDefaults.standard.string(forKey: defaultCurrency) ?? ""
        return code.isEmpty ? nil : code
    }

    #if os(macOS)
    /// Starts, restarts or stops the MCP server to match the preferences.
    @MainActor
    static func applyMCPSettings(to service: MCPService) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: mcpEnabled) else { return service.stop() }
        let port = defaults.object(forKey: mcpPort) as? Int ?? Int(MCPService.defaultPort)
        let permissions = MCPPermissions(rawValue: defaults.object(forKey: mcpPermissions) as? Int ?? defaultMCPPermissions)
        service.start(port: UInt16(min(max(port, validMCPPorts.lowerBound), validMCPPorts.upperBound)), permissions: permissions)
    }

    /// Unprivileged ports, as in BrickStore.
    static let validMCPPorts = 1025 ... 65535
    #endif

    /// Pushes the cache age preferences into the caches.
    @MainActor
    static func applyCacheSettings(to workspace: Workspace) async {
        let defaults = UserDefaults.standard
        let guides = defaults.object(forKey: priceGuideMaxAge) as? Int ?? defaultPriceGuideMaxAge
        let pictures = defaults.object(forKey: pictureMaxAge) as? Int ?? defaultPictureMaxAge
        await workspace.pictures.setUpdateInterval(TimeInterval(max(1, pictures)) * 86_400)
        await workspace.priceGuides()?.setUpdateInterval(TimeInterval(max(1, guides)) * 86_400)
    }
}

// String-backed storage for the enums BrickStoreKit doesn't give raw values.

extension BrickLink.Condition: @retroactive RawRepresentable {
    public init?(rawValue: String) {
        switch rawValue {
        case "new": self = .new
        case "used": self = .used
        case "any": self = .any
        default: return nil
        }
    }

    public var rawValue: String { actionValue }
}

/// One `@AppStorage` value. BrickStoreKit's synthesized `Codable` does the coding (no recursion through `rawValue`).
nonisolated extension BrickLink.PricingStrategy: @retroactive RawRepresentable {
    public init?(rawValue: String) {
        guard let value = try? JSONDecoder().decode(Self.self, from: Data(rawValue.utf8)) else { return nil }
        self = value
    }

    public var rawValue: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}
