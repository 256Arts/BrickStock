import BrickStoreKit
import Foundation
import Testing
@testable import BrickStock

private func lot(_ type: Character, _ id: String, name: String, theme: String = "Star Wars", quantity: Int = 1, price: Double,
                 sale: Int = 0, comments: String = "", status: BrickLink.Status = .include) -> BrickLink.Lot {
    var lot = BrickLink.Lot()
    var incomplete = BrickLink.RawReference()
    incomplete.itemTypeID = type
    incomplete.itemID = id
    incomplete.itemName = name
    incomplete.categoryName = theme
    lot.reference = .unresolved(incomplete)
    lot.quantity = quantity
    lot.price = price
    lot.sale = sale
    lot.condition = .used
    lot.comments = comments
    lot.status = status
    return lot
}

private func wholePrice(_ lot: BrickLink.Lot) -> Int? { ListingPricing.roundNumber(lot.sellingPrice) }

struct MarketplaceListingTests {
    @Test func setsAreSeparateUnlessCombined() {
        let lots = [
            lot("M", "sw0001a", name: "Luke Skywalker", price: 4.4),
            lot("S", "75192-1", name: "Millennium Falcon", price: 812.5),
            lot("P", "3001", name: "Brick 2 x 4", price: 0.1),
            lot("S", "10179-1", name: "UCS Falcon", price: 990),
            lot("M", "sw0003", name: "Excluded", price: 3, status: .exclude),
            lot("S", "6080-1", name: "Out of stock", quantity: 0, price: 500),
        ]
        let separate = MarketplaceListing.listings(for: lots, options: .init(), price: wholePrice)
        #expect(separate.map(\.kind) == [.set, .set, .minifigures])
        #expect(separate[0].title == "LEGO 75192 Millennium Falcon")
        #expect(separate[0].entries[0].price == 825)
        let combined = MarketplaceListing.listings(for: lots, options: .init(combinesSets: true), price: wholePrice)
        #expect(combined.map(\.kind) == [.sets, .minifigures])
        #expect(combined[0].entries.map(\.number) == [1, 2])
    }

    @Test func smallThemesShareAnOverflowListing() {
        let figures = (0 ..< 6).map { lot("M", "sw\($0)", name: "SW", price: 3) }
            + (0 ..< 4).map { lot("M", "hp\($0)", name: "HP", theme: "Harry Potter", price: 3) }
            + [lot("M", "cty1", name: "City", theme: "Town / City", quantity: 2, price: 3)]
        var options = MarketplaceListing.Options(splitsByTheme: true)
        let listings = MarketplaceListing.listings(for: figures, options: options, price: wholePrice)
        #expect(listings.map(\.theme) == [.named("Star Wars"), .other])
        #expect(listings.map(\.title) == ["LEGO Star Wars Minifigures", "LEGO Minifigures, Assorted Themes"])
        #expect(listings[1].entries.count == 5)
        options.minimumMinifiguresPerTheme = 10
        #expect(MarketplaceListing.listings(for: figures, options: options, price: wholePrice).map(\.theme) == [nil])
        options.minimumMinifiguresPerTheme = 2
        #expect(MarketplaceListing.listings(for: figures, options: options, price: wholePrice).map(\.theme)
            == [.named("Harry Potter"), .named("Star Wars"), .named("Town")])
    }

    @Test func descriptionHasCurrencyAndReachableTiers() {
        let options = MarketplaceListing.Options(tiers: [.init(quantity: 15, percent: 20), .init(quantity: 5, percent: 10),
                                                         .init(quantity: 3, percent: 0)])
        let listing = MarketplaceListing.listings(for: [lot("M", "sw0001a", name: "Luke", price: 4),
                                                        lot("M", "sw0002", name: "Han", quantity: 20, price: 12)],
                                                  options: options, price: wholePrice)[0]
        #expect(listing.title == "LEGO Minifigures")
        #expect(listing.tiersText == "Buy 5, get 10% off · Buy 15, get 20% off")
        let text = listing.description
        #expect(text.contains("• Buy 5, get 10% off\n• Buy 15, get 20% off"))
        #expect(text.contains("2. Luke (sw0001a) – \(listing.priceText(4))\n"))
        #expect(text.contains("1. Han (sw0002) – \(listing.priceText(12)) (20 available)"))
    }

    @Test func pricingUsesTheGuideOrTheLotAndRounds() {
        let strategy = BrickLink.PricingStrategy(excludesCommentedLots: true)
        var pricing = ListingPricing(strategy: strategy, adjustment: -10, minimumPrice: 0, guideRate: 1.4, lotRate: 1.4)
        // No price guide: the lot's price after sale, converted: 20 × 0.5 × 1.4 × 0.9 = 12.6.
        #expect(pricing.price(for: lot("M", "a", name: "", price: 20, sale: 50)) == 13)
        #expect(pricing.price(for: lot("M", "a", name: "", price: 0)) == nil)
        pricing.minimumPrice = 2.5
        #expect(pricing.price(for: lot("M", "a", name: "", price: 0.2)) == 3)
        #expect(ListingPricing.roundNumber(47.4) == 45 && ListingPricing.roundNumber(812) == 800 && ListingPricing.roundNumber(0.3) == 1)
    }

    @Test func imagesHoldAtMostTwentyEvenly() {
        let lots = (0 ..< 45).map { lot("M", "f\($0)", name: "Fig", price: 1) }
        let listing = MarketplaceListing.listings(for: lots, options: .init(), price: wholePrice)[0]
        #expect(listing.imagePages.map(\.count) == [15, 15, 15])
        #expect(MarketplaceListing.grid(for: 20) == (5, 4))
        #expect(MarketplaceListing.grid(for: 15) == (4, 4))
    }

    @Test func tiersRoundTripThroughAppStorage() {
        #expect(DiscountTiers(rawValue: DiscountTiers.default.rawValue) == .default)
    }
}
