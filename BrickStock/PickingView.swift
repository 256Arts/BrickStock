import BrickStoreKit
import SwiftUI

/// Picking an order, presented over its page: lots in walking order (by storage location, then item),
/// each row one big tap target that checks the lot off. Progress is per order and synced through
/// iCloud (`PickProgress`), so closing the sheet — or switching devices — never loses picks.
struct PickingView: View {
    let order: BrickLink.Order
    /// In the order's own order: a lot's position is its key in `PickProgress`.
    let lots: [BrickLink.Lot]
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.pickingHidesPicked) private var hidesPicked = false

    private var progress: PickProgress { workspace.pickProgress }

    var body: some View {
        let picked = progress.picked(in: order.id)
        let isComplete = progress.isComplete(order.id)
        NavigationStack {
            List {
                ForEach(PickList.locations(of: lots), id: \.location) { group in
                    let shown = hidesPicked ? group.positions.filter { !picked.contains($0) } : group.positions
                    if !shown.isEmpty {
                        Section {
                            ForEach(shown, id: \.self) { row($0, isPicked: picked.contains($0)) }
                        } header: {
                            header(group, picked: picked)
                        }
                    }
                }
            }
            .overlay {
                if hidesPicked, isComplete {
                    ContentUnavailableView("All Lots Picked", systemImage: "checkmark.circle",
                                           description: Text("Order \(order.id) is ready to ship."))
                }
            }
            .animation(.default, value: hidesPicked ? picked : [])
            .sensoryFeedback(.selection, trigger: picked)
            .sensoryFeedback(.success, trigger: isComplete) { _, complete in complete }
            .safeAreaBar(edge: .bottom) { progressBar(picked: picked, isComplete: isComplete) }
            .navigationTitle(Text("Pick Order \(order.id)"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
                ToolbarItem(placement: .automatic) {
                    Menu("More", systemImage: "ellipsis") {
                        Toggle("Hide Picked", systemImage: "eye.slash", isOn: $hidesPicked)
                        Button("Reset Picks", systemImage: "arrow.counterclockwise", role: .destructive) { progress.reset(order.id) }
                            .disabled(picked.isEmpty)
                    }
                }
            }
        }
        .presentationSizing(.page)
    }

    private func header(_ group: PickList.Location, picked: Set<Int>) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label {
                if group.location.isEmpty { Text("No Location") } else { Text(group.location) }
            } icon: {
                Image(systemName: "shippingbox")
            }
            .font(.headline)
            .foregroundStyle(.primary)
            Spacer()
            Text("\(group.positions.count(where: picked.contains))/\(group.positions.count)").monospacedDigit()
        }
    }

    private func row(_ position: Int, isPicked: Bool) -> some View {
        Button { progress.toggle(position, in: order.id, lotCount: lots.count) } label: {
            PickLotRow(lot: lots[position], isPicked: isPicked)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pickLot.\(position)")
        .accessibilityValue(isPicked ? Text("Picked") : Text("Not Picked"))
    }

    private func progressBar(picked: Set<Int>, isComplete: Bool) -> some View {
        VStack(spacing: 6) {
            ProgressView(value: Double(picked.count), total: Double(max(lots.count, 1)))
                .tint(isComplete ? .green : nil)
            if isComplete {
                Label("All Lots Picked", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Text("\(picked.count) of ^[\(lots.count) lot](inflect: true) picked")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal)
    }
}

/// A lot to pick, sized for a glance from arm's length: check, picture, item and color, and the quantity.
private struct PickLotRow: View {
    let lot: BrickLink.Lot
    let isPicked: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                .font(.title)
                .foregroundStyle(isPicked ? Color.accentColor : .secondary)
                .contentTransition(.symbolEffect(.replace))
            LotPicture(item: lot.item, color: lot.color)
                .frame(width: 72, height: 60)
            VStack(alignment: .leading, spacing: 2) {
                Text(lot.itemName.isEmpty ? lot.itemID : lot.itemName)
                    .font(.headline)
                    .lineLimit(2)
                Text("\(lot.colorName) · \(Text(lot.condition.title))")
                    .lineLimit(1)
                Text(lot.itemID)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(lot.quantity, format: .number)
                .font(.largeTitle.monospacedDigit())
                .fontWeight(.bold)
                .strikethrough(isPicked)
        }
        .padding(.vertical, 6)
        .opacity(isPicked ? 0.45 : 1)
        .contentShape(.rect)
    }
}

/// An order's lots in picking order: by storage location (the lot's remarks), "No Location" last,
/// then by item ID. Shared by the picking sheet and the shared pick list.
enum PickList {
    typealias Location = (location: String, positions: [Int])

    static func locations(of lots: [BrickLink.Lot]) -> [Location] {
        let groups = Dictionary(grouping: lots.indices) { lots[$0].remarks.trimmingCharacters(in: .whitespacesAndNewlines) }
        let named = groups.keys.filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return (named + (groups[""] == nil ? [] : [""])).map { location in
            (location, (groups[location] ?? []).sorted { lots[$0].itemID.localizedStandardCompare(lots[$1].itemID) == .orderedAscending })
        }
    }

    static func text(for order: BrickLink.Order, lots: [BrickLink.Lot]) -> String {
        let lines = locations(of: lots).flatMap(\.positions).map { lots[$0] }.map { lot in
            let location = lot.remarks.isEmpty ? "" : "[\(lot.remarks)] "
            return "☐ \(location)\(lot.quantity) × \(lot.itemID) \(lot.itemName) — \(lot.colorName), \(lot.condition == .new ? String(localized: "New") : String(localized: "Used"))"
        }
        return ([order.title] + lines).joined(separator: "\n")
    }
}
