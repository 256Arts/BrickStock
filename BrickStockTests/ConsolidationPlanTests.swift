import BrickStoreKit
import Testing
@testable import BrickStock

@MainActor
struct ConsolidationPlanTests {
    private func lot(_ remarks: String, _ quantity: Int, _ condition: BrickLink.Condition = .used,
                     comments: String = "") -> BrickLink.Lot {
        var lot = BrickLink.Lot()
        lot.remarks = remarks
        lot.quantity = quantity
        lot.condition = condition
        lot.comments = comments
        return lot
    }

    @Test func freeMergesNeedSameLocationsAndComments() {
        let lots = [lot("A, B", 1), lot("B, A", 2), lot("A", 3), lot("A, B", 4, comments: "x"), lot("A, B", 5)]
        let ids = lots.map(\.id)
        let free = ConsolidationPlan.freeMerges(groups: [ids], lots: lots, separator: ", ")
        #expect(free == [[ids[0], ids[1], ids[4]]])
    }

    @Test func movesOutOfOppositeConditionDrawerFirst() {
        // Drawer U is all used except one new lot; drawer N is all new. The new lot in U moves to N, even though
        // it's the bigger one.
        let lots = [lot("U", 50, .new), lot("U", 1), lot("U", 1), lot("N", 2, .new), lot("N", 1, .new)]
        let ids = lots.map(\.id)
        let moves = ConsolidationPlan.moves(groups: [[ids[0], ids[3]]], lots: lots, separator: ", ")
        #expect(moves.map(\.source) == [ids[0]])
        #expect(moves.map(\.destinationLocation) == ["N"])
    }

    @Test func evensOutLotCountsBeforeQuantity() {
        // Same condition everywhere: the lot in the fuller drawer B moves, though it has more parts.
        let lots = [lot("A", 1), lot("B", 9), lot("B", 1), lot("B", 1)]
        let ids = lots.map(\.id)
        let moves = ConsolidationPlan.moves(groups: [[ids[0], ids[1]]], lots: lots, separator: ", ")
        #expect(moves.map(\.source) == [ids[1]])
        #expect(moves.map(\.destinationLocation) == ["A"])
    }

    @Test func routesChainThroughDrawers() {
        let a = lot("A", 1), h = lot("H", 1), h2 = lot("H", 1), t = lot("T", 1), x = lot("X", 1), y = lot("Y", 1)
        func move(_ s: BrickLink.Lot, _ d: BrickLink.Lot) -> ConsolidationMove {
            ConsolidationMove(source: s.id, destination: d.id, quantity: 1, sourceLocation: s.remarks,
                              destinationLocation: d.remarks, sourceLocationCount: 1)
        }
        // Planned H → T, X → Y, A → H: walking, A → H should lead straight into H → T.
        let routes = ConsolidationPlan.routes([move(h2, t), move(x, y), move(a, h)])
        #expect(routes.map { "\($0.sourceLocation)\($0.destinationLocation)" } == ["AH", "HT", "XY"])
    }
}
