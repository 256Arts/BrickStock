import BrickStoreKit
import SwiftUI
import UniformTypeIdentifiers

/// A storage location in the store inventory: the lots whose remarks name it (`Lot.locations(separator:)`). A lot in several
/// locations counts in each. "" is No Location: lots with empty remarks.
nonisolated struct StoreLocation: Identifiable, Sendable {
    let name: String
    var lotCount = 0
    var quantity = 0
    /// The condition of all its lots; nil when they differ (shown as "Mixed") or it has none.
    var condition: BrickLink.Condition?
    var hasMixedCondition = false
    /// Its biggest lots (by quantity) with a picture, one per item and color, at most `maxPreviewCount`;
    /// `previewCount(min:max:)` says how many to show.
    var previews: [BrickLink.Lot] { Array(ranked.prefix(previewCount)).map(\.lot) }
    var previewCount = StoreLocation.targetPreviewCount
    private var ranked: [(key: BrickLink.Picture.Key, lot: BrickLink.Lot)] = []

    init(name: String) { self.name = name }

    var id: String { name }

    static let targetPreviewCount = 5
    static let maxPreviewCount = 8

    /// Previews scale with a location's lot count on a log scale between the smallest and largest location, centered
    /// on 5: a narrow spread (49…51 lots) gives 4…6, a wide one (4…250) gives 1…8. Never more than 8, never fewer than 1.
    static func previewCount(lots: Int, min: Int, max: Int) -> Int {
        guard min > 0, max > min, lots > 0 else { return targetPreviewCount }
        let t = log(Double(lots) / Double(min)) / log(Double(max) / Double(min))
        let spread = Swift.min(4, Swift.max(1, 1 + log2(Double(max) / Double(min)) / 2))
        let count = Double(targetPreviewCount) - spread + t * 2 * spread
        return Swift.min(maxPreviewCount, Swift.max(1, Int(count.rounded())))
    }

    static func all(in lots: [BrickLink.Lot], separator: String) -> [StoreLocation] {
        var byName: [String: StoreLocation] = [:]
        for lot in lots {
            let locations = lot.locations(separator: separator)
            let key = lot.item.flatMap { BrickLink.Picture.Key(item: $0, color: lot.color) }
            for name in locations.isEmpty ? [""] : locations {
                byName[name, default: StoreLocation(name: name)].lotCount += 1
                byName[name]!.quantity += lot.quantity
                byName[name]!.addCondition(lot.condition)
                if let key { byName[name]!.addPreview(lot, key: key) }
            }
        }
        let counts = byName.values.map(\.lotCount)
        if let low = counts.min(), let high = counts.max() {
            for name in byName.keys {
                byName[name]!.previewCount = previewCount(lots: byName[name]!.lotCount, min: low, max: high)
            }
        }
        return Array(byName.values)
    }

    private var seenCondition = false
    private mutating func addCondition(_ new: BrickLink.Condition) {
        if !seenCondition { condition = new; seenCondition = true } else if condition != new { condition = nil; hasMixedCondition = true }
    }

    private mutating func addPreview(_ lot: BrickLink.Lot, key: BrickLink.Picture.Key) {
        if let same = ranked.firstIndex(where: { $0.key == key }) {
            guard ranked[same].lot.quantity < lot.quantity else { return }
            ranked.remove(at: same)
        } else if ranked.count == Self.maxPreviewCount {
            guard let smallest = ranked.last, smallest.lot.quantity < lot.quantity else { return }
            ranked.removeLast()
        }
        ranked.insert((key, lot), at: ranked.firstIndex { $0.lot.quantity < lot.quantity } ?? ranked.endIndex)
    }
}

/// How Locations sorts.
enum LocationSort: String, CaseIterable, Identifiable {
    case name, lots, quantity

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .name: "Name"
        case .lots: "Lots"
        case .quantity: "Total Quantity"
        }
    }

    /// Names A to Z; biggest first (ties by name).
    func areInIncreasingOrder(_ a: StoreLocation, _ b: StoreLocation) -> Bool {
        let byName = a.name.localizedStandardCompare(b.name) == .orderedAscending
        return switch self {
        case .name: byName
        case .lots: a.lotCount == b.lotCount ? byName : a.lotCount > b.lotCount
        case .quantity: a.quantity == b.quantity ? byName : a.quantity > b.quantity
        }
    }
}

