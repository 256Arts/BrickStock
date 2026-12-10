import BrickStoreKit
import Foundation
import Testing
@testable import BrickStock

struct LotExportTests {
    private func inventory() -> BrickLink.Inventory {
        let lots = (1 ... 3).map { n -> BrickLink.Lot in
            var lot = BrickLink.Lot()
            lot.incomplete = BrickLink.Incomplete()
            lot.incomplete?.itemTypeID = "P"
            lot.incomplete?.itemID = "300\(n)"
            lot.quantity = n
            lot.price = Double(n)
            return lot
        }
        return BrickLink.Inventory(lots: lots)
    }

    @Test func selectionRoundTripsThroughBSXAndCSV() async throws {
        let inventory = inventory()
        let picked = Set(inventory.lots.dropFirst().map(\.id))
        let export = LotExport(inventory: inventory, ids: picked, changelogID: 0, catalog: nil, reference: nil)

        let bsx = try await export.exported(as: .bsx)
        let fromBSX = try BrickLink.importInventory(bsx, format: .bsx, catalog: nil)
        #expect(fromBSX.lots.map(\.itemID) == ["3002", "3003"])

        let csv = try await export.exported(as: .commaSeparatedText)
        let fromCSV = try BrickLink.importInventory(csv, format: .delimitedText, catalog: nil)
        #expect(fromCSV.lots.map(\.quantity) == [2, 3])
    }
}
