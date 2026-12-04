import BrickStoreKit
import Testing
@testable import BrickStock

@MainActor
struct ConsolidationPlanTests {
    private func lot(_ remarks: String, _ quantity: Int) -> BrickLink.Lot {
        var lot = BrickLink.Lot()
        lot.remarks = remarks
        lot.quantity = quantity
        return lot
    }

    @Test func manyLocationsFirstThenSmallestQuantity() {
        // Group 1: two drawers (move 5). Group 2: three drawers (moves 9 and 2). Each keeps its largest lot.
        let lots = [lot("A", 20), lot("B", 5), lot("C", 30), lot("D", 9), lot("E", 2)]
        let ids = lots.map(\.id)
        let moves = ConsolidationPlan.moves(groups: [[ids[0], ids[1]], [ids[2], ids[3], ids[4]]], lots: lots,
                                            keeping: .highestQuantity, separator: ", ")
        #expect(moves.map(\.quantity) == [2, 9, 5])
        #expect(moves.map(\.sourceLocation) == ["E", "D", "B"])
        #expect(moves.map(\.destinationLocation) == ["C", "C", "A"])
    }
}