/// The store inventory's storage locations, listed in their own column next to the selected location's lots.
/// No Location (lots with empty remarks) leads the list when there are any.
struct LocationsView: View {
    @Bindable var window: WindowModel
    @Environment(Workspace.self) private var workspace
    @AppStorage("locations.sort") private var sort = LocationSort.name
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.tagSeparator
    @State private var locations: [StoreLocation]?
    /// The location whose name is being edited in its row.
    @State private var renaming: String?
    /// A rename into an existing location, waiting for the user to confirm the merge.
    @State private var pendingMerge: (from: String, into: String)?

    var body: some View {
        if workspace.brickLinkCopies[.store] == nil {
            BrickLinkDownloadView(source: .store, title: String(localized: "Locations"))
        } else if let document = workspace.document(for: .brickLink(.store)) {
            list(document)
        }
    }

    private func list(_ document: InventoryDocument) -> some View {
        let all = locations ?? []
        let unplaced = all.first { $0.name.isEmpty }
        let named = all.filter { !$0.name.isEmpty }.sorted(by: sort.areInIncreasingOrder)
        return List(selection: $window.selectedLocation) {
            if let unplaced {
                LocationRow(location: unplaced, renaming: $renaming) { _ in } drop: { move($0, to: "", in: document) }
                    .tag(unplaced.name)
            }
            ForEach(named) { location in
                LocationRow(location: location, renaming: $renaming) { rename(location.name, to: $0, in: document) } drop: {
                    move($0, to: location.name, in: document)
                }
                .tag(location.name)
            }
        }
        .contextMenu(forSelectionType: String.self) { names in
            // No Location is lots without one: nothing to rename.
            if names.count == 1, let name = names.first, !name.isEmpty {
                Button("Rename", systemImage: "pencil") { renaming = name }
                    .disabled(document.state != .ready)
            }
        }
        .renameAction {
            if let name = window.selectedLocation, !name.isEmpty { renaming = name }
        }

        // Two-line rows: macOS lists otherwise keep single-line row heights.
        .environment(\.defaultMinListRowHeight, 44)
        .overlay {
            if locations?.isEmpty ?? false {
                ContentUnavailableView("No Lots", systemImage: BrickLinkSection.locations.systemImage,
                                       description: Text("Your store inventory has no lots."))
            } else if locations == nil {
                ProgressView()
            }
        }
        .confirmationDialog("Merge Locations?", isPresented: Binding(get: { pendingMerge != nil }, set: { if !$0 { pendingMerge = nil } }),
                            presenting: pendingMerge) { merge in
            Button("Merge") { rename(merge.from, to: merge.into, in: document, confirmed: true) }
            Button("Cancel", role: .cancel) {}
        } message: { merge in
            Text("“\(merge.into)” already exists. Renaming “\(merge.from)” to it moves all its lots into “\(merge.into)”.")
        }
        // Undo/Redo for renames, also with no location selected.
        .focusedSceneValue(document)
        .refreshable { await refresh() }
        .focusedSceneValue(\.refreshAction, RefreshAction(perform: refresh))
        .navigationTitle("Locations")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                SortMenu(selection: $sort) { Text($0.title) }
            }
        }
        // Edits move lots between locations: recount on every change.
        .task(id: [document.revision.description, separator, "\(document.state == .ready)"]) {
            guard document.state == .ready else { return }
            locations = await Self.locations(in: document.inventory.lots, separator: separator)
        }
    }

    @concurrent
    private static func locations(in lots: [BrickLink.Lot], separator: String) async -> [StoreLocation] {
        StoreLocation.all(in: lots, separator: separator)
    }

    /// Renames the location in every lot's remarks (one undo step). An existing name merges the two, after asking
    /// (`confirmed`).
    private func rename(_ location: String, to newName: String, in document: InventoryDocument, confirmed: Bool = false) {
        let newName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != location else { return }
        if !confirmed, locations?.contains(where: { $0.name == newName }) == true {
            pendingMerge = (location, newName)
            return
        }
        let separator = separator, trimmedSeparator = separator.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedSeparator.isEmpty ? !newName.contains(where: \.isWhitespace) : !newName.contains(trimmedSeparator) else {
            window.error = .init(title: "Can’t Rename Location", message: String(localized: "A location name can’t contain “\(trimmedSeparator.isEmpty ? " " : trimmedSeparator)”, which separates locations in remarks."))
            return
        }
        let ids = Set(document.inventory.lots.filter { $0.isIn(location: location, separator: separator) }.map(\.id))
        do {
            _ = try document.apply(document.updateEdit(ids, actionName: String(localized: "Rename Location")) { lot in
                lot.renameLocation(location, to: newName, separator: separator)
            })
            if window.selectedLocation == location { window.selectedLocation = newName }
        } catch {
            window.error = .init(title: "Can’t Rename Location", message: error.localizedDescription)
        }
    }

    /// Moves dropped lots to `destination` ("" = No Location; one undo step): out of the location they were dragged
    /// from, else out of every location they're in.
    private func move(_ references: [LotReference], to destination: String, in document: InventoryDocument) -> Bool {
        let sources = Dictionary(references.flatMap { reference in reference.lots.map { ($0, reference.from) } }) { first, _ in first }
        let ids = Set(document.inventory.lots.lazy.map(\.id).filter { sources[$0] != nil })
        guard document.state == .ready, !ids.isEmpty else { return false }
        let separator = separator
        do {
            _ = try document.apply(document.updateEdit(ids, actionName: String(localized: "Move to Location")) { lot in
                lot.moveLocation(from: sources[lot.id] ?? nil, to: destination, separator: separator)
            })
            return true
        } catch {
            window.error = .init(title: "Can’t Move Lots", message: error.localizedDescription)
            return false
        }
    }

    /// Merges BrickLink's store into the downloaded copy (never discarding edits), like the lot table's Refresh.
    private func refresh() async { _ = try? await workspace.refresh(.store) }
}

