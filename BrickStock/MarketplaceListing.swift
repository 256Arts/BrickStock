import BrickStoreKit
import Foundation

/// A classified-ad listing (Facebook Marketplace, Kijiji, Craigslist…) made from sets and minifigures. Minifigures
/// share one listing; sets get one each, or share one when combined. Combined listings can split by theme.
/// Prices are whole numbers in the system currency, written with its symbol (`ListingPricing`).
nonisolated struct MarketplaceListing: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// One set on its own.
        case set
        /// Several sets in one listing.
        case sets
        case minifigures
    }

    /// Buy at least `quantity` items, get `percent` off (combined listings).
    struct DiscountTier: Codable, Hashable, Identifiable, Sendable {
        var id = UUID()
        var quantity: Int
        var percent: Int
    }

    /// How lots become listings (`@AppStorage` values, besides the tiers).
    struct Options: Hashable, Sendable {
        var combinesSets = false
        var splitsByTheme = false
        /// Pieces a theme needs for its own listing; smaller themes share an "other themes" one.
        var minimumSetsPerTheme = 3
        var minimumMinifiguresPerTheme = 5
        var tiers: [DiscountTier] = DiscountTiers.default.tiers
        /// ISO code prices are written in.
        var currencyCode = "USD"
        /// Adds "Firm prices" to the description.
        var firmPrices = false

        /// The tiers that mean something, by quantity (one per quantity).
        var effectiveTiers: [DiscountTier] {
            var seen = Set<Int>()
            return tiers.filter { $0.quantity > 1 && $0.percent > 0 && $0.percent < 100 }
                .sorted { $0.quantity < $1.quantity }
                .filter { seen.insert($0.quantity).inserted }
        }
    }

    /// One lot in a listing.
    struct Entry: Identifiable, Hashable, Sendable {
        var id: BrickLink.Lot.ID { lot.id }
        var lot: BrickLink.Lot
        /// 1-based, as numbered in the images and description.
        var number: Int
        /// Per unit, a whole number in the system currency.
        var price: Int

        var name: String { lot.itemName.isEmpty ? lot.itemID : lot.itemName }
        /// The set number buyers search for ("75192", not BrickLink's "75192-1").
        var displayID: String {
            lot.itemTypeID == "S" && lot.itemID.hasSuffix("-1") ? String(lot.itemID.dropLast(2)) : lot.itemID
        }
    }

    /// What a combined listing holds when split by theme.
    enum Theme: Hashable, Sendable {
        case named(String)
        /// Themes too small for their own listing.
        case other
    }

    var id: String
    var kind: Kind
    var theme: Theme?
    var entries: [Entry]
    var tiers: [DiscountTier]
    var currencyCode = "USD"
    var firmPrices = false

    /// Lots a listing can be made from: included sets and minifigures in stock.
    static func isListable(_ lot: BrickLink.Lot) -> Bool {
        lot.status != .exclude && lot.quantity > 0 && (lot.itemTypeID == "S" || lot.itemTypeID == "M")
    }

    /// The theme a lot is in: its category's top level ("Star Wars" for "Star Wars / Star Wars Episode 4/5/6").
    static func theme(of lot: BrickLink.Lot) -> String {
        let top = lot.categoryName.components(separatedBy: " / ").first?.trimmingCharacters(in: .whitespaces) ?? ""
        return top.isEmpty ? String(localized: "Other") : top
    }

    /// The listings for `lots`, in their order: sets, then minifigures. Lots `price` can't price are left out.
    static func listings(for lots: [BrickLink.Lot], options: Options, price: (BrickLink.Lot) -> Int?) -> [MarketplaceListing] {
        let tiers = options.effectiveTiers
        let lots = lots.filter(isListable)
        func entries(_ lots: [BrickLink.Lot]) -> [Entry] {
            sorted(lots).compactMap { lot in price(lot).map { (lot, $0) } }.enumerated().map { Entry(lot: $1.0, number: $0 + 1, price: $1.1) }
        }
        func combined(_ kind: Kind, _ lots: [BrickLink.Lot], minimum: Int) -> [MarketplaceListing] {
            groups(lots, splitsByTheme: options.splitsByTheme, minimum: minimum).compactMap { theme, lots in
                let entries = entries(lots)
                guard !entries.isEmpty else { return nil }
                return MarketplaceListing(id: "\(kind)-\(theme.map { "\($0)" } ?? "all")", kind: kind, theme: theme,
                                          entries: entries, tiers: applicable(tiers, to: entries),
                                          currencyCode: options.currencyCode, firmPrices: options.firmPrices)
            }
        }
        let sets = lots.filter { $0.itemTypeID == "S" }
        var listings: [MarketplaceListing] = if options.combinesSets {
            combined(.sets, sets, minimum: options.minimumSetsPerTheme)
        } else {
            sets.compactMap { lot in
                entries([lot]).first.map { MarketplaceListing(id: lot.id.uuidString, kind: .set, entries: [$0], tiers: [],
                                       currencyCode: options.currencyCode, firmPrices: options.firmPrices) }
            }
        }
        listings += combined(.minifigures, lots.filter { $0.itemTypeID == "M" }, minimum: options.minimumMinifiguresPerTheme)
        return listings
    }

    /// Themes with the most lots first, then the newest year first (unknown years last), then by name.
    static func sorted(_ lots: [BrickLink.Lot]) -> [BrickLink.Lot] {
        let counts = Dictionary(grouping: lots, by: theme(of:)).mapValues(\.count)
        return lots.sorted { a, b in
            let (ta, tb) = (theme(of: a), theme(of: b))
            if ta != tb {
                let (ca, cb) = (counts[ta] ?? 0, counts[tb] ?? 0)
                return ca != cb ? ca > cb : ta.localizedStandardCompare(tb) == .orderedAscending
            }
            let (ya, yb) = (a.item?.yearReleased ?? 0, b.item?.yearReleased ?? 0)
            if ya != yb { return ya > yb }
            return a.itemName.localizedStandardCompare(b.itemName) == .orderedAscending
        }
    }

    /// Bundle tiers a buyer can reach: no more than the listing holds.
    static func applicable(_ tiers: [DiscountTier], to entries: [Entry]) -> [DiscountTier] {
        let total = entries.reduce(0) { $0 + $1.lot.quantity }
        return tiers.filter { $0.quantity <= total }
    }

    /// Themes with at least `minimum` pieces each get a group (by name), the rest share `.other` (last). Without
    /// splitting, or when no theme is big enough, everything is one group with no theme.
    static func groups(_ lots: [BrickLink.Lot], splitsByTheme: Bool, minimum: Int) -> [(Theme?, [BrickLink.Lot])] {
        guard !lots.isEmpty else { return [] }
        guard splitsByTheme else { return [(nil, lots)] }
        let byTheme = Dictionary(grouping: lots, by: theme(of:))
        let big = byTheme.filter { $0.value.reduce(0) { $0 + $1.quantity } >= max(1, minimum) }
        guard !big.isEmpty else { return [(nil, lots)] }
        var groups: [(Theme?, [BrickLink.Lot])] = big.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { name in (.named(name), lots.filter { theme(of: $0) == name }) }
        let rest = lots.filter { big[theme(of: $0)] == nil }
        if !rest.isEmpty { groups.append((.other, rest)) }
        return groups
    }

    // MARK: Text

    var isCombined: Bool { kind != .set }

    /// The tiers as one line: "Buy 5, get 10% off · Buy 15, get 20% off".
    var tiersText: String {
        tiers.map { String(localized: "Buy \($0.quantity), get \($0.percent)% off") }.joined(separator: " · ")
    }

    var title: String {
        switch (kind, theme) {
        case (.set, _):
            guard let entry = entries.first else { return "" }
            return String(localized: "LEGO \(entry.displayID) \(entry.name)")
        case (.sets, .named(let name)?): return String(localized: "LEGO \(name) Sets")
        case (.sets, .other?): return String(localized: "LEGO Sets, Assorted Themes")
        case (.sets, nil): return String(localized: "LEGO Sets")
        case (.minifigures, .named(let name)?): return String(localized: "LEGO \(name) Minifigures")
        case (.minifigures, .other?): return String(localized: "LEGO Minifigures, Assorted Themes")
        case (.minifigures, nil): return String(localized: "LEGO Minifigures")
        }
    }

    /// The listing picker's name for it.
    var shortTitle: String {
        switch (kind, theme) {
        case (.set, _): title
        case (.sets, .named(let name)?): String(localized: "\(name) Sets (\(entries.count))")
        case (.sets, .other?): String(localized: "Other Sets (\(entries.count))")
        case (.sets, nil): String(localized: "Sets (\(entries.count))")
        case (.minifigures, .named(let name)?): String(localized: "\(name) Minifigures (\(entries.count))")
        case (.minifigures, .other?): String(localized: "Other Minifigures (\(entries.count))")
        case (.minifigures, nil): String(localized: "Minifigures (\(entries.count))")
        }
    }

    /// The price as written in listings: a whole number with the currency's symbol.
    func priceText(_ price: Int) -> String {
        price.formatted(.currency(code: currencyCode).precision(.fractionLength(0)))
    }

    /// The cheapest item's price.
    var minimumPrice: Int { entries.map(\.price).min() ?? 0 }
    /// Every item at its price, times the quantity in stock.
    var totalPrice: Int { entries.reduce(0) { $0 + $1.price * $1.lot.quantity } }

    var description: String {
        isCombined ? combinedDescription : setDescription
    }

    private var setDescription: String {
        guard let entry = entries.first else { return "" }
        let lot = entry.lot
        var lines = [title]
        if let year = lot.item?.yearReleased { lines.append(String(localized: "Released \(String(year))")) }
        lines.append(String(localized: "Condition: \(Self.conditionText(lot))"))
        lines.append(String(localized: "Price: \(priceText(entry.price))"))
        if lot.quantity > 1 { lines.append(String(localized: "\(lot.quantity) available")) }
        if firmPrices { lines.append(String(localized: "Firm prices")) }
        if !lot.comments.isEmpty { lines += ["", lot.comments] }
        return lines.joined(separator: "\n")
    }

    private var combinedDescription: String {
        let conditions = Set(entries.map { Self.conditionText($0.lot) })
        let mixed = conditions.count > 1
        var lines = [kind == .sets ? String(localized: "\(entries.count) LEGO sets, priced individually.")
            : String(localized: "\(entries.count) LEGO minifigures, priced individually.")]
        if !mixed, let condition = conditions.first { lines.append(String(localized: "Condition: \(condition)")) }
        if !tiers.isEmpty {
            lines += ["", String(localized: "Bundle deals:")]
            lines += tiers.map { "• " + String(localized: "Buy \($0.quantity), get \($0.percent)% off") }
        }
        if firmPrices { lines.append(String(localized: "Firm prices")) }
        lines.append("")
        for entry in entries {
            var line = "\(entry.number). \(entry.name) (\(entry.displayID))"
            if mixed { line += ", " + Self.conditionText(entry.lot) }
            line += " – " + priceText(entry.price)
            if entry.lot.quantity > 1 { line += " " + String(localized: "(\(entry.lot.quantity) available)") }
            lines.append(line)
        }
        lines += ["", String(localized: "Message me the numbers you’d like.")]
        return lines.joined(separator: "\n")
    }

    static func conditionText(_ lot: BrickLink.Lot) -> String {
        let condition = lot.condition == .new ? String(localized: "New") : String(localized: "Used")
        let sub: String? = switch lot.subCondition {
        case .none: nil
        case .complete: String(localized: "complete")
        case .incomplete: String(localized: "incomplete")
        case .sealed: String(localized: "sealed")
        }
        return sub.map { "\(condition), \($0)" } ?? condition
    }

    // MARK: Images

    /// Most items in one image.
    static let maxPerImage = 20

    /// The entries split into images of at most `maxPerImage`, as evenly as possible.
    var imagePages: [[Entry]] {
        guard entries.count > Self.maxPerImage else { return [entries] }
        let pageCount = (entries.count + Self.maxPerImage - 1) / Self.maxPerImage
        let base = entries.count / pageCount, extra = entries.count % pageCount
        var pages: [[Entry]] = [], start = 0
        for page in 0 ..< pageCount {
            let count = base + (page < extra ? 1 : 0)
            pages.append(Array(entries[start ..< start + count]))
            start += count
        }
        return pages
    }

    /// Columns and rows of a square grid for `count` cells (20 → 5 × 4).
    static func grid(for count: Int) -> (columns: Int, rows: Int) {
        guard count > 0 else { return (1, 1) }
        let columns = Int(Double(count).squareRoot().rounded(.up))
        return (columns, (count + columns - 1) / columns)
    }
}

