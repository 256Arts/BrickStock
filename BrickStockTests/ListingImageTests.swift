import BrickStoreKit
import Foundation
import SwiftUI
import Testing
@testable import BrickStock

@MainActor
struct ListingImageTests {
    private func listing(_ type: Character, count: Int) -> MarketplaceListing {
        let lots = (0 ..< count).map { index -> BrickLink.Lot in
            var lot = BrickLink.Lot()
            var incomplete = BrickLink.RawReference()
            incomplete.itemTypeID = type
            incomplete.itemID = type == "S" ? "75192-1" : "sw\(index)"
            incomplete.itemName = type == "S" ? "Millennium Falcon" : "Figure \(index)"
            incomplete.categoryName = "Star Wars"
            lot.reference = .unresolved(incomplete)
            lot.quantity = index % 4 == 0 ? 2 : 1
            lot.price = Double(index * 3) + 2.4
            return lot
        }
        return MarketplaceListing.listings(for: lots, options: .init()) { ListingPricing.roundNumber($0.price) }[0]
    }

    @Test(arguments: [("M" as Character, 20), ("M", 7), ("S", 1)])
    func imagesAreSquare(_ type: Character, _ count: Int) throws {
        let listing = listing(type, count: count)
        let renderer = ImageRenderer(content: ListingImage(listing: listing, page: 0, pageCount: 1, pictures: [:]))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.width == 1200 && image.height == 1200)
        let data = try #require(ListingImageFile.png(image))
        Attachment.record(data, named: "listing-\(type)-\(count).png")
    }
}
