import BrickStoreKit
import SwiftUI

/// A storage location in the store inventory: the lots whose remarks name it (`Lot.locations`). A lot in several
/// locations counts in each. "" is No Location: lots with empty remarks.
nonisolated struct StoreLocation: Identifiable, Sendable {
    let name: String
    var lotCount = 0
    var quantity = 0
    /// Its biggest lots (by quantity) with a picture, one per item and color, at most `previewCount`.
    var previews: [BrickLink.Lot] { ranked.map(\.lot) }
    private var ranked: [(key: BrickLink.Picture.Key, lot: BrickLink.Lot)] = []

    init(name: String) { self.name = name }

    var id: String { name }

    static let previewCount = 5

    static func all(in lots: [BrickLink.Lot], separator: String) -> [StoreLocation] {
        var byName: [String: StoreLocation] = [:]
        for lot in lots {
            let locations = lot.locations(separator: separator)
            let key = lot.item.flatMap { BrickLink.Picture.Key(item: $0, color: lot.color) }
            for name in locations.isEmpty ? [""] : locations {
                byName[name, default: StoreLocation(name: name)].lotCount += 1
                byName[name]!.quantity += lot.quantity
                if let key { byName[name]!.addPreview(lot, key: key) }
            }
        }
        return Array(byName.values)
    }

    private mutating func addPreview(_ lot: BrickLink.Lot, key: BrickLink.Picture.Key) {
        if let same = ranked.firstIndex(where: { $0.key == key }) {
            guard ranked[same].lot.quantity < lot.quantity else { return }
            ranked.remove(at: same)
        } else if ranked.count == Self.previewCount {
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
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.defaultTagSeparator
    @State private var locations: [StoreLocation]?
    /// The location whose name is being edited in its row.
    @State private var renaming: String?
    @State private var renameError: String?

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
                LocationRow(location: unplaced, renaming: $renaming) { _ in }.tag(unplaced.name)
            }
            ForEach(named) { location in
                LocationRow(location: location, renaming: $renaming) { rename(location.name, to: $0, in: document) }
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
        .alert("Can’t Rename Location", isPresented: Binding { renameError != nil } set: { if !$0 { renameError = nil } }) {
        } message: {
            Text(renameError ?? "")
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

    /// Renames the location in every lot's remarks (one undo step); an existing name merges the two.
    private func rename(_ location: String, to newName: String, in document: InventoryDocument) {
        let newName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty, newName != location else { return }
        let separator = separator, trimmedSeparator = separator.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedSeparator.isEmpty ? !newName.contains(where: \.isWhitespace) : !newName.contains(trimmedSeparator) else {
            renameError = String(localized: "A location name can’t contain “\(trimmedSeparator.isEmpty ? " " : trimmedSeparator)”, which separates locations in remarks.")
            return
        }
        let ids = Set(document.inventory.lots.filter { $0.isIn(location: location, separator: separator) }.map(\.id))
        do {
            _ = try document.apply(.update(ids, actionName: String(localized: "Rename Location")) { lot, _ in
                lot.renameLocation(location, to: newName, separator: separator)
            })
            if window.selectedLocation == location { window.selectedLocation = newName }
        } catch {
            renameError = error.localizedDescription
        }
    }

    /// Merges BrickLink's store into the downloaded copy (never discarding edits), like the lot table's Refresh.
    private func refresh() async { _ = try? await workspace.refresh(.store) }
}

private struct LocationRow: View {
    let location: StoreLocation
    @Binding var renaming: String?
    let rename: (String) -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private var isRenaming: Bool { renaming == location.name && !location.name.isEmpty }

    var body: some View {
        HStack {
            text
            Spacer(minLength: 8)
            LotPreviewStack(lots: location.previews)
        }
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
            Text("^[\(location.lotCount) lot](inflect: true) · ^[\(location.quantity) item](inflect: true)")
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

/// A location's biggest lots as overlapping picture tiles, the first on top.
private struct LotPreviewStack: View {
    let lots: [BrickLink.Lot]

    var body: some View {
        HStack(spacing: -14) {
            ForEach(Array(lots.enumerated()), id: \.element.id) { index, lot in
                LotPicture(item: lot.item, color: lot.color)
                    .padding(3)
                    .frame(width: 34, height: 34)
                    .background(.white, in: .rect(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.separator) }
                    .shadow(color: .black.opacity(0.12), radius: 1.5, x: 1)
                    .zIndex(Double(lots.count - index))
            }
        }
        .accessibilityHidden(true)
    }
}
