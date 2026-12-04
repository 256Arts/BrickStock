import BrickStoreKit
import Testing
@testable import BrickStock

@MainActor
struct PickListTests {
    private func lots(_ remarks: [String]) -> [BrickLink.Lot] {
        remarks.enumerated().map { index, remarks in
            var lot = BrickLink.Lot()
            lot.incomplete = BrickLink.Incomplete()
            lot.incomplete?.itemID = "\(index)"
            lot.remarks = remarks
            return lot
        }
    }

    @Test func multiLocationLotsJoinStopsOnTheRoute() {
        // 1 is in A01 (already a stop) or C01; 2 and 3 share D01, so it beats E01/F01; 4 has no location.
        let plan = PickList.plan(for: lots(["A01", "C01, A01", "D01, E01", "F01, D01", ""]), separator: ", ")
        #expect(plan.groups.map(\.location) == ["A01", "D01", ""])
        #expect(plan.groups.map(\.positions) == [[0, 1], [2, 3], [4]])
        #expect(plan.alsoIn == [1: ["C01"], 2: ["E01"], 3: ["F01"]])
    }

    @Test func separatorSetting() {
        let plan = PickList.plan(for: lots(["Box 1; Box 2", "Box 2"]), separator: "; ")
        #expect(plan.groups.map(\.location) == ["Box 2"])
        #expect(plan.alsoIn[0] == ["Box 1"])
    }
}
