import BrickStoreKit
import Foundation
import Testing
@testable import BrickStock

struct BrickStockTests {
    @Test func bsxTypeIsDeclared() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "UTImportedTypeDeclarations") != nil)
    }

    @Test(arguments: [
        SidebarItem.brickLink(.orders),
        .inventory(.library("My: Parts.bsx")),
        .inventory(.recent(UUID())),
    ])
    func sidebarSelectionRestores(_ item: SidebarItem) {
        #expect(SidebarItem(rawValue: item.rawValue) == item)
    }

    @Test func rejectsUnknownSelections() {
        #expect(SidebarItem(rawValue: "bricklink:nope") == nil)
        #expect(SidebarItem(rawValue: "recent:not-a-uuid") == nil)
        #expect(SidebarItem(rawValue: "garbage") == nil)
    }

    @Test func pricingStrategyStoresAsOneSetting() {
        let strategy = BrickLink.PricingStrategy(time: .current, price: .average, adjustment: 12.5, rounding: .endingInNine, minimumPrice: 0.03)
        #expect(BrickLink.PricingStrategy(rawValue: strategy.rawValue) == strategy)
        #expect(BrickLink.PricingStrategy(rawValue: "garbage") == nil)
        #expect(strategy.summary.contains("+12.5%"))
    }
}
