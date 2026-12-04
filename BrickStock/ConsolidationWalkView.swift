import BrickStoreKit
import SwiftUI

/// One lot folded into another: the parts in `source` go into `destination`'s drawer.
struct ConsolidationMove: Identifiable, Hashable {
    /// A lot is the source of at most one move.
    var id: BrickLink.Lot.ID { source }
    let source: BrickLink.Lot.ID
    let destination: BrickLink.Lot.ID
    let quantity: Int
    let sourceLocation: String
    let destinationLocation: String
    /// Distinct locations among the lots of this move's group: more means more drawers emptied.
    let groupLocations: Int

    var isSameLocation: Bool { sourceLocation == destinationLocation }
}

enum ConsolidationPlan {
    /// The moves that consolidate `groups` (mergeable lots, from `Inventory.consolidationGroups`): each lot but the
    /// kept one moves into it. Groups reducing the most locations come first, then the smallest quantities.
    static func moves(groups: [[BrickLink.Lot.ID]], lots: [BrickLink.Lot], keeping choice: ConsolidateDestinationChoice,
                      separator: String) -> [ConsolidationMove] {
        let byID = Dictionary(lots.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        func place(_ id: BrickLink.Lot.ID) -> String { lots[byID[id]!].locations(separator: separator).joined(separator: ", ") }
        func quantity(_ id: BrickLink.Lot.ID) -> Int { lots[byID[id]!].quantity }

        var result: [ConsolidationMove] = []
        for group in groups {
            let kept: BrickLink.Lot.ID = switch choice {
            case .first: group.first!
            case .last: group.last!
            case .lowestIndex: group.min { byID[$0]! < byID[$1]! }!
            case .highestIndex: group.max { byID[$0]! < byID[$1]! }!
            case .highestQuantity: group.reduce(group[0]) { quantity($1) > quantity($0) ? $1 : $0 }
            }
            let locations = Set(group.map(place)).count
            for id in group where id != kept {
                result.append(ConsolidationMove(source: id, destination: kept, quantity: quantity(id), sourceLocation: place(id),
                                                destinationLocation: place(kept), groupLocations: locations))
            }
        }
        return result.sorted {
            if $0.groupLocations != $1.groupLocations { return $0.groupLocations > $1.groupLocations }
            return $0.quantity < $1.quantity
        }
    }
}

/// Consolidating while walking the shelves: every merge is a card with where the parts are and where they go.
/// Checking a card off says the parts were moved in real life; what's checked changes the inventory when the sheet closes.
struct ConsolidationWalkView: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.defaultTagSeparator
    @AppStorage("consolidationWalkHidesDone") private var hidesDone = false
    @State private var destination = ConsolidateDestinationChoice.highestQuantity
    @State private var keepsEmptyLots = false
    // Walking the shelves, the remarks (storage locations) follow the parts, so they're the destination's.
    @State private var modes = ConsolidateOptions.defaultModes(keepsLocations: false)
    @State private var moves: [ConsolidationMove] = []
    @State private var lots: [BrickLink.Lot.ID: BrickLink.Lot] = [:]
    @State private var done: Set<BrickLink.Lot.ID> = []
    @State private var showsOptions = false

    private let columns = [GridItem(.adaptive(minimum: 340, maximum: 600), spacing: 12, alignment: .top)]

