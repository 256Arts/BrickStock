import BrickStoreKit
import SwiftUI

/// Edits one lot (tap a row at compact width, double-click or "Edit Lot…" in the table).
/// Each field commits as its own undo step. The inventory's purpose decides which fields come first;
/// the rest are under More Fields.
struct LotEditor: View {
    let model: InventoryViewModel
    let id: BrickLink.Lot.ID
    @Environment(\.dismiss) private var dismiss
    @State private var catalogTask: CatalogTask?
    @State private var showsTiers = false
    @State private var showsMoreFields = false
    private var currencyCode: String { model.document.inventory.currencyCode }
    private var purpose: InventoryPurpose { model.document.purpose }

    var body: some View {
        NavigationStack {
            Group {
                if let row = model.row(for: id) {
                    form(row)
                } else {
                    ContentUnavailableView("Lot Deleted", systemImage: "square.stack.3d.up")
                }
            }
            .navigationTitle("Edit Lot")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
            }
        }
        .frame(minWidth: 380, idealWidth: 440, minHeight: 480, idealHeight: 640)
        .catalogSheet($catalogTask, model: model)
    }

    private func form(_ row: LotRow) -> some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    LotPicture(item: row.lot.item, color: row.lot.color)
                        .frame(width: 80, height: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.lot.itemName.isEmpty ? row.lot.itemID : row.lot.itemName)
                            .font(.headline)
                        Text(verbatim: "\(row.lot.itemID) · \(row.lot.colorName)")
                            .foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            LotIndicator(row: row)
                            LotTags(lot: row.lot)
                        }
                    }
                }
                Button("Change Item…") { catalogTask = .changeItem([id]) }
                Button("Change Color…") { catalogTask = .changeColor([id]) }
                    .disabled(!model.canChangeColor(of: [id]))
            }

            if let conflict = row.conflict {
                ConflictSection(model: model, row: row, conflict: conflict)
            }

            ForEach(EditorField.sections(for: purpose), id: \.self) { section in
                if let title = section.title {
                    Section(title) { ForEach(section.fields, id: \.self) { control($0, row) } }
                } else {
                    Section { ForEach(section.fields, id: \.self) { control($0, row) } }
                }
            }

            let more = EditorField.moreFields(for: purpose)
            if !more.isEmpty {
                Section {
                    DisclosureGroup("More Fields", isExpanded: $showsMoreFields) {
                        ForEach(more, id: \.self) { control($0, row) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            showsTiers = row.lot.tierPrices.contains { $0.quantity != 0 }
            // Fields the purpose tucks away still show when the lot uses them.
            showsMoreFields = EditorField.moreFields(for: purpose).contains { $0.hasValue(row.lot) }
        }
    }

    private var dash: Text { Text(verbatim: "–") }

    @ViewBuilder
    private func control(_ field: EditorField, _ row: LotRow) -> some View {
        switch field {
        case .exclude:
            if model.canToggleExclude([row.id]) {
                Toggle(isOn: model.statusToggle(.exclude, for: [row.id])) {
                    Text("Exclude")
                    Text("Left out of totals, exports and uploads.")
                }
            }
        case .extra:
            Toggle(isOn: model.statusToggle(.extra, for: [row.id])) {
                Text("Extra Part")
                Text("Marked as extra in BrickLink XML, as in a set’s inventory.")
            }
        case .condition:
            Picker(LotField.condition.title, selection: binding(row, \.condition, .condition)) {
                ForEach(BrickLink.Condition.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if row.lot.itemType?.hasSubConditions == true {
                Picker("Completeness", selection: binding(row, \.subCondition, .condition)) {
                    ForEach(BrickLink.SubCondition.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        case .quantity:
            stepper(row, .quantity, \.quantity)
        case .have:
            stepper(row, .have, \.have)
        case .bulk:
            number(row, .bulk)
        case .price:
            number(row, .price, prompt: Text(0, format: .currency(code: currencyCode)), suffix: currencyCode)
        case .cost:
            number(row, .cost, suffix: currencyCode)
        case .sale:
            number(row, .sale, suffix: "%")
        case .tiers:
            TierPricesGroup(isExpanded: $showsTiers) {
                EmptyView()
            } row: { i in
                NumberCell(model: model, row: row, field: [.tierQ1, .tierQ2, .tierQ3][i], applyToSelection: false, prompt: dash)
                NumberCell(model: model, row: row, field: [.tierP1, .tierP2, .tierP3][i], applyToSelection: false, prompt: dash)
            }
        case .comments: text(row, .comments)
        case .remarks: text(row, .remarks)
        case .marker: text(row, .marker)
        case .reserved: text(row, .reserved)
        case .retain:
            Toggle(LotField.retain.title, isOn: binding(row, \.retain, .retain))
        case .stockroom:
            Picker(LotField.stockroom.title, selection: binding(row, \.stockroom, .stockroom)) {
                ForEach(BrickLink.Stockroom.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        case .weight:
            number(row, .weight)
        }
    }

    private func stepper(_ row: LotRow, _ field: LotField, _ keyPath: WritableKeyPath<BrickLink.Lot, Int>) -> some View {
        LabeledContent(field.title(for: purpose)) {
            HStack {
                NumberCell(model: model, row: row, field: field, applyToSelection: false)
                Stepper(field.title(for: purpose), value: binding(row, keyPath, field))
                    .labelsHidden()
            }
        }
    }

    private func number(_ row: LotRow, _ field: LotField, prompt: Text? = nil, suffix: String? = nil) -> some View {
        LabeledContent(field.title(for: purpose)) {
            HStack(spacing: 4) {
                NumberCell(model: model, row: row, field: field, applyToSelection: false, prompt: prompt ?? dash)
                if let suffix {
                    Text(verbatim: suffix).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func text(_ row: LotRow, _ field: LotField) -> some View {
        LabeledContent(field.title) {
            TextCell(model: model, row: row, field: field, applyToSelection: false)
                .multilineTextAlignment(.trailing)
        }
    }

    private func binding<Value: Equatable>(_ row: LotRow, _ keyPath: WritableKeyPath<BrickLink.Lot, Value>,
                                           _ field: LotField) -> Binding<Value> {
        Binding {
            row.lot[keyPath: keyPath]
        } set: { [model] value in
            model.set(keyPath, to: value, field: field, for: [row.id])
        }
    }
}

/// The lot editor's fields, in the order More Fields lists them.
private enum EditorField: CaseIterable, Hashable {
    case condition, have, quantity, bulk, price, cost, sale, tiers
    case comments, remarks, marker, reserved, retain, stockroom, weight, exclude, extra

    struct Group: Hashable {
        var title: LocalizedStringKey?
        var fields: [EditorField]

        static func == (a: Self, b: Self) -> Bool { a.fields == b.fields }
        func hash(into hasher: inout Hasher) { hasher.combine(fields) }
    }

    /// What a purpose shows up front.
    static func sections(for purpose: InventoryPurpose) -> [Group] {
        switch purpose {
        case .store:
            [Group(fields: [.condition, .quantity, .bulk]),
             Group(title: "Price", fields: [.price, .cost, .sale, .tiers]),
             Group(fields: [.comments, .remarks, .marker, .reserved, .retain, .stockroom, .weight])]
        case .collection:
            [Group(fields: [.condition, .quantity]),
             Group(title: "Value", fields: [.price, .cost]),
             Group(fields: [.comments, .remarks, .marker])]
        case .build:
            [Group(fields: [.condition, .have, .quantity]),
             Group(fields: [.comments, .remarks])]
        case .purchase:
            [Group(fields: [.condition, .quantity, .have]),
             Group(title: "Price", fields: [.price]),
             Group(fields: [.comments])]
        }
    }

    /// Everything else, behind More Fields.
    static func moreFields(for purpose: InventoryPurpose) -> [EditorField] {
        let shown = Set(sections(for: purpose).flatMap(\.fields))
        return allCases.filter { !shown.contains($0) }
    }

    /// Whether the lot has a value other than the default here.
    func hasValue(_ lot: BrickLink.Lot) -> Bool {
        switch self {
        case .exclude: lot.status == .exclude
        case .extra: lot.status == .extra
        case .condition, .quantity: true
        case .have: lot.have != 0
        case .bulk: lot.bulkQuantity != 1
        case .price: lot.price != 0
        case .cost: lot.cost != 0
        case .sale: lot.sale != 0
        case .tiers: lot.tierPrices.contains { $0.quantity != 0 }
        case .comments: !lot.comments.isEmpty
        case .remarks: !lot.remarks.isEmpty
        case .marker: lot.isMarked
        case .reserved: !lot.reserved.isEmpty
        case .retain: lot.retain
        case .stockroom: lot.stockroom != .none
        case .weight: lot.hasCustomWeight
        }
    }
}
