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

    @Test func renameLocationKeepsOthersAndMerges() {
        var lot = lot("A01, B02", quantity: 1)
        let renamed = lot.renameLocation("A01", to: "C03", separator: ", ")
        #expect(renamed)
        #expect(lot.remarks == "C03, B02")
        let merged = lot.renameLocation("C03", to: "B02", separator: ", ")
        #expect(merged)
        #expect(lot.remarks == "B02")
        let missing = lot.renameLocation("Z99", to: "A01", separator: ", ")
        #expect(!missing)
    }

    @Test func moveLocation() {
        var lot = lot("A01, B02", quantity: 1)
        let fromSource = lot.moveLocation(from: "A01", to: "C03", separator: ", ")
        #expect(fromSource && lot.remarks == "C03, B02")
        let fromAll = lot.moveLocation(from: nil, to: "D04", separator: ", ")
        #expect(fromAll && lot.remarks == "D04")
        let same = lot.moveLocation(from: nil, to: "D04", separator: ", ")
        #expect(!same)
        let toNone = lot.moveLocation(from: "D04", to: "", separator: ", ")
        #expect(toNone && lot.remarks.isEmpty)
        let intoFirst = lot.moveLocation(from: "", to: "A01", separator: ", ")
        #expect(intoFirst && lot.remarks == "A01")
    }
}

extension StoreLocationTests {
    @Test func previewCountScalesWithLots() {
        #expect(StoreLocation.previewCount(lots: 49, min: 49, max: 51) == 4)
        #expect(StoreLocation.previewCount(lots: 51, min: 49, max: 51) == 6)
        #expect(StoreLocation.previewCount(lots: 4, min: 4, max: 250) == 1)
        #expect(StoreLocation.previewCount(lots: 250, min: 4, max: 250) == 8)
    }
}
