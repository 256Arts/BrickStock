import BrickStoreKit
import Testing
@testable import BrickStock

@MainActor
struct StoreLocationTests {
    private func lot(_ remarks: String, quantity: Int) -> BrickLink.Lot {
        var lot = BrickLink.Lot()
        lot.remarks = remarks
        lot.quantity = quantity
        return lot
    }

    @Test func countsLotsAndQuantityPerLocation() {
        let lots = [lot("A01", quantity: 5), lot("A01, B02", quantity: 3), lot("", quantity: 7)]
        let byName = Dictionary(uniqueKeysWithValues: StoreLocation.all(in: lots, separator: ", ").map { ($0.name, $0) })
        #expect(byName["A01"]?.lotCount == 2)
        #expect(byName["A01"]?.quantity == 8)
        #expect(byName["B02"]?.quantity == 3)
        #expect(byName[""]?.lotCount == 1)
        #expect(byName[""]?.quantity == 7)
    }

    @Test func noLocationMatchesEmptyRemarks() {
        #expect(lot("", quantity: 1).isIn(location: "", separator: ", "))
        #expect(!lot("A01", quantity: 1).isIn(location: "", separator: ", "))
        #expect(lot("A01, B02", quantity: 1).isIn(location: "B02", separator: ", "))
    }

    @Test func quotedEmptyLocationIsNoLocation() {
        #expect(InventoryViewModel.typedLocations(in: #"location:"" red"#).locations == [""])
    }
}
