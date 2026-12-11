import BrickStoreKit
import SwiftUI

// Cells shared by the lot table, the compact list and the lot editor. Editable cells commit on
// Return or when they lose focus — one undo step per edit, not per keystroke.

extension LotField {
    func numberFormat(priceDigits: Int) -> FloatingPointFormatStyle<Double> {
        switch kind {
        case .currency: .number.precision(.fractionLength(priceDigits))
        case .weight: .number.precision(.fractionLength(0...2))
        default: .number.precision(.fractionLength(0))
        }
    }

    var isTrailingAligned: Bool {
        switch kind {
        case .integer, .currency, .weight: true
        default: false
        }
    }
}

extension BrickLink.Condition {
    var title: LocalizedStringKey {
        switch self {
        case .new: "New"
        case .used: "Used"
        case .any: "Any"
        }
    }
}

extension BrickLink.SubCondition {
    var title: LocalizedStringKey {
        switch self {
        case .none: "None"
        case .complete: "Complete"
        case .incomplete: "Incomplete"
        case .sealed: "Sealed"
        }
    }
}

extension BrickLink.Stockroom {
    var title: LocalizedStringKey {
        switch self {
        case .none: "None"
        case .a: "A"
        case .b: "B"
        case .c: "C"
        }
    }
}

/// A number field: Diff fields edit relative to the difference base. Besides a value, it takes a change relative to
/// each target lot's own value ("+10%", "-0.05", "×2", "/2"), so typing into a selected lot's cell edits the selection.
struct NumberCell: View {
    let model: InventoryViewModel
    let row: LotRow
    let field: LotField
    var applyToSelection = true
    /// Shown when the value is unset (blank in tables; the editor passes "–").
    var prompt = Text(verbatim: "")
    /// Table cells: show prices with `Text.price`'s dimming while the field isn't being edited.
    var formatsPrice = false
    @FocusState private var isFocused: Bool

    private var showsFormattedPrice: Bool {
        formatsPrice && field.kind == .currency && !isFocused && !isUnset
    }

    var body: some View {
        Group {
            if field == .sale {
                TextField(field.title, value: percent, format: .percent.precision(.fractionLength(0)), prompt: prompt)
            } else {
                TextField(field.title, value: entry, format: NumberEntryFormat(field.numberFormat(priceDigits: model.priceFractionDigits)),
                          prompt: prompt)
            }
        }
        .labelsHidden()
        .multilineTextAlignment(.trailing)
        .monospacedDigit()
        .textFieldStyle(.plain)
        .focused($isFocused)
        .opacity(showsFormattedPrice ? 0 : 1)
        .overlay(alignment: .trailing) {
            if showsFormattedPrice {
                Text.price(field.number(row) ?? 0, code: model.document.inventory.currencyCode,
                           maxDigits: model.priceFractionDigits, showsSymbol: false)
                    .monospacedDigit()
                    .allowsHitTesting(false)
            }
        }
        .changeHighlight(row, field, priceDigits: model.priceFractionDigits, model: model)
    }

    /// Whether 0 (or 1 for bulk) means "not set" and shows as a blank cell.
    private var isUnset: Bool {
        let number = field.number(row) ?? 0
        switch field {
        case .sale, .cost, .weight, .tierQ1, .tierP1, .tierQ2, .tierP2, .tierQ3, .tierP3: return number == 0
        case .bulk: return number <= 1
        default: return false
        }
    }

    private var entry: Binding<BrickLink.NumericOperation?> {
        Binding {
            isUnset ? nil : .set(to: field.number(row) ?? 0)
        } set: { [model, row, field, applyToSelection] entry in
            model.enter(entry ?? .set(to: field == .bulk ? 1 : 0), field: field,
                        for: model.targets(for: row.id, applyToSelection: applyToSelection))
        }
    }

    private var percent: Binding<Double?> {
        Binding {
            isUnset ? nil : (field.number(row) ?? 0) / 100
        } set: { [model, row, field, applyToSelection] value in
            model.setNumber((value ?? 0) * 100, field: field, for: model.targets(for: row.id, applyToSelection: applyToSelection))
        }
    }
}

/// Formats numbers like `base`; parses values and relative changes (`BrickLink.NumericOperation`).
struct NumberEntryFormat: ParseableFormatStyle {
    var base: FloatingPointFormatStyle<Double>

    init(_ base: FloatingPointFormatStyle<Double>) { self.base = base }

    struct Strategy: ParseStrategy {
        var locale: Locale
        func parse(_ value: String) throws -> BrickLink.NumericOperation {
            guard let entry = BrickLink.NumericOperation(entry: value, locale: locale) else { throw CocoaError(.formatting) }
            return entry
        }
    }

    var parseStrategy: Strategy { Strategy(locale: base.locale) }

    func format(_ entry: BrickLink.NumericOperation) -> String {
        if case let .set(value) = entry { value.formatted(base) } else { "" }
    }
}

/// A free-text field (comments, remarks, reserved, marker).
struct TextCell: View {
    let model: InventoryViewModel
    let row: LotRow
    let field: LotField
    var applyToSelection = true

