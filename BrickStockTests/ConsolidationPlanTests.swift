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

    @Test func sourcesInMostLocationsFirstThenSmallestQuantity() {
        // Group 1 keeps A (20): B (5) is in two drawers. Group 2 keeps C (30): D (9) and E (2) are in one each.
        let lots = [lot("A", 20), lot("B, F", 5), lot("C", 30), lot("D", 9), lot("E", 2)]
        let ids = lots.map(\.id)
        let moves = ConsolidationPlan.moves(groups: [[ids[0], ids[1]], [ids[2], ids[3], ids[4]]], lots: lots,
                                            keeping: .highestQuantity, separator: ", ")
        #expect(moves.map(\.quantity) == [5, 2, 9])
        #expect(moves.map(\.sourceLocation) == ["B, F", "E", "D"])
        #expect(moves.map(\.destinationLocation) == ["A", "C", "C"])
    }

    @Test func routesGroupSameSourceAndDestination() {
        // Two groups both move from D into C; the A → B trip sits between them in the sorted order.
        let lots = [lot("C", 30), lot("D", 1), lot("B", 20), lot("A", 2), lot("C", 40), lot("D", 3)]
        let ids = lots.map(\.id)
        let moves = ConsolidationPlan.moves(groups: [[ids[0], ids[1]], [ids[2], ids[3]], [ids[4], ids[5]]], lots: lots,
                                            keeping: .highestQuantity, separator: ", ")
        #expect(moves.map(\.quantity) == [1, 2, 3])
        let routes = ConsolidationPlan.routes(moves)
        #expect(routes.map(\.sourceLocation) == ["D", "A"])
        #expect(routes.map { $0.moves.map(\.quantity) } == [[1, 3], [2]])
    }
}
