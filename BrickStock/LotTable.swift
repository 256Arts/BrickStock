import BrickStoreKit
import SwiftUI

/// The lot table (regular width): every BrickStore column, sortable, customizable per window,
/// with editable cells. The inventory's purpose decides which columns show until customized.
struct LotTable: View {
    @Bindable var model: InventoryViewModel
    /// `model.shownRows`, less picked lots when pick mode hides them.
    let rows: [LotRow]
    @Environment(Workspace.self) private var workspace
    /// Column order, widths and visibility, restored with the window; one layout per purpose.
    @SceneStorage private var columns: TableColumnCustomization<LotRow>
    /// The purpose the defaults are for (the inventory view rebuilds the table when it changes).
    private let purpose: InventoryPurpose

    @AppStorage(PictureSize.storageKey) private var pictureSize = PictureSize.medium.rawValue

    init(model: InventoryViewModel, rows: [LotRow]) {
        self.model = model
        self.rows = rows
        purpose = model.document.purpose
        // Store keeps the key from before purposes: its defaults are the old ones.
        let key = purpose == .store ? "lotTableColumns" : "lotTableColumns.\(purpose.rawValue)"
        _columns = SceneStorage(wrappedValue: TableColumnCustomization<LotRow>(), key)
    }

    var body: some View {
        // Pick mode: clicking a row doesn't select it; the Picked column is what's there to press.
        Table(of: LotRow.self, selection: model.isPicking ? .constant([]) : $model.selection, sortOrder: $model.sortOrder,
              columnCustomization: $columns) {
            Group {
                // Shown in pick mode (and whenever it's turned on in the header menu).
                TableColumn(Text("Picked")) { (row: LotRow) in
                    PickedCell(model: model, row: row)
                        .environment(workspace)
                }
                .width(min: 120, ideal: 150)
                .customizationID(Self.pickedColumn)
                .defaultVisibility(.hidden)
            }
            Group {
                column(.index, width: 40) { row in
                    Text(row.index + 1, format: .number).foregroundStyle(.secondary)
                }
                // Unnamed and unsorted, like Mail's status column; keeps the old Status column's place.
                TableColumn(Text(verbatim: "")) { row in
                    LotIndicator(row: row)
                        .frame(maxWidth: .infinity)
                        .removedByProposal(model.isRemovedByProposal(row.id))
                }
                .width(18)
                .customizationID(LotField.status.key)
                .defaultVisibility(LotField.status.isVisibleByDefault(for: purpose) ? .automatic : .hidden)
                column(.picture, width: 44) { row in
                    LotPicture(item: row.lot.item, color: row.lot.color).frame(height: PictureSize(rawValue: pictureSize)?.tableHeight ?? 32)
                        .padding(-4)
                        .listRowInsets(EdgeInsets())
                }
                textColumn(.itemID, width: 90)
                column(.description, width: 240) { row in
                    HStack(spacing: 6) {
                        Text(row.lot.itemName).lineLimit(1)
                        LotTags(lot: row.lot)
                    }
                }
                column(.condition, width: 90) { row in
                    if model.isReadOnly {
                        Text(row.lot.condition.title)
                    } else {
                        EnumMenu(model: model, row: row, field: .condition, keyPath: \.condition,
                                 values: BrickLink.Condition.allCases, title: \.title) {
                            Text(row.lot.condition.title)
                        }
                    }
                }
                column(.color, width: 140) { row in ColorLabel(lot: row.lot) }
            }
            Group {
                numberColumn(.quantityOrig)
                numberColumn(.quantityDiff)
                column(.have, width: 84, marksChanges: false) { row in HaveCell(model: model, row: row) }
                numberColumn(.quantity)
                numberColumn(.priceOrig)
                numberColumn(.priceDiff)
                numberColumn(.price)
                numberColumn(.total)
                numberColumn(.cost)
            }
            Group {
                numberColumn(.bulk)
                numberColumn(.sale)
                textColumn(.comments, width: 140)
                textColumn(.remarks, width: 140)
                textColumn(.category, width: 120)
                textColumn(.itemType, width: 100)
                numberColumn(.tierQ1)
                numberColumn(.tierP1)
                numberColumn(.tierQ2)
                numberColumn(.tierP2)
            }
            Group {
                numberColumn(.tierQ3)
                numberColumn(.tierP3)
                textColumn(.lotID, width: 80)
                column(.retain, width: 50) { row in
                    if model.isReadOnly {
                        Image(systemName: row.lot.retain ? "checkmark" : "").foregroundStyle(.secondary)
                    } else {
                        RetainToggle(model: model, row: row)
                    }
                }
                column(.stockroom, width: 60) { row in
                    let label = row.lot.stockroom == .none ? Text(verbatim: "–") : Text(row.lot.stockroom.title)
                    if model.isReadOnly {
                        label
                    } else {
                        EnumMenu(model: model, row: row, field: .stockroom, keyPath: \.stockroom,
                                 values: BrickLink.Stockroom.allCases, title: \.title) { label }
                    }
                }
                textColumn(.reserved, width: 90)
                numberColumn(.totalWeight)
                textColumn(.yearReleased, width: 70)
                textColumn(.marker, width: 90)
                textColumn(.dateAdded, width: 90)
            }
            Group {
                textColumn(.dateLastSold, width: 90)
                numberColumn(.weight)
                textColumn(.alternateIDs, width: 110)
            }
        } rows: {
            // Lots drag out as .bsx / XML / CSV, and onto Locations in the store (the selection, when dragging a selected row).
            ForEach(rows) { row in
                if model.isPicking {
                    TableRow(row)
                } else {
                    TableRow(row).draggable(model.lotExport(for: row.id, catalog: workspace.catalog.catalog))
                }
            }
        }
        // Table rows cache their height; rebuild when the picture size changes.
        .id(pictureSize)
        // Filter changes that bring back many lots replace the table instead of inserting rows.
        .id(model.tableGeneration)
        .lotContextMenu(model)
        .lotTransferable(model: model)
        .accessibilityIdentifier("Lots")
        .onChange(of: model.isPicking, initial: true) {
            columns[visibility: Self.pickedColumn] = model.isPicking ? .visible : .hidden
        }
    }