    var body: some View {
        TextField(field.title, value: value, format: VerbatimFormat(), prompt: Text(verbatim: ""))
            .labelsHidden()
            .textFieldStyle(.plain)
            .changeHighlight(row, field, model: model)
    }

    private var value: Binding<String> {
        Binding {
            field.text(row) ?? ""
        } set: { [model, row, field, applyToSelection] value in
            model.setText(value, field: field, for: model.targets(for: row.id, applyToSelection: applyToSelection))
        }
    }
}

extension View {
    /// Tints a value that differs from the lot's difference base; the tooltip tells what it was.
    /// With `model`, values an open edit popover proposes are tinted too (the tooltip tells what they are now).
    func changeHighlight(_ row: LotRow, _ field: LotField?, priceDigits: Int = 2, model: InventoryViewModel? = nil) -> some View {
        modifier(ChangeHighlight(row: row, field: field, priceDigits: priceDigits,
                                 proposedFrom: model?.proposal == nil ? nil : model?.proposalOriginals[row.id]))
    }

    /// Dims a lot the open edit popover would remove (merged away by Consolidate).
    func removedByProposal(_ isRemoved: Bool) -> some View {
        opacity(isRemoved ? 0.35 : 1)
            .strikethrough(isRemoved)
    }
}

/// Like BrickStore's changed-cell marking. The modifier is always applied (only its values change)
/// so a cell keeps its identity — and focus — when an edit makes it changed.
private struct ChangeHighlight: ViewModifier {
    let row: LotRow
    /// `nil` never highlights.
    let field: LotField?
    let priceDigits: Int
    /// The lot's current row when `row` shows an open edit's proposed values.
    let proposedFrom: LotRow?

    func body(content: Content) -> some View {
        let isProposed = field.flatMap { field in proposedFrom.map { Self.differ($0, row, in: field) } } ?? false
        let isChanged = field.map { row.isChanged($0) } ?? false
        let isConflict = field.map { row.conflict?.fields.contains($0) == true } ?? false
        let tint: Color = isProposed ? .accentColor : isConflict ? .red : .orange
        content
            .background {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(tint.opacity(isProposed ? 0.25 : isChanged ? 0.2 : 0))
                    .padding(.horizontal, -3)
                    .padding(.vertical, -1)
            }
            .help(isProposed ? current : isConflict ? brickLinkValue : isChanged ? original : Text(verbatim: ""))
    }

    private static func differ(_ a: LotRow, _ b: LotRow, in field: LotField) -> Bool {
        if let x = field.number(a), let y = field.number(b) { return abs(x - y) > 0.000_5 }
        return field.displayText(a) != field.displayText(b)
    }

    /// "Now 4": the value before the proposed edit.
    private var current: Text {
        guard let field, let proposedFrom else { return Text(verbatim: "") }
        let value = if let number = field.number(proposedFrom) {
            number.formatted(field.numberFormat(priceDigits: priceDigits))
        } else {
            field.displayText(proposedFrom)
        }
        return value.isEmpty ? Text("Now empty") : Text("Now \(value)")
    }

    /// "BrickLink has 3": the store's value, which the local one replaces on upload.
    private var brickLinkValue: Text {
        guard let field, let base = row.baseRow else { return Text(verbatim: "") }
        let value = field.displayText(base)
        return value.isEmpty ? Text("Also changed on BrickLink, to empty") : Text("Also changed on BrickLink, to \(value)")
    }

    /// "Was 4 (−2)", "Was Used", "Was empty".
    private var original: Text {
        guard let field, let base = row.baseRow else { return Text(verbatim: "") }
        if field == .condition {
            let lot = base.lot
            return lot.subCondition == .none
                ? Text("Was \(Text(lot.condition.title))")
                : Text("Was \(Text(lot.condition.title)), \(Text(lot.subCondition.title))")
        }
        if let old = field.number(base), let new = field.number(row) {
            let format = field.numberFormat(priceDigits: priceDigits)
            let unit = field == .sale ? "%" : ""
            let delta = (new - old).formatted(format.sign(strategy: .always()))
            return Text("Was \(old.formatted(format))\(unit) (\(delta)\(unit))")
        }
        let old = field.displayText(base)
        return old.isEmpty ? Text("Was empty") : Text("Was \(old)")
    }
}

/// Lets a `String` `TextField` use the commit-on-submit behaviour of formatted fields.
struct VerbatimFormat: ParseableFormatStyle {
    struct Strategy: ParseStrategy {
        func parse(_ value: String) throws -> String { value }
    }

    var parseStrategy: Strategy { Strategy() }
    func format(_ value: String) -> String { value }
}

/// A menu choosing one value of an enumeration field for the target lots.
struct EnumMenu<Value: Hashable, Label: View>: View {
    let model: InventoryViewModel
    let row: LotRow
    let field: LotField
    let keyPath: WritableKeyPath<BrickLink.Lot, Value>
    let values: [Value]
    let title: (Value) -> LocalizedStringKey
    var applyToSelection = true
    @ViewBuilder let label: () -> Label

