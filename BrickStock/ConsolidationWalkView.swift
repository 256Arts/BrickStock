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
    /// How many locations the source lot's remarks name.
    let sourceLocationCount: Int

    var isSameLocation: Bool { sourceLocation == destinationLocation }
}

/// The moves sharing a source and destination location: one trip between two drawers.
struct ConsolidationRoute: Identifiable, Hashable {
    var id: String { "\(sourceLocation)\u{1F}\(destinationLocation)" }
    let sourceLocation: String
    let destinationLocation: String
    var moves: [ConsolidationMove]

    var isSameLocation: Bool { sourceLocation == destinationLocation }
}

enum ConsolidationPlan {
    /// Lots that merge with no physical work: same comments and same locations (the merge only adds quantities).
    /// Done first, since the lots left over decide which moves are needed.
    static func freeMerges(groups: [[BrickLink.Lot.ID]], lots: [BrickLink.Lot], separator: String) -> [[BrickLink.Lot.ID]] {
        let byID = Dictionary(lots.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func key(_ lot: BrickLink.Lot) -> String {
            let remarks = BrickLink.Lot.tags(in: lot.remarks, separator: separator).sorted()
            let comments = BrickLink.Lot.tags(in: lot.comments, separator: separator).sorted()
            return (remarks + ["\u{1F}"] + comments).joined(separator: "\u{1E}")
        }
        var result: [[BrickLink.Lot.ID]] = []
        for group in groups {
            var buckets: [String: [BrickLink.Lot.ID]] = [:]
            var order: [String] = []
            for id in group {
                guard let lot = byID[id] else { continue }
                let k = key(lot)
                if buckets[k] == nil { order.append(k) }
                buckets[k, default: []].append(id)
            }
            result += order.compactMap { buckets[$0] }.filter { $0.count > 1 }
        }
        return result
    }

    /// The moves that consolidate `groups` (mergeable lots, from `Inventory.consolidationGroups`): every lot but one
    /// per group moves into it. Moving out of a drawer that's mostly the other condition comes first, then out of the
    /// fullest drawers (so lot counts even out), then the smallest quantities. The lot kept is the one that would
    /// have been moved last.
    static func moves(groups: [[BrickLink.Lot.ID]], lots: [BrickLink.Lot], separator: String) -> [ConsolidationMove] {
        let byID = Dictionary(lots.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        func lot(_ id: BrickLink.Lot.ID) -> BrickLink.Lot { lots[byID[id]!] }
        func locations(_ id: BrickLink.Lot.ID) -> [String] { lot(id).locations(separator: separator) }
        func place(_ id: BrickLink.Lot.ID) -> String { locations(id).joined(separator: ", ") }
        /// Where a lot counts toward a drawer's lot count ("" = no location).
        func drawers(_ id: BrickLink.Lot.ID) -> [String] { let l = locations(id); return l.isEmpty ? [""] : l }

        var counts: [String: (new: Int, used: Int)] = [:]
        for l in lots {
            for d in drawers(l.id) {
                if l.condition == .new { counts[d, default: (0, 0)].new += 1 } else { counts[d, default: (0, 0)].used += 1 }
            }
        }
        /// Percent of the other lots in the lot's drawers that are the opposite condition.
        func opposite(_ id: BrickLink.Lot.ID) -> Int {
            let isNew = lot(id).condition == .new
            let shares = drawers(id).map { d -> Double in
                let c = counts[d] ?? (0, 0)
                let others = c.new + c.used - 1
                guard others > 0 else { return 0 }
                return Double(isNew ? c.used : c.new) / Double(others)
            }
            return Int((shares.reduce(0, +) / Double(shares.count) * 100).rounded())
        }
        func crowding(_ id: BrickLink.Lot.ID) -> Int {
            drawers(id).map { d in counts[d].map { $0.new + $0.used } ?? 0 }.max() ?? 0
        }
        /// Whether `a` should be moved out before `b`.
        func movesBefore(_ a: BrickLink.Lot.ID, _ b: BrickLink.Lot.ID) -> Bool {
            let (oa, ob) = (opposite(a), opposite(b))
            if oa != ob { return oa > ob }
            let (ca, cb) = (crowding(a), crowding(b))
            if ca != cb { return ca > cb }
            if lot(a).quantity != lot(b).quantity { return lot(a).quantity < lot(b).quantity }
            return byID[a]! < byID[b]!
        }
        func sources(_ group: [BrickLink.Lot.ID]) -> [BrickLink.Lot.ID] {
            // All but the one that would move last, most urgent first.
            Array(group.sorted(by: movesBefore).dropLast())
        }

        // Most urgent groups first, judged on the starting counts; then each is decided on the counts as they stand.
        var pending = groups.filter { $0.count > 1 && $0.allSatisfy { byID[$0] != nil } }
        let urgency = Dictionary(pending.enumerated().map { ($0, sources($1)[0]) }, uniquingKeysWith: { a, _ in a })
        let indexed = pending.indices.sorted { movesBefore(urgency[$0]!, urgency[$1]!) }
        pending = indexed.map { pending[$0] }

        var result: [ConsolidationMove] = []
        for group in pending {
            let moving = sources(group)
            let kept = group.first { !moving.contains($0) }!
            for id in moving {
                result.append(ConsolidationMove(source: id, destination: kept, quantity: lot(id).quantity, sourceLocation: place(id),
                                                destinationLocation: place(kept), sourceLocationCount: locations(id).count))
            }
            for id in moving {
                for d in drawers(id) {
                    if lot(id).condition == .new { counts[d]?.new -= 1 } else { counts[d]?.used -= 1 }
                }
            }
        }
        return result
    }

    /// `moves` grouped by source and destination location, then chained: a trip into drawer H is followed by the
    /// trip out of H, so what's picked up at one stop goes straight to the next.
    static func routes(_ moves: [ConsolidationMove]) -> [ConsolidationRoute] {
        var grouped: [ConsolidationRoute] = []
        var index: [String: Int] = [:]
        for move in moves {
            let route = ConsolidationRoute(sourceLocation: move.sourceLocation, destinationLocation: move.destinationLocation,
                                           moves: [])
            let i = index[route.id] ?? {
                grouped.append(route)
                index[route.id] = grouped.count - 1
                return grouped.count - 1
            }()
            grouped[i].moves.append(move)
        }
        var result: [ConsolidationRoute] = []
        var current: String?
        while !grouped.isEmpty {
            let next = current.flatMap { here in grouped.firstIndex { $0.sourceLocation == here && !$0.isSameLocation } }
                ?? chainStart(of: 0, in: grouped)
            let route = grouped.remove(at: next)
            result.append(route)
            current = route.isSameLocation ? nil : route.destinationLocation
        }
        return result
    }

    /// The most urgent remaining route, walked back to the start of its chain (the trip that leads into it, and so on).
    private static func chainStart(of start: Int, in routes: [ConsolidationRoute]) -> Int {
        var i = start
        var seen: Set<Int> = [i]
        while !routes[i].isSameLocation,
              let previous = routes.firstIndex(where: { !$0.isSameLocation && $0.destinationLocation == routes[i].sourceLocation }),
              seen.insert(previous).inserted {
            i = previous
        }
        return i
    }
}

/// Consolidating while walking the shelves: every merge is a card with where the parts are and where they go.
/// Checking a card off says the parts were moved in real life; what's checked changes the inventory when the sheet closes.
/// Lots already in the same drawer with the same comments are merged as soon as it opens: that takes no walking, and
/// the lots left decide the moves.
struct ConsolidationWalkView: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.tagSeparator
    @AppStorage(AppSettings.pricingStrategy) private var strategy = BrickLink.PricingStrategy()
    @AppStorage("consolidationWalkHidesDone") private var hidesDone = false
    @State private var keepsEmptyLots = false
    // Walking the shelves, the remarks (storage locations) follow the parts, so they're the destination's.
    @State private var modes = ConsolidateOptions.defaultModes(keepsLocations: false)
    @State private var moves: [ConsolidationMove] = []
    @State private var lots: [BrickLink.Lot.ID: BrickLink.Lot] = [:]
    @State private var done: Set<BrickLink.Lot.ID> = []
    /// Parts of a move's source that weren't in the drawer: removed from the inventory instead of moved.
    @State private var missing: [BrickLink.Lot.ID: Int] = [:]
    @State private var missingEntry: ConsolidationMove?
    @State private var missingText = ""
    @State private var freeMerged = 0
    @State private var showsOptions = false

    private let columns = [GridItem(.adaptive(minimum: 340, maximum: 600), spacing: 12, alignment: .top)]

    var body: some View {
        let shown = hidesDone ? moves.filter { !done.contains($0.id) } : moves
        let isComplete = !moves.isEmpty && done.count >= moves.count
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(ConsolidationPlan.routes(shown)) { route in
                        Section {
                            ForEach(route.moves) { move in card(move) }
                        } header: {
                            routeHeader(route)
                        }
                    }
                }
                .padding(.horizontal)
            }
            .overlay {
                if moves.isEmpty, freeMerged > 0 {
                    ContentUnavailableView("All Lots Consolidated", systemImage: "checkmark.circle",
                                           description: Text("^[\(freeMerged) lot](inflect: true) already in the same place were merged. Nothing needs moving."))
                } else if moves.isEmpty {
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
        .onAppear {
            mergeFree()
            plan()
        }
        .alert("Missing Parts", isPresented: Binding { missingEntry != nil } set: { if !$0 { missingEntry = nil } },
               presenting: missingEntry) { move in
            TextField("Missing", text: $missingText)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Button("Cancel", role: .cancel) {}
            Button("Remove from Inventory", role: .destructive) {
                if let count = Int(missingText.trimmingCharacters(in: .whitespaces)), count > 0 {
                    setMissing(min(count, move.quantity), for: move)
                }
            }
        } message: { move in
            Text("How many of the \(move.quantity) aren’t there? They’re removed from the inventory instead of moved.")
        }
        // Closing at any point — Done, swipe, Escape — keeps what's checked.
        .onDisappear { applyDone() }
    }

    private var optionsForm: some View {
        Form {
            ConsolidateOptions(destination: .constant(.highestQuantity), keepsEmptyLots: $keepsEmptyLots, modes: $modes,
                               choosesDestination: false)
        }
        .formStyle(.grouped)
        .frame(minWidth: 320, idealWidth: 380, minHeight: 360)
        .presentationDetents([.medium, .large])
    }

    private func plan() {
        let inventory = model.document.inventory
        let groups = inventory.consolidationGroups(model.ordered(request.lots))
        lots = Dictionary(inventory.lots.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        moves = ConsolidationPlan.moves(groups: groups, lots: inventory.lots, separator: separator)
    }

    /// Merges the lots that are already together (`ConsolidationPlan.freeMerges`) as one undo step.
    private func mergeFree() {
        let inventory = model.document.inventory
        let groups = ConsolidationPlan.freeMerges(groups: inventory.consolidationGroups(model.ordered(request.lots)),
                                                  lots: inventory.lots, separator: separator)
        guard !groups.isEmpty else { return }
        var modes = ConsolidateOptions.defaultModes(keepsLocations: true)
        modes.tagSeparator = separator
        modes.rounding = strategy.rounding
        modes.currencyCode = model.document.inventory.currencyCode
        model.document.modify(String(localized: "Consolidate Lots")) { inventory in
            for group in groups {
                _ = try? inventory.apply(.consolidate(lots: group, into: .largestQuantity, policy: modes))
            }
        }
        freeMerged = groups.reduce(0) { $0 + $1.count - 1 }
    }

    private func setMissing(_ count: Int, for move: ConsolidationMove) {
        missing[move.id] = count > 0 ? count : nil
        if count > 0 { done.insert(move.id) }
    }

    /// Merges every checked card into its destination as one undo step.
    private func applyDone() {
        let finished = moves.filter { done.contains($0.id) }
        guard !finished.isEmpty else { return }
        var modes = modes
        modes.tagSeparator = separator
        modes.rounding = strategy.rounding
        modes.currencyCode = model.document.inventory.currencyCode
        let keepsEmptyLots = keepsEmptyLots
        let missing = missing
        model.document.modify(String(localized: "Consolidate Lots")) { inventory in
            for move in finished {
                let lost = missing[move.source] ?? 0
                if lost > 0, let i = inventory.lots.firstIndex(where: { $0.id == move.source }) {
                    if lost >= inventory.lots[i].quantity {
                        inventory.lots.remove(at: i)
                        continue
                    }
                    inventory.lots[i].quantity -= lost
                }
                _ = try? inventory.apply(.consolidate(lots: [move.source, move.destination], into: .picked(lots: [move.destination]),
                                                      policy: modes, keepEmptyLots: keepsEmptyLots))
            }
        }
    }

    // MARK: Cards

    private func card(_ move: ConsolidationMove) -> some View {
        let lot = lots[move.source]
        let isDone = done.contains(move.id)
        let lost = missing[move.id] ?? 0
        return HStack(spacing: 12) {
            LotPicture(item: lot?.item, color: lot?.color)
                .frame(width: 84, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text((lot?.itemName.isEmpty ?? true) ? (lot?.itemID ?? "") : lot?.itemName ?? "")
                    .font(.headline)
                    .lineLimit(2)
                Text("\(Text(lot?.condition.title ?? "")) · \(lot?.colorName ?? "")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if lost > 0 {
                    Label("\(lost) missing", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 4) {
                Text("×\(move.quantity - lost)")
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
        .contextMenu {
            if lost > 0 {
                Button("Not Missing", systemImage: "arrow.uturn.backward") { setMissing(0, for: move) }
            }
            if move.quantity > 1 {
                Button("Missing Parts…", systemImage: "questionmark.square.dashed") {
                    missingText = String(lost > 0 ? lost : move.quantity)
                    missingEntry = move
                }
            } else if lost == 0 {
                Button("Missing", systemImage: "questionmark.square.dashed") { setMissing(1, for: move) }
            }
        }
        .accessibilityIdentifier("consolidateMove.\(move.id)")
    }

    private func routeHeader(_ route: ConsolidationRoute) -> some View {
        HStack(spacing: 6) {
            locationLabel(route.sourceLocation)
            Image(systemName: route.isSameLocation ? "equal" : "arrow.right")
                .foregroundStyle(.secondary)
            locationLabel(route.destinationLocation)
        }
        .font(.headline)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func locationLabel(_ location: String) -> some View {
        Label {
            if location.isEmpty { Text("No Location").foregroundStyle(.secondary) } else { Text(location) }
        } icon: {
            Image(systemName: "tray")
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
                if freeMerged > 0 {
                    Text("· ^[\(freeMerged) lot](inflect: true) already together merged")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if !done.isEmpty {
                    Button("Reset", systemImage: "arrow.counterclockwise", role: .destructive) { done = []; missing = [:] }
                        .labelStyle(.iconOnly)
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal)
    }
}
