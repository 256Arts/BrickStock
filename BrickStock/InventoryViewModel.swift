import BrickStoreKit
import SwiftUI

typealias LotRow = BrickLink.Inventory.Row
typealias LotField = BrickLink.LotField

/// A committed filter term in the search field.
struct FilterToken: Identifiable, Hashable, Sendable {
    let id = UUID()
    var filter: BrickLink.Filter
    /// A storage location (`Lot.locations`) the lot must be in, instead of a text `filter` (which is then unused).
    var location: String?

    nonisolated init(filter: BrickLink.Filter) {
        self.filter = filter
    }

    nonisolated init(location: String) {
        filter = BrickLink.Filter(field: .remarks, value: location)
        self.location = location
    }

    var label: String {
        if let location { return location.isEmpty ? String(localized: "No Location") : String(localized: "Location is \(location)") }
        return filter.label
    }

    /// A location as a title or menu item: "" is No Location.
    nonisolated static func locationName(_ location: String) -> String {
        location.isEmpty ? String(localized: "No Location") : location
    }
}

extension BrickLink.Lot {
    /// Whether the lot is in `location` (one of its `locations`); "" matches lots without any (empty remarks).
    nonisolated func isIn(location: String) -> Bool {
        let locations = self.locations
        return location.isEmpty ? locations.isEmpty : locations.contains(location)
    }

    /// Renames a location in the remarks; renaming into one the lot already has merges the two. Returns whether the lot had it.
    @discardableResult
    nonisolated mutating func renameLocationMerging(_ location: String, to newName: String) -> Bool {
        if !newName.isEmpty, locations.contains(location), locations.contains(where: { $0.caseInsensitiveCompare(newName) == .orderedSame }) {
            remarks = Self.removeTag(location, from: remarks)
            return true
        }
        return renameLocation(location, to: newName)
    }

    /// Moves the lot out of `source`, or out of every location when it's `nil`, into `destination` ("" = none).
    @discardableResult
    nonisolated mutating func moveLocationClearing(from source: String?, to destination: String) -> Bool {
        let before = remarks
        if source == nil { remarks = "" }
        moveLocation(from: source, to: destination)
        return remarks != before
    }
}

/// View state of one shown inventory: filter, sort order, selection and the visible rows, cached
/// and recomputed only when the inventory or those inputs change. Edits go through the document.
@MainActor @Observable
final class InventoryViewModel {
    let document: InventoryDocument
    /// The storage location this view is fixed to ("" = No Location; Locations' detail). Not a removable token,
    /// and not counted as filtering.
    let location: String?

    var tokens: [FilterToken] = [] { didSet { if tokens != oldValue { refilter() } } }
    var searchText = "" { didSet { if searchText != oldValue { refilter() } } }
    /// The scope bar: All, Changed, Needs Attention or Excluded. Every inventory opens on All.
    var scope = BrickLink.LotScope.all { didSet { if scope != oldValue { refilter() } } }
    /// Lots in each scope among those matching the search (the scope bar's counts).
    private(set) var scopeCounts = BrickLink.LotScope.Counts()
    /// Only the lots a BrickLink update changed, or those with merge conflicts ("Show" in the status bar).
    var subset: LotSubset? { didSet { if subset != oldValue { refilter() } } }
    /// The last refresh from BrickLink (BrickLink inventories).
    var refreshStatus = RefreshStatus()
    var sortOrder: [BrickLink.LotComparator] = [] { didSet { if sortOrder != oldValue { resort(resorting: true) } } }
    var selection: Set<BrickLink.Lot.ID> = []
    /// The lot shown in the lot editor sheet.
    var editing: EditTarget?
    /// Add Items, or Change Item/Color of lots (the catalog browser sheet).
    var catalogTask: CatalogTask?
    /// A bulk edit's options popover.
    var editTool: EditToolRequest?
    /// The "As I Go" consolidation walk sheet.
    var consolidationWalk: EditToolRequest?
    /// What the open edit popover would do: the table shows its proposed values in place until it closes.
    var proposal: BrickLink.InventoryEdit.Preview? { didSet { if proposal != oldValue { updateShownRows() } } }
    /// The Print / Export PDF sheet.
    var isPrinting = false
    /// The Create Listing sheet.
    var listingRequest: ListingRequest?
    /// Pick mode: lots lead with their picked count and check button, and clicking one doesn't select it
    /// (`LotPicking`). Orders start in it from their page's Pick button.
    var isPicking = false
    /// The filter bar's Fill menu (pick mode and Build/Purchase inventories); nil shows every lot.
    var fill: Fill?

