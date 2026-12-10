import BrickStoreKit
import SwiftUI

/// The lots at compact width (iPhone): picture, name, color, condition, quantity and price; tap to edit.
struct LotList: View {
    @Bindable var model: InventoryViewModel

    var body: some View {
        List(model.shownRows, selection: $model.selection) { row in
            LotListRow(row: row, currencyCode: model.document.inventory.currencyCode, digits: model.priceFractionDigits, tracksHave: model.document.purpose.tracksHave)
                .excludedAppearance(row.lot)
                .removedByProposal(model.isRemovedByProposal(row.id))
                .lotTransferable(row, model: model)
                .swipeActions {
                    if !model.isReadOnly {
                        Button("Delete", systemImage: "trash", role: .destructive) { model.delete([row.id]) }
                    }
                }
                .swipeActions(edge: .leading) {
                    if !model.isReadOnly, model.canToggleExclude([row.id]) {
                        let isExcluded = model.isExcluded([row.id])
                        Button(isExcluded ? "Include" : "Exclude", systemImage: isExcluded ? "eye" : "eye.slash") {
                            model.set(\.status, to: isExcluded ? .include : .exclude, field: .status, for: [row.id])
                        }
                        .tint(.gray)
                    }
                }
        }
        .lotContextMenu(model)
        .lotTransferable(model: model)
        .accessibilityIdentifier("Lots")
    }
}

private struct LotListRow: View {
    let row: LotRow
    let currencyCode: String
    let digits: Int
    /// Build and Purchase: "have/need" instead of the quantity.
    let tracksHave: Bool
    @AppStorage(PictureSize.storageKey) private var pictureSize = PictureSize.medium.rawValue

    var body: some View {
        let size = (PictureSize(rawValue: pictureSize) ?? .medium).listSize
        HStack(spacing: 12) {
            LotPicture(item: row.lot.item, color: row.lot.color)
                .frame(width: size.width, height: size.height)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.lot.itemName.isEmpty ? row.lot.itemID : row.lot.itemName)
                    .lineLimit(2)
                HStack(spacing: 4) {
                    LotIndicator(row: row)
                    LotTags(lot: row.lot)
                    Text("\(Text(row.lot.condition.title)) · \(row.lot.colorName)")
                        .lineLimit(1)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                if tracksHave {
                    Text(verbatim: "\(row.lot.have.formatted())/\(row.lot.quantity.formatted())")
                        .foregroundStyle(row.lot.isMissingItems ? AnyShapeStyle(.primary) : AnyShapeStyle(.green))
                } else {
                    Text(row.lot.quantity, format: .number)
                        .foregroundStyle(row.lot.quantity <= 0 ? .red : .primary)
                }
                Text.price(row.lot.price, code: currencyCode, maxDigits: digits, narrowSymbol: true)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
    }
}

extension View {
    /// Context menu for selected lots; the primary action (double-click, or tap at compact width) edits a lot.
    func lotContextMenu(_ model: InventoryViewModel) -> some View {
        contextMenu(forSelectionType: BrickLink.Lot.ID.self) { ids in
            LotMenuItems(model: model, ids: ids)
        } primaryAction: { ids in
            if !model.isReadOnly, ids.count == 1, let id = ids.first { model.editing = .init(id: id) }
        }
        .onKeyPress(.delete) {
            guard !model.isReadOnly, !model.selection.isEmpty else { return .ignored }
            model.delete(model.selection)
            return .handled
        }
    }
}

struct LotMenuItems: View {
    let model: InventoryViewModel
    let ids: Set<BrickLink.Lot.ID>

    var body: some View {
        if !ids.isEmpty {
            if model.isReadOnly {
                if ids.count == 1, let id = ids.first, let row = model.row(for: id) {
                    FilterMenuItems(model: model, row: row)
                }
                ListingMenuItem(model: model, ids: ids)
            } else {
            if ids.count == 1, let id = ids.first {
                Button("Edit Lot…", systemImage: "pencil") { model.editing = .init(id: id) }
            }
            Button("Change Item…", systemImage: "square.on.square.dashed") { model.catalogTask = .changeItem(ids) }
            Button("Change Color…", systemImage: "paintpalette") { model.catalogTask = .changeColor(ids) }
                .disabled(!model.canChangeColor(of: ids))
            Picker("Condition", selection: binding(\.condition, field: .condition)) {
                ForEach(BrickLink.Condition.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
            Picker("Stockroom", selection: binding(\.stockroom, field: .stockroom)) {
                ForEach(BrickLink.Stockroom.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
            if ids.count == 1, let id = ids.first, let row = model.row(for: id) {
                Divider()
                FilterMenuItems(model: model, row: row)
            }
            Divider()
            if model.canPartOut(ids) {
                Button("Part Out…", systemImage: "square.grid.3x3") { model.catalogTask = .partOut(ids) }
            }
            if model.canToggleExclude(ids) {
                Toggle("Exclude", systemImage: "eye.slash", isOn: model.statusToggle(.exclude, for: ids))
            }
            EditToolButtons(model: model, ids: ids)
            ListingMenuItem(model: model, ids: ids)
            Divider()
            Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicate(ids) }
            Button("Delete", systemImage: "trash", role: .destructive) { model.delete(ids) }
            }
        }
    }

    /// The shared value of the lots (none when mixed); setting applies it to all of them.
    private func binding<Value: Hashable>(_ keyPath: WritableKeyPath<BrickLink.Lot, Value>, field: LotField) -> Binding<Value?> {
        Binding {
            let values = Set(model.document.inventory.lots.lazy.filter { ids.contains($0.id) }.map { $0[keyPath: keyPath] })
            return values.count == 1 ? values.first : nil
        } set: { value in
            if let value { model.set(keyPath, to: value, field: field, for: ids) }
        }
    }
}

/// Create Listing… for the lots, when any are sets or minifigures.
private struct ListingMenuItem: View {
    let model: InventoryViewModel
    let ids: Set<BrickLink.Lot.ID>

    var body: some View {
        if ids.contains(where: { model.row(for: $0).map { MarketplaceListing.isListable($0.lot) } ?? false }) {
            Button("Create Listing…", systemImage: "tag") { model.listingRequest = ListingRequest(ids: ids) }
        }
    }
}

/// Narrow the lots to those like this one: added as search tokens, not typed syntax. A submenu with this item
/// and each value the filter bar offers (type, category, condition, color, locations).
private struct FilterMenuItems: View {
    let model: InventoryViewModel
    let row: LotRow
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.defaultTagSeparator

    var body: some View {
        Menu("Filter by", systemImage: "line.3.horizontal.decrease") {
            Button("This Item") {
                model.addFilters([BrickLink.Filter(field: .itemID, comparison: .is, expression: row.lot.itemID)])
            }
            .disabled(row.lot.itemID.isEmpty)
            Divider()
            ForEach(LotFilterBar.fields.filter { $0 != .remarks }, id: \.self) { field in
                let text = field.displayText(row)
                Button("\(field.title): \(text)") {
                    model.addFilters([BrickLink.Filter(field: field, comparison: .is, expression: text)])
                }
                .disabled(text.isEmpty)
            }
            if model.location == nil {
                let locations = row.lot.locations(separator: separator)
                ForEach(locations.isEmpty ? [""] : locations, id: \.self) { location in
                    Button("\(String(localized: "Location")): \(FilterToken.locationName(location))") {
                        model.tokens.append(FilterToken(location: location))
                    }
                }
            }
        }
    }
}