    var body: some View {
        let shown = hidesDone ? moves.filter { !done.contains($0.id) } : moves
        let isComplete = !moves.isEmpty && done.count >= moves.count
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(shown) { move in card(move) }
                }
                .padding(.horizontal)
            }
            .overlay {
                if moves.isEmpty {
                    ContentUnavailableView("Nothing to Consolidate", systemImage: "arrow.triangle.merge",
                                           description: Text("No lots here share an item, color and condition."))
                } else if hidesDone, isComplete {
                    ContentUnavailableView("All Lots Consolidated", systemImage: "checkmark.circle")
                }
            }
            .animation(.default, value: hidesDone ? done : [])
            .sensoryFeedback(.selection, trigger: done)
            .sensoryFeedback(.success, trigger: isComplete) { _, complete in complete }
            .safeAreaBar(edge: .bottom) { progressBar(isComplete: isComplete) }
            .navigationTitle(Text("Consolidate As I Go"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
                ToolbarItem(placement: .automatic) {
                    Button("Options", systemImage: "slider.horizontal.3") { showsOptions = true }
                        .popover(isPresented: $showsOptions) { optionsForm }
                }
                ToolbarItem(placement: .automatic) {
                    Toggle("Hide Done", systemImage: "eye.slash", isOn: $hidesDone)
                }
            }
        }
        .presentationSizing(.page)
        .onChange(of: destination, initial: true) { plan() }
        // Closing at any point — Done, swipe, Escape — keeps what's checked.
        .onDisappear { applyDone() }
    }

    private var optionsForm: some View {
        Form {
            ConsolidateOptions(destination: $destination, keepsEmptyLots: $keepsEmptyLots, modes: $modes,
                               locksDestination: !done.isEmpty)
        }
        .formStyle(.grouped)
        .frame(minWidth: 320, idealWidth: 380, minHeight: 360)
        .presentationDetents([.medium, .large])
    }

    private func plan() {
        let inventory = model.document.inventory
        let groups = inventory.consolidationGroups(model.ordered(request.lots))
        lots = Dictionary(inventory.lots.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        moves = ConsolidationPlan.moves(groups: groups, lots: inventory.lots, keeping: destination, separator: separator)
    }

    /// Merges every checked card into its destination as one undo step.
    private func applyDone() {
        let finished = moves.filter { done.contains($0.id) }
        guard !finished.isEmpty else { return }
        var modes = modes
        modes.separator = separator
        let keepsEmptyLots = keepsEmptyLots
        model.document.modify(String(localized: "Consolidate Lots")) { inventory in
            for move in finished {
                _ = try? inventory.apply(.consolidate([move.source, move.destination], into: .chosen([move.destination]),
                                                      modes: modes, keepEmptyLots: keepsEmptyLots))
            }
        }
    }

    // MARK: Cards

    private func card(_ move: ConsolidationMove) -> some View {
        let lot = lots[move.source]
        let isDone = done.contains(move.id)
        return HStack(spacing: 12) {
            LotPicture(item: lot?.item, color: lot?.color)
                .frame(width: 84, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text((lot?.itemName.isEmpty ?? true) ? (lot?.itemID ?? "") : lot?.itemName ?? "")
                    .font(.headline)
                    .lineLimit(2)
                Text(lot?.colorName ?? "")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                route(move)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 4) {
                Text("×\(move.quantity)")
                    .font(.title2.monospacedDigit().weight(.bold))
                Button {
                    if isDone { done.remove(move.id) } else { done.insert(move.id) }
                } label: {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.title)
                }
                .buttonStyle(.plain)
                .foregroundStyle(isDone ? Color.accentColor : .secondary)
                .accessibilityLabel(Text("Moved"))
                .accessibilityValue(isDone ? Text("Moved") : Text("Not Moved"))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
        .opacity(isDone ? 0.5 : 1)
        .animation(.default, value: isDone)
        .contentShape(.rect)
        .onTapGesture { if isDone { done.remove(move.id) } else { done.insert(move.id) } }
        .accessibilityIdentifier("consolidateMove.\(move.id)")
    }

    private func route(_ move: ConsolidationMove) -> some View {
        HStack(spacing: 6) {
            locationLabel(move.sourceLocation)
            Image(systemName: move.isSameLocation ? "equal" : "arrow.right")
                .foregroundStyle(.secondary)
            locationLabel(move.destinationLocation)
        }
        .font(.callout.weight(.medium))
    }

    private func locationLabel(_ location: String) -> some View {
        Label {
            if location.isEmpty { Text("No Location").foregroundStyle(.secondary) } else { Text(location) }
        } icon: {
            Image(systemName: "shippingbox")
        }
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
    }

    private func progressBar(isComplete: Bool) -> some View {
        VStack(spacing: 6) {
            ProgressView(value: Double(done.count), total: Double(max(moves.count, 1)))
                .tint(isComplete ? .green : nil)
            HStack {
                if isComplete {
                    Label("All Lots Consolidated", systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.green)
                } else {
                    Text("\(done.count) of ^[\(moves.count) move](inflect: true) done")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if !done.isEmpty {
                    Button("Reset", systemImage: "arrow.counterclockwise", role: .destructive) { done = [] }
                        .labelStyle(.iconOnly)
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal)
    }
}