    private static let pickedColumn = "picked"

    /// - Parameter marksChanges: Highlight values changed since the difference base (editable
    ///   number and text cells do it themselves, as they do in the lot editor).
    private func column(_ field: LotField, width: CGFloat, marksChanges: Bool = true,
                        @ViewBuilder content: @escaping (LotRow) -> some View) -> some TableColumnContent<LotRow, BrickLink.LotComparator> {
        TableColumn(header(field), sortUsing: BrickLink.LotComparator(field)) { row in
            // Table cells are hosted separately and don't always inherit the environment.
            content(row)
                .excludedAppearance(row.lot)
                // Highlights span the cell, as for the text fields.
                .frame(maxWidth: .infinity, alignment: field.isTrailingAligned ? .trailing : .leading)
                .changeHighlight(row, marksChanges ? field : nil, priceDigits: model.priceFractionDigits, model: model)
                .removedByProposal(model.isRemovedByProposal(row.id))
                .environment(workspace)
        }
        // Narrow icon-like columns can shrink to nearly nothing; others keep enough room to read.
        .width(min: width <= 64 ? 24 : (width * 0.6).rounded(), ideal: width)
        .customizationID(field.key)
        .defaultVisibility(field.isVisibleByDefault(for: purpose) ? .automatic : .hidden)
    }

    /// Currency columns name the currency once here instead of in every cell.
    private func header(_ field: LotField) -> Text {
        if field == .picture { return Text(verbatim: "") }
        let title = field.title(for: purpose)
        guard field.kind == .currency else { return Text(title) }
        return Text("\(title) (\(model.document.inventory.currencyCode))")
    }

    /// Editable text fields get a text field; read-only ones show the display text.
    private func textColumn(_ field: LotField, width: CGFloat) -> some TableColumnContent<LotRow, BrickLink.LotComparator> {
        let isEditable = field.isEditable && !model.isReadOnly
        return column(field, width: width, marksChanges: !isEditable) { row in
            if isEditable {
                TextCell(model: model, row: row, field: field)
            } else {
                Text(field.displayText(row))
                    .frame(maxWidth: .infinity, alignment: field.isTrailingAligned ? .trailing : .leading)
            }
        }
    }

    private func numberText(_ field: LotField, _ row: LotRow) -> Text {
        let value = field.number(row) ?? 0
        return field.kind == .currency
            ? Text.price(value, code: model.document.inventory.currencyCode, maxDigits: model.priceFractionDigits, showsSymbol: false)
            : Text(value, format: field.numberFormat(priceDigits: model.priceFractionDigits))
    }

    private func numberColumn(_ field: LotField) -> some TableColumnContent<LotRow, BrickLink.LotComparator> {
        let isEditable = field.isEditable && !model.isReadOnly
        return column(field, width: field.kind == .integer ? 84 : 80, marksChanges: !isEditable) { row in
            if isEditable {
                NumberCell(model: model, row: row, field: field, formatsPrice: true)
            } else {
                numberText(field, row)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
}

/// Pick mode's table cell: `picked / quantity` with a field and an "all picked" button.
private struct PickedCell: View {
    let model: InventoryViewModel
    let row: LotRow
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let count = model.pickCount(of: row, in: workspace.pickProgress)
        let isPicked = count.wrappedValue >= row.lot.quantity
        HStack(spacing: 4) {
            TextField("Picked", value: count, format: .number)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 56)
            Text("/ \(row.lot.quantity)").monospacedDigit().lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            Button {
                count.wrappedValue = isPicked ? 0 : row.lot.quantity
            } label: {
                Image(systemName: isPicked ? "checkmark.circle.fill" : "checkmark.circle")
                    .imageScale(.large)
            }
            .buttonStyle(.plain)
            .foregroundStyle(isPicked ? Color.accentColor : .secondary)
            .accessibilityLabel(Text("All Picked"))
            .accessibilityValue(isPicked ? Text("Picked") : Text("Not Picked"))
            .accessibilityIdentifier("pickLot.\(row.index)")
        }
    }
}

/// The color's name with a swatch.
struct ColorLabel: View {
    let lot: BrickLink.Lot

    var body: some View {
        HStack(spacing: 6) {
            if lot.color?.rgb != nil {
                ColorSwatch(color: lot.color)
            }
            Text(lot.colorName)
        }
    }
}