private struct LocationRow: View {
    let location: StoreLocation
    @Binding var renaming: String?
    let rename: (String) -> Void
    /// Lots dropped onto the row move here.
    let drop: ([LotReference]) -> Bool
    @State private var draft = ""
    @State private var isTargeted = false
    @FocusState private var isFocused: Bool

    private var isRenaming: Bool { renaming == location.name && !location.name.isEmpty }

    var body: some View {
        HStack {
            text
            Spacer(minLength: 8)
            LotPreviewStack(lots: location.previews)
        }
        .contentShape(.rect)
        .dropDestination(for: LotReference.self) { references, _ in drop(references) } isTargeted: { isTargeted = $0 }
        .listRowBackground(isTargeted ? RoundedRectangle(cornerRadius: 8).fill(.tint.opacity(0.25)) : nil)
    }

    private var conditionText: Text {
        if location.hasMixedCondition { return Text(" · Mixed") }
        if let condition = location.condition { return Text(" · \(Text(condition.title))") }
        return Text("")
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isRenaming {
                TextField("Name", text: $draft)
                    .fontWeight(.medium)
                    .focused($isFocused)
                    .onSubmit(commit)
                    .onAppear {
                        draft = location.name
                        isFocused = true
                    }
                    .onChange(of: isFocused) { if !isFocused { commit() } }
            } else {
                Text(FilterToken.locationName(location.name))
                    .fontWeight(.medium)
                    .foregroundStyle(location.name.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
            }
            Text("^[\(location.lotCount) lot](inflect: true) · ^[\(location.quantity) item](inflect: true)\(conditionText)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

extension LocationRow {
    private func commit() {
        guard isRenaming else { return }
        renaming = nil
        if draft != location.name { rename(draft) }
    }
}

/// A location's biggest lots as overlapping pictures, the first on top.
private struct LotPreviewStack: View {
    let lots: [BrickLink.Lot]

    var body: some View {
        HStack(spacing: -14) {
            ForEach(Array(lots.enumerated()), id: \.element.id) { index, lot in
                LotPicture(item: lot.item, color: lot.color)
                    .frame(width: 34, height: 34)
                    // Follows the picture's outline: separates overlapping parts without a tile behind them.
                    .shadow(color: .black.opacity(0.25), radius: 1.5, x: 1)
                    .zIndex(Double(lots.count - index))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Store lots dragged onto a location (`LocationsView`), with the location their view was fixed to, if any. In-app only:
/// lot IDs last a session.
nonisolated struct LotReference: Codable, Transferable, Sendable {
    let lots: [BrickLink.Lot.ID]
    var from: String?

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .lotReference)
    }
}

extension UTType {
    nonisolated static let lotReference = UTType(exportedAs: "com.256arts.brickstock.lot-reference")
}

extension InventoryViewModel {
    /// Lots drag onto Locations: the editable store inventory, outside pick mode.
    var dragsToLocations: Bool { document.id == .brickLink(.store) && canEditLots && !isPicking }
}
