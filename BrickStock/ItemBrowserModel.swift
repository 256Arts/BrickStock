import BrickStoreKit
import SwiftUI

/// The catalog browser's query and results: filters and text run over the in-memory search index
/// off the main actor, newest query wins.
@MainActor @Observable
final class ItemBrowserModel {
    /// Shown at once; more on request (SwiftUI lists of 100k+ rows diff slowly).
    static let resultLimit = 2_000

    var searchText = "" { didSet { if searchText != oldValue { search() } } }
    var itemTypeIndex: Int? {
        didSet {
            guard itemTypeIndex != oldValue else { return }
            if let categoryIndex, !categories.contains(where: { $0.index == categoryIndex }) { self.categoryIndex = nil }
            UserDefaults.standard.set(itemTypeIndex.flatMap { database?.itemTypes[$0].id }.map(String.init), forKey: "catalogItemType")
            search()
        }
    }
    var categoryIndex: Int? { didSet { if categoryIndex != oldValue { search() } } }
    var order = BrickLink.ItemOrder(rawValue: UserDefaults.standard.string(forKey: "catalogOrder") ?? "") ?? .id {
        didSet {
            UserDefaults.standard.set(order.rawValue, forKey: "catalogOrder")
            if order != oldValue { search() }
        }
    }
    var colorIndex: Int? { didSet { if colorIndex != oldValue { search() } } }
    var minYear: Int? { didSet { if minYear != oldValue { search() } } }
    var maxYear: Int? { didSet { if maxYear != oldValue { search() } } }
    var requiresInventory = false { didSet { if requiresInventory != oldValue { search() } } }
    var showsAllResults = false

    var selectedItem: BrickLink.Item?

    private(set) var index: BrickLink.CatalogIndex?
    private(set) var isUnavailable = false
    private(set) var isSearching = false
    /// Every match; the views show `results`.
    private(set) var matches: [BrickLink.Item] = []
    /// Colors of items found by part color code, by item index.
    private(set) var pccColorIndexes: [Int: Int] = [:]
    /// Bumped whenever new results arrive.
    private(set) var resultsRevision = 0

    @ObservationIgnored private var searchTask: Task<Void, Never>?

    var database: BrickLink.Database? { index?.database }

    var results: ArraySlice<BrickLink.Item> {
        showsAllResults ? matches[...] : matches.prefix(Self.resultLimit)
    }

    var isTruncated: Bool { !showsAllResults && matches.count > Self.resultLimit }

    var isFiltered: Bool { !searchText.isEmpty || categoryIndex != nil || requiresInventory || hasAttributeFilters }

    /// The filters shown as removable chips (color and years, which hide items without saying so).
    var hasAttributeFilters: Bool { colorIndex != nil || minYear != nil || maxYear != nil }

    /// The color filter.
    var filterColor: BrickLink.Color? { colorIndex.flatMap { database?.colors[$0] } }

    func clearAttributeFilters() {
        colorIndex = nil
        minYear = nil
        maxYear = nil
    }

    /// The categories of the selected item type (all categories without one), by name.
    var categories: [BrickLink.Category] {
        guard let database else { return [] }
        let categories = itemTypeIndex.map { database.itemTypes[$0].categoryIndexes.map { database.categories[Int($0)] } }
            ?? database.categories
        return categories.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The picture color for an item: the part color code's color if it was found by one, else the filter color.
    func pictureColor(for item: BrickLink.Item) -> BrickLink.Color? {
        if let pcc = pccColorIndexes[item.index] { return item.database.colors[pcc] }
        guard item.itemType?.hasColors == true, let color = filterColor, color.id != 0 else { return nil }
        return color
    }

    /// Loads the index (once per catalog), restores the last item type and shows `item` if given.
    func start(workspace: Workspace, showing item: BrickLink.Item? = nil) async {
        guard index == nil else { return }
        guard let index = await workspace.catalogIndex() else {
            isUnavailable = true
            return
        }
        self.index = index
        if let item {
            itemTypeIndex = item.itemTypeIndex
            categoryIndex = item.category?.index
            selectedItem = item
        } else if let code = UserDefaults.standard.string(forKey: "catalogItemType")?.first {
            itemTypeIndex = index.database.itemType(id: code)?.index
        }
        search()
    }

    /// Moves the selection by `offset` results (arrow keys), starting at the first result.
    func moveSelection(by offset: Int) {
        let results = results
        guard !results.isEmpty else { return }
        guard let selectedItem, let current = results.firstIndex(of: selectedItem) else {
            self.selectedItem = results.first
            return
        }
        self.selectedItem = results[min(max(current + offset, results.startIndex), results.endIndex - 1)]
    }

    private func search() {
        guard let index else { return }
        searchTask?.cancel()
        let query = BrickLink.ItemQuery(text: searchText, itemTypeIndex: itemTypeIndex, categoryIndex: categoryIndex, colorIndex: colorIndex,
                                        minYear: minYear, maxYear: maxYear, requiresInventory: requiresInventory, order: order)
        isSearching = true
        searchTask = Task {
            let search = Task.detached(priority: .userInitiated) { index.search(query) }
            let result = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
            guard !Task.isCancelled, let result else { return }
            matches = result.items
            pccColorIndexes = result.pccColorIndexes
            showsAllResults = false
            isSearching = false
            resultsRevision += 1
            // Keep the selection while it's still shown; otherwise select the best match.
            if selectedItem.map({ !results.contains($0) }) ?? true {
                selectedItem = query.text.isEmpty ? nil : results.first
            }
        }
    }
}