/// Listing prices: the suggested-pricing strategy's price guide value ("Based on", "Price"), converted to the system
/// currency, with the marketplace's own adjustment and minimum, rounded to a round whole number. Lots the strategy
/// leaves alone (with comments, when it excludes them) or without price guide data use their own price, converted.
nonisolated struct ListingPricing: Sendable {
    var strategy: BrickLink.PricingStrategy
    /// Percent added to (or, negative, taken off) every price.
    var adjustment: Double
    /// The lowest listing price, in the system currency; 0 for none.
    var minimumPrice: Double
    var vatType = BrickLink.VatType.excluded
    var guides: [BrickLink.PriceGuide.Key: BrickLink.PriceGuide] = [:]
    /// USD → system currency.
    var guideRate: Double
    /// Inventory currency → system currency.
    var lotRate: Double

    func price(for lot: BrickLink.Lot) -> Int? {
        let usesGuide = !(strategy.excludesCommentedLots && !lot.comments.isEmpty)
        let base: Double
        if usesGuide, let guide = lot.priceGuideKey(vatType: vatType).flatMap({ guides[$0] }),
           let value = strategy.guidePrice(in: guide, condition: lot.condition) {
            base = value * guideRate
        } else {
            base = lot.sellingPrice * lotRate
        }
        let adjusted = base * (1 + (adjustment.isFinite ? adjustment : 0) / 100)
        guard adjusted > 0, adjusted.isFinite else { return nil }
        let minimum = minimumPrice > 0 && minimumPrice.isFinite ? Int(minimumPrice.rounded(.up)) : 1
        return max(Self.roundNumber(adjusted), minimum, 1)
    }

    /// A round whole number for the price's size: 7, 18, 45, 120, 275, 850.
    static func roundNumber(_ value: Double) -> Int {
        let step: Double = switch value {
        case ..<20: 1
        case ..<100: 5
        case ..<500: 10
        case ..<1000: 25
        default: 50
        }
        return max(1, Int((value / step).rounded() * step))
    }
}

/// The discount tiers as one JSON `@AppStorage` value (encoded as the plain array, so `rawValue` doesn't recurse).
nonisolated struct DiscountTiers: Hashable, Sendable, RawRepresentable {
    var tiers: [MarketplaceListing.DiscountTier]

    init(tiers: [MarketplaceListing.DiscountTier]) { self.tiers = tiers }

    static let `default` = DiscountTiers(tiers: [.init(quantity: 5, percent: 10), .init(quantity: 15, percent: 20)])

    // Not RawRepresentable's rawValue comparison.
    static func == (a: Self, b: Self) -> Bool { a.tiers == b.tiers }
    func hash(into hasher: inout Hasher) { hasher.combine(tiers) }

    init?(rawValue: String) {
        guard let tiers = try? JSONDecoder().decode([MarketplaceListing.DiscountTier].self, from: Data(rawValue.utf8)) else { return nil }
        self.tiers = tiers
    }

    var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(tiers)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}

nonisolated extension BrickLink.Lot {
    /// Per-unit price after the lot's sale: what a BrickLink buyer pays.
    var sellingPrice: Double { price * (1 - Double(sale) / 100) }
}