    /// How full a lot is: units picked (pick mode) or had, against its quantity. Filled includes overfilled.
    enum Fill: String, CaseIterable, Identifiable {
        case filled, overfilled, unfilled
        var id: Self { self }

        var title: LocalizedStringKey {
            switch self {
            case .filled: "Filled"
            case .overfilled: "Overfilled"
            case .unfilled: "Missing"
            }
        }

        func matches(count: Int, quantity: Int) -> Bool {
            switch self {
            case .filled: count >= quantity
            case .overfilled: count > quantity
            case .unfilled: count < quantity
            }
        }
    }

    /// Whether the Fill menu applies: pick mode, or an inventory tracking Have.
    var hasFill: Bool {
        isPicking || document.purpose == .build || document.purpose == .purchase
    }

    /// Filled units of the row's lot: picked in pick mode, else `Lot.have`.
    func filledCount(of row: LotRow, in progress: PickProgress) -> Int {
        guard isPicking else { return max(row.lot.have, 0) }
        let have = pickCountsHave ? max(row.lot.have, 0) : 0
        return max(progress.count(at: row.index, quantity: row.lot.quantity, in: pickID), have)
    }

    /// Filtered and sorted rows.
    private(set) var rows: [LotRow] = [] { didSet { updateShownRows() } }
    /// `rows` as the table shows them: with the proposal's values, if there is one.
    private(set) var shownRows: [LotRow] = []
    /// The current rows of lots the proposal changes ("was" values for the highlighted cells).
    @ObservationIgnored private(set) var proposalOriginals: [BrickLink.Lot.ID: LotRow] = [:]
    /// Statistics of `rows`.
    private(set) var statistics = BrickLink.Inventory.Statistics([])
    /// Have/need progress of `rows` (Build and Purchase inventories).
    private(set) var haveProgress = BrickLink.HaveProgress(lots: [])
    /// Decimals shown for every price: 3 if any lot price or tier price has a sub-cent part, else 2.
    private(set) var priceFractionDigits = 2
    /// The last edit that couldn't be done (shown in an alert).
    var editError: String?

    @ObservationIgnored private var filteredRows: [LotRow] = []
    @ObservationIgnored private var revision = -1
    @ObservationIgnored private var filterTask: Task<Void, Never>?
    @ObservationIgnored private var statisticsTask: Task<Void, Never>?
    /// Tokens suggested for the text being typed (computed with the filter run, off the main actor).
    private(set) var suggestions: [FilterToken] = []

    enum LotSubset: Hashable {
        case changedOnBrickLink(Set<BrickLink.Lot.ID>)
        case conflicts
        /// Lots that have fewer items than they need (Build).
        case missing
        /// The lots an open bulk edit modifies ("Show" in the status bar).
        case modifying(Set<BrickLink.Lot.ID>)
    }

    struct RefreshStatus {
        var isRefreshing = false
        var error: String?
        /// What the last store update merged (until the next refresh).
        var report: BrickLink.Inventory.StoreSyncReport?
        /// Where the last refresh saved the edits of a read-only copy before replacing it.
        var savedEdits: InventoryID?
    }