    var body: some View {
        Menu {
            Picker(field.title, selection: selection) {
                ForEach(values, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            label()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var selection: Binding<Value> {
        Binding {
            row.lot[keyPath: keyPath]
        } set: { [model, row, field, keyPath, applyToSelection] value in
            model.set(keyPath, to: value, field: field, for: model.targets(for: row.id, applyToSelection: applyToSelection))
        }
    }
}

/// The lot's most pressing state, one icon at most: a sync conflict, then an item or color missing from the
/// catalog, then a change since the last upload or import. The table's unnamed leading column, like Mail's.
struct LotIndicator: View {
    let row: LotRow

    var body: some View {
        if let conflict = row.conflict {
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                .foregroundStyle(.red)
                .help(conflict.isRemovedFromStore ? Text("Changed here, but deleted on BrickLink")
                    : Text("Changed here and on BrickLink"))
                .accessibilityLabel(Text("Conflict"))
        } else if row.lot.isIncomplete {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .help(Text("The item or color isn’t in the catalog."))
                .accessibilityLabel(Text("Not in Catalog"))
        } else if row.isChanged {
            Image(systemName: "circle.fill")
                .imageScale(.small)
                .foregroundStyle(.orange)
                .help(Text("Changed since the last upload or import"))
                .accessibilityLabel(Text("Changed"))
        }
    }
}

/// What the lot is beyond its item: an extra part, a counterpart or an alternate (shown after its name).
struct LotTags: View {
    let lot: BrickLink.Lot

    var body: some View {
        HStack(spacing: 4) {
            if lot.status == .extra {
                tag(Text("Extra"))
            }
            if lot.counterPart {
                tag(Text("Counterpart"))
            } else if lot.alternateID != 0 {
                tag(lot.alternate ? Text("Alternate \(lot.alternateID)") : Text("Match \(lot.alternateID)"))
                    .help(Text("Alternate match id: \(lot.alternateID)"))
            }
        }
    }

    private func tag(_ text: Text) -> some View {
        text
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(.quaternary, in: .capsule)
            .fixedSize()
    }
}

extension View {
    /// Excluded lots stay listed but read as inactive, as unchecked songs do in Music.
    func excludedAppearance(_ lot: BrickLink.Lot) -> some View {
        opacity(lot.status == .exclude ? 0.4 : 1)
    }
}

extension InventoryViewModel {
    /// Excluding is offered everywhere but the BrickLink store, where it wouldn't take a lot off sale (it would only
    /// stop uploading its changes). Lots already excluded there can still be included again.
    func canToggleExclude(_ ids: Set<BrickLink.Lot.ID>) -> Bool {
        guard !ids.isEmpty else { return false }
        return document.id != .brickLink(.store) || isExcluded(ids)
    }

    /// Whether all the lots have this status (Exclude / Extra are toggles over `BrickLink.Status`).
    func isExcluded(_ ids: Set<BrickLink.Lot.ID>) -> Bool { all(ids, have: .exclude) }

    func all(_ ids: Set<BrickLink.Lot.ID>, have status: BrickLink.Status) -> Bool {
        sharedValue({ $0.status == status }, of: ids) == true
    }

    /// On sets the status; off returns the lots to Include.
    func statusToggle(_ status: BrickLink.Status, for ids: Set<BrickLink.Lot.ID>) -> Binding<Bool> {
        Binding { [self] in all(ids, have: status) } set: { [self] isOn in
            set(\.status, to: isOn ? status : .include, field: .status, for: ids)
        }
    }
}

struct RetainToggle: View {
    let model: InventoryViewModel
    let row: LotRow
    var applyToSelection = true

    var body: some View {
        Toggle(LotField.retain.title, isOn: Binding {
            row.lot.retain
        } set: { [model, row, applyToSelection] value in
            model.set(\.retain, to: value, field: .retain, for: model.targets(for: row.id, applyToSelection: applyToSelection))
        })
        .labelsHidden()
    }
}

/// The item's picture in the lot's color.
struct LotPicture: View {
    let item: BrickLink.Item?
    let color: BrickLink.Color?
    @Environment(Workspace.self) private var workspace
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: key) { await load() }
    }

    private var key: BrickLink.Picture.Key? {
        item.flatMap { BrickLink.Picture.Key(item: $0, color: color) }
    }

    private func load() async {
        guard let key else { image = nil; return }
        let pictures = workspace.pictures
        let cached = await pictures.cachedPicture(for: key)
        image = cached?.makeImage()
        if let cached, await !pictures.isUpdateNeeded(cached) { return }
        if let picture = try? await pictures.picture(for: key) {
            image = picture.makeImage()
        }
    }
}

/// "12 lots · 340 items · $56.78"
struct StatisticsText: View {
    let statistics: BrickLink.Inventory.Statistics
    let currencyCode: String
    var priceDigits = 2

    var body: some View {
        text.monospacedDigit()
    }

    var text: Text {
        let lots = Text("^[\(statistics.lots) lot](inflect: true)")
        let items = Text("^[\(statistics.items) item](inflect: true)")
        let value = Text.price(statistics.value, code: currencyCode, maxDigits: priceDigits)
        return Text("\(lots) · \(items) · \(value)")
    }
}