    struct EditTarget: Identifiable, Hashable {
        let id: BrickLink.Lot.ID
    }

    init(document: InventoryDocument, location: String? = nil) {
        self.document = document
        self.location = location
    }

    var isFiltered: Bool { !filters.isEmpty || !locations.isEmpty || scope != .all || subset != nil }

    /// Token filters, then the text being typed (joined with "and"). Parsed once per change.
    private(set) var filters: [BrickLink.Filter] = []

    /// The locations chosen as tokens or typed as `location:A01` (or `location:"Box 1"`; `location:""` = No Location):
    /// a lot must be in all of them.
    var locations: [String] { tokens.compactMap(\.location) + Self.typedLocations(in: searchText).locations }

    /// The search text without its `location:` terms, and their values.
    nonisolated static func typedLocations(in text: String) -> (rest: String, locations: [String]) {
        var locations: [String] = []
        let rest = text.replacing(/(?i)\blocation:(?:"([^"]*)"|(\S+))/) { match in
            // Quoted may be empty: No Location.
            if let quoted = match.output.1 { locations.append(String(quoted)) } else if let value = match.output.2 {
                locations.append(String(value))
            }
            return ""
        }
        return (rest, locations)
    }

    private func makeFilters() -> [BrickLink.Filter] {
        var filters = tokens.filter { $0.location == nil }.map(\.filter)
        let typed = BrickLink.Filter.parse(Self.typedLocations(in: searchText).rest)
        filters += typed
        return filters
    }

    // MARK: Rows

    /// Call when the document's revision changes.
    func documentDidChange() {
        guard document.revision != revision else { return }
        revision = document.revision
        priceFractionDigits = Self.priceFractionDigits(document.inventory.lots)
        // Changed is for stores only; a new purpose may not have the current scope.
        if !BrickLink.LotScope.scopes(for: document.purpose).contains(scope) { scope = .all }
        refilter(animated: true)
        // Drop selected lots that were deleted (or undone away).
        let ids = Set(document.inventory.lots.map(\.id))
        if !selection.isSubset(of: ids) { selection.formIntersection(ids) }
        if let editing, !ids.contains(editing.id) { self.editing = nil }
    }

    private static func priceFractionDigits(_ lots: [BrickLink.Lot]) -> Int {
        func hasSubCent(_ value: Double) -> Bool {
            let cents = value * 100
            return abs(cents - cents.rounded()) > 0.01
        }
        let subCent = lots.contains { lot in
            hasSubCent(lot.price) || lot.tierPrices.contains { hasSubCent($0.price) }
        }
        return subCent ? 3 : 2
    }

    /// Currency amounts at the inventory's fixed precision, without a currency symbol (it's in the column header).
    var priceFormat: FloatingPointFormatStyle<Double> { .number.precision(.fractionLength(priceFractionDigits)) }

    /// Currency amounts with symbol (list, status bar) at the inventory's fixed precision.
    var currencyFormat: FloatingPointFormatStyle<Double>.Currency {
        .currency(code: document.inventory.currencyCode).precision(.fractionLength(priceFractionDigits))
    }

    /// Filtering scans every lot against every field, so with filters it runs off the main actor;
    /// a newer change cancels the run in flight.
    /// - Parameter animated: Animate the table's inserts and removals (edits). Filter changes swap
    ///   thousands of rows at once, which the table can't animate without stalling typing.
    /// - Parameter resorting: Run for a new sort order (see `show`).
    private func refilter(animated: Bool = false, resorting: Bool = false) {
        filterTask?.cancel()
        filters = makeFilters()
        let inventory = document.inventory
        let filters = filters, scope = Scope(scope: scope, purpose: document.purpose,
                                             locations: (location.map { [$0] } ?? []) + locations),
            subset = subset, order = sortOrder
        if filters.isEmpty {
            filterTask = nil
            (filteredRows, scopeCounts) = Self.filter(inventory, filters, scope: scope, subset: subset)
            suggestions = []
            resort(animated: animated)
            updateStatistics()
            return
        }
        let suggestionQuery = FilterSuggestions.query(for: Self.typedLocations(in: searchText).rest)
        filterTask = Task {
            let result = await Self.filterAndSort(inventory, filters, scope: scope, subset: subset, order: order,
                                                  suggestionQuery: suggestionQuery)
            guard !Task.isCancelled else { return }
            filteredRows = result.filtered
            scopeCounts = result.counts
            suggestions = result.suggestions
            show(result.rows, animated: animated, resorting: resorting)
            updateStatistics()
            filterTask = nil
        }
    }

    private struct Scope {
        var scope: BrickLink.LotScope
        var purpose: InventoryPurpose
        var locations: [String]
        }

    /// The rows matching the search, counted per scope, then narrowed to the scope and subset.
    nonisolated private static func filter(_ inventory: BrickLink.Inventory, _ filters: [BrickLink.Filter],
                                           scope: Scope, subset: LotSubset?) -> ([LotRow], BrickLink.LotScope.Counts) {
        var rows = inventory.rows(matching: filters)
        if !scope.locations.isEmpty {
            rows.removeAll { row in
                !scope.locations.allSatisfy { row.lot.isIn(location: $0) }
            }
        }
        let counts = BrickLink.LotScope.Counts(rows, purpose: scope.purpose)
        if scope.scope != .all { rows.removeAll { !scope.scope.contains($0, purpose: scope.purpose) } }
        switch subset {
        case let .changedOnBrickLink(ids), let .modifying(ids): rows.removeAll { !ids.contains($0.id) }
        case .conflicts: rows.removeAll { $0.conflict == nil }
        case .missing: rows.removeAll { !$0.lot.isMissingItems }
        case nil: break
        }
        return (rows, counts)
    }

    @concurrent
    private static func filterAndSort(_ inventory: BrickLink.Inventory, _ filters: [BrickLink.Filter],
                                      scope: Scope, subset: LotSubset?, order: [BrickLink.LotComparator],
                                      suggestionQuery: String?)
        async -> (filtered: [LotRow], counts: BrickLink.LotScope.Counts, rows: [LotRow], suggestions: [FilterToken]) {
        let (filtered, counts) = filter(inventory, filters, scope: scope, subset: subset)
        let suggestions = suggestionQuery.map { FilterSuggestions.suggestions(for: $0, in: filtered) } ?? []
        return (filtered, counts, order.isEmpty ? filtered : filtered.sorted(using: order), suggestions)
    }

    /// Sorting doesn't change the statistics (they're totals of `filteredRows`).
    /// - Parameter resorting: The sort order changed (see `show`).
    private func resort(animated: Bool = true, resorting: Bool = false) {
        // A filter run in flight sorts with the old order; start over.
        if filterTask != nil { return refilter(resorting: resorting) }
        show(sortOrder.isEmpty ? filteredRows : filteredRows.sorted(using: sortOrder), animated: animated, resorting: resorting)
    }

    /// Changes when the table should be rebuilt rather than diffed (`LotTable`'s identity).
    private(set) var tableGeneration = 0

    /// Filter changes swap many rows at once; animating them only adds to the table's work.
    /// - Parameter resorting: The sort order changed, which can move every row.
    private func show(_ newRows: [LotRow], animated: Bool, resorting: Bool = false) {
        // NSTableView measures every inserted or moved row (automatic row heights), so a diff that brings back
        // thousands of filtered-out lots, or reverses the sort of thousands, hangs; a new table only measures
        // the visible rows.
        if resorting ? movedCount(newRows) > Self.maxInsertedRows
            : !animated && (newRows.count - rows.count > Self.maxInsertedRows || insertedCount(newRows) > Self.maxInsertedRows) {
            tableGeneration += 1
            return withTransaction(\.disablesAnimations, true) { rows = newRows }
        }
        withTransaction(\.disablesAnimations, !animated) { rows = newRows }
    }

    /// Rows not at their current position.
    private func movedCount(_ newRows: [LotRow]) -> Int {
        guard newRows.count > Self.maxInsertedRows else { return 0 }
        return newRows.indices.reduce(0) { $0 + ($1 < rows.count && rows[$1].id == newRows[$1].id ? 0 : 1) }
    }

    private static let maxInsertedRows = 200

    private func insertedCount(_ newRows: [LotRow]) -> Int {
        guard newRows.count > Self.maxInsertedRows else { return 0 }
        let old = Set(rows.map(\.id))
        return newRows.reduce(0) { $0 + (old.contains($1.id) ? 0 : 1) }
    }

    private func updateShownRows() {
        guard let proposed = proposal?.proposedLots, !proposed.isEmpty else {
            proposalOriginals = [:]
            shownRows = rows
            return
        }
        var originals: [BrickLink.Lot.ID: LotRow] = [:]
        shownRows = rows.map { row in
            guard let lot = proposed[row.id] else { return row }
            originals[row.id] = row
            var shown = row
            shown.lot = lot
            return shown
        }
        proposalOriginals = originals
    }

    /// Whether the open edit popover would remove the lot (merged away by Consolidate).
    func isRemovedByProposal(_ id: BrickLink.Lot.ID) -> Bool {
        proposal?.removedLots.contains(id) ?? false
    }

    /// Statistics compare every shown lot with its base, so they're computed off the main actor.
    private func updateStatistics() {
        statisticsTask?.cancel()
        let rows = filteredRows, tracksHave = document.purpose.tracksHave
        statisticsTask = Task {
            let (statistics, haveProgress) = await Self.statistics(of: rows, tracksHave: tracksHave)
            guard !Task.isCancelled else { return }
            self.statistics = statistics
            self.haveProgress = haveProgress
        }
    }

    @concurrent
    private static func statistics(of rows: [LotRow], tracksHave: Bool) async -> (BrickLink.Inventory.Statistics, BrickLink.HaveProgress) {
        (BrickLink.Inventory.Statistics(rows), BrickLink.HaveProgress(lots: tracksHave ? rows.map(\.lot) : []))
    }

    /// The current row of a lot (also when filtered out).
    func row(for id: BrickLink.Lot.ID) -> LotRow? {
        let inventory = document.inventory
        guard let index = inventory.lots.firstIndex(where: { $0.id == id }) else { return nil }
        return inventory.row(at: index)
    }

    /// Statistics of the selected lots (including filtered-out ones).
    /// Cached per document revision and selection: the status bar and inspector read it on every redraw.
    var selectionStatistics: BrickLink.Inventory.Statistics {
        let key = SelectionStatisticsKey(revision: document.revision, selection: selection)
        if let cached = selectionStatisticsCache, cached.key == key { return cached.value }
        let inventory = document.inventory
        let selection = selection
        let rows = inventory.lots.enumerated().lazy
            .filter { selection.contains($0.element.id) }
            .map { LotRow(lot: $0.element, index: $0.offset, base: inventory.differenceBase[$0.element.id]) }
        let value = BrickLink.Inventory.Statistics(rows)
        selectionStatisticsCache = (key, value)
        return value
    }

    private struct SelectionStatisticsKey: Equatable {
        var revision: Int
        var selection: Set<BrickLink.Lot.ID>
    }

    @ObservationIgnored private var selectionStatisticsCache: (key: SelectionStatisticsKey, value: BrickLink.Inventory.Statistics)?

    // MARK: Search

    /// Turns the typed text into tokens (Return in the search field).
    func commitSearchText() {
        let (rest, typedLocations) = Self.typedLocations(in: searchText)
        let typed = BrickLink.Filter.parse(rest)
        guard !typed.isEmpty || !typedLocations.isEmpty else { return }
        addFilters(typed)
        tokens += typedLocations.map { FilterToken(location: $0) }
        searchText = ""
    }

    /// Adds filter tokens ("Filter by This Color", search suggestions).
    func addFilters(_ filters: [BrickLink.Filter]) {
        tokens += filters.map { FilterToken(filter: $0) }
    }

    /// The scope bar's segments: the inventory's scopes that have lots, plus the current one.
    var shownScopes: [BrickLink.LotScope] {
        BrickLink.LotScope.scopes(for: document.purpose).filter { $0 == .all || $0 == scope || scopeCounts[$0] > 0 }
    }

    // MARK: Editing

    /// The lots an edit of `id` applies to: the whole selection if the lot is part of it (as in BrickStore).
    func targets(for id: BrickLink.Lot.ID, applyToSelection: Bool = true) -> Set<BrickLink.Lot.ID> {
        applyToSelection && selection.contains(id) ? selection : [id]
    }

    /// Applies a shared inventory edit as one undo step (nothing is registered if it changes nothing).
    @discardableResult
    func apply(_ edit: BrickLink.InventoryEdit) -> BrickLink.InventoryEdit.Result? {
        do {
            return try document.apply(edit)
        } catch {
            editError = error.localizedDescription
            return nil
        }
    }

    func setNumber(_ value: Double, field: LotField, for ids: Set<BrickLink.Lot.ID>) {
        apply(.modify(field: field, operation: .set(to: value), lots: ids))
    }

    /// A value or relative change ("+10%", "×2") typed into a number field, applied to each lot.
    func enter(_ operation: BrickLink.NumericOperation, field: LotField, for ids: Set<BrickLink.Lot.ID>) {
        apply(.modify(field: field, operation: operation, lots: ids))
    }

    /// The value the lots share; `nil` when they differ ("Multiple").
    func sharedValue<Value: Hashable>(_ value: (BrickLink.Lot) -> Value, of ids: Set<BrickLink.Lot.ID>) -> Value? {
        var result: Value?
        for lot in document.inventory.lots where ids.contains(lot.id) {
            let current = value(lot)
            if let result, result != current { return nil }
            result = current
        }
        return result
    }

    func setText(_ value: String, field: LotField, for ids: Set<BrickLink.Lot.ID>) {
        apply(.editText(field: field, operation: .set(to: value), lots: ids))
    }

    func set<Value: Equatable>(_ keyPath: WritableKeyPath<BrickLink.Lot, Value>, to value: Value, field: LotField,
                               for ids: Set<BrickLink.Lot.ID>) {
        // Lot property values and key paths are immutable values; the edit runs synchronously here.
        nonisolated(unsafe) let keyPath = keyPath, value = value
        apply(document.updateEdit(ids, actionName: String(localized: "Edit \(field.title)")) { $0[keyPath: keyPath] = value })
    }

    /// What toolbar actions apply to: the selection, or every lot when nothing is selected.
    var actionTargets: Set<BrickLink.Lot.ID> {
        selection.isEmpty ? Set(document.inventory.lots.map(\.id)) : selection
    }

    /// Mark Received / Mark as Complete: lots have everything they need.
    func markHaveComplete(_ ids: Set<BrickLink.Lot.ID>) {
        let name = document.purpose == .purchase ? String(localized: "Mark Received") : String(localized: "Mark as Complete")
        apply(document.updateEdit(ids, actionName: name) { $0.have = max($0.have, $0.quantity) })
    }

    func duplicate(_ ids: Set<BrickLink.Lot.ID>) {
        if let result = apply(.duplicate(lots: ids)) { selection = Set(result.insertedLots) }
    }

    func delete(_ ids: Set<BrickLink.Lot.ID>) {
        guard !ids.isEmpty else { return }
        apply(.remove(lots: ids))
        selection.subtract(ids)
    }
}
