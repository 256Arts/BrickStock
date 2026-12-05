import BrickStoreKit
import SwiftUI

/// The inspector of an inventory window: picture, item info, price guide and relationships of the
/// selected lot, or a summary of several selected lots.
struct InspectorView: View {
    let model: InventoryViewModel

    var body: some View {
        Group {
            switch model.selection.count {
            case 0:
                ContentUnavailableView("No Lot Selected", systemImage: "square.dashed",
                                       description: Text("Select a lot to see its picture, price guide and relationships."))
            case 1:
                if let id = model.selection.first, let row = model.row(for: id) {
                    LotInspector(model: model, row: row)
                }
            default:
                SelectionSummary(model: model)
            }
        }
        .disabled(model.isReadOnly)
        .inspectorColumnWidth(min: 260, ideal: 320, max: 480)
    }
}

// MARK: - Multi-selection

private struct SelectionSummary: View {
    let model: InventoryViewModel

    var body: some View {
        let statistics = model.selectionStatistics
        let code = model.document.inventory.currencyCode
        Form {
            Section {
                HStack {
                    Text("^[\(model.selection.count) lot](inflect: true) selected")
                        .font(.headline)
                    Spacer()
                    Button("Clear") { model.selection = [] }
                }
            }
            SelectionFields(model: model, ids: model.selection)
            Section {
                LabeledContent("Lots") { Text(statistics.lots, format: .number) }
                LabeledContent("Items") { Text(statistics.items, format: .number) }
                LabeledContent("Value") { Text(statistics.value, format: .currency(code: code).precision(.fractionLength(model.priceFractionDigits))) }
                if statistics.minValue != statistics.value {
                    LabeledContent("Minimum Value") { Text(statistics.minValue, format: .currency(code: code).precision(.fractionLength(model.priceFractionDigits))) }
                }
                LabeledContent("Cost") { Text(statistics.cost, format: .currency(code: code).precision(.fractionLength(model.priceFractionDigits))) }
                if statistics.weight > 0 {
                    LabeledContent("Weight") {
                        let weight = Measurement(value: statistics.weight, unit: UnitMass.grams)
                            .formatted(.measurement(width: .abbreviated, usage: .general))
                        Text(statistics.isWeightMissing ? "≥ \(weight)" : weight)
                    }
                }
            }
            .monospacedDigit()
            if statistics.errors > 0 || statistics.differences > 0 || statistics.incomplete > 0 {
                Section {
                    if statistics.errors > 0 {
                        LabeledContent("Errors") { Text(statistics.errors, format: .number) }
                    }
                    if statistics.differences > 0 {
                        LabeledContent("Differences") { Text(statistics.differences, format: .number) }
                    }
                    if statistics.incomplete > 0 {
                        LabeledContent("Incomplete Lots") { Text(statistics.incomplete, format: .number) }
                    }
                }
                .monospacedDigit()
            }
        }
        .formStyle(.grouped)
    }
}

/// The fields of the selected lots, edited for all of them at once: a field the lots share shows its value, others
/// show "Multiple". Number fields also take changes relative to each lot's value: "+10%", "-0.05", "×2", "/2".
private struct SelectionFields: View {
    let model: InventoryViewModel
    let ids: Set<BrickLink.Lot.ID>

    var body: some View {
        Section {
            picker(.condition, \.condition, BrickLink.Condition.allCases) { Text($0.title) }
            if !model.document.purpose.tracksHave {
                picker(.stockroom, \.stockroom, BrickLink.Stockroom.allCases) { Text($0.title) }
            }
            if model.canToggleExclude(ids) {
                Toggle("Exclude", isOn: model.statusToggle(.exclude, for: ids))
                    .accessibilityIdentifier("selection.exclude")
            }
        }
        Section {
            number(.quantity)
            number(.price)
            number(.cost)
            number(.sale)
        } footer: {
            Text("Type +10%, -0.05, ×2 or /2 to change each lot’s own value.")
        }
        Section {
            text(.comments)
            text(.remarks)
        }
    }

    private func picker<Value: Hashable, Label: View>(_ field: LotField, _ keyPath: WritableKeyPath<BrickLink.Lot, Value>,
                                                       _ values: [Value], label: @escaping (Value) -> Label) -> some View {
        let shared = model.sharedValue({ $0[keyPath: keyPath] }, of: ids)
        return Picker(field.title, selection: Binding<Value?> { shared } set: { value in
            if let value { model.set(keyPath, to: value, field: field, for: ids) }
        }) {
            if shared == nil { Text("Multiple").tag(Value?.none) }
            ForEach(values, id: \.self) { label($0).tag(Optional($0)) }
        }
        .accessibilityIdentifier("selection.\(field.key)")
    }

    private func number(_ field: LotField) -> some View {
        let shared = model.sharedValue({ field.number(.init(lot: $0, index: 0, base: nil)) ?? 0 }, of: ids)
        return LabeledContent(field == .sale ? "\(field.title) (%)" : field.title) {
            TextField(field.title, value: Binding<BrickLink.NumberEntry?> { shared.map { .value($0) } } set: { entry in
                if let entry { model.enter(entry, field: field, for: ids) }
            }, format: NumberEntryFormat(field.numberFormat(priceDigits: model.priceFractionDigits)), prompt: shared == nil ? Text("Multiple") : nil)
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .relativeNumberEntry()
            .accessibilityIdentifier("selection.\(field.key)")
        }
    }

    private func text(_ field: LotField) -> some View {
        let shared = model.sharedValue({ field.text(.init(lot: $0, index: 0, base: nil)) ?? "" }, of: ids)
        return TextField(field.title, value: Binding<String?> { shared } set: { value in
            // Clearing a mixed field changes nothing; clearing a shared one empties it.
            if value != nil || shared != nil { model.setText(value ?? "", field: field, for: ids) }
        }, format: VerbatimFormat(), prompt: shared == nil ? Text("Multiple") : nil)
        .accessibilityIdentifier("selection.\(field.key)")
    }
}

extension View {
    /// A number field that also takes "+", "×" and "/" (relative changes); the decimal pad has none of them.
    @ViewBuilder func relativeNumberEntry() -> some View {
        #if os(iOS)
        keyboardType(.numbersAndPunctuation)
        #else
        self
        #endif
    }
}

// MARK: - Single lot

private struct LotInspector: View {
    let model: InventoryViewModel
    let row: LotRow
    @State private var priceGuide = PriceGuideLoader()
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.priceGuideVAT) private var vat = BrickLink.VatType.excluded

    private var guideKey: BrickLink.PriceGuide.Key? {
        row.lot.item.flatMap { BrickLink.PriceGuide.Key(item: $0, color: row.lot.color, vatType: vat) }
    }

    var body: some View {
        let lot = row.lot
        Form {
            Section {
                VStack(spacing: 8) {
                    LotPicture(item: lot.item, color: lot.color)
                        .frame(height: 140)
                    Text(lot.itemName.isEmpty ? lot.itemID : lot.itemName)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text(verbatim: [lot.itemID, lot.colorName].filter { !$0.isEmpty }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
            }

            if let conflict = row.conflict {
                ConflictSection(model: model, row: row, conflict: conflict)
            }

            if model.document.purpose.tracksHave {
                HaveSection(model: model, row: row)
            }

            if let item = lot.item {
                if !model.document.purpose.tracksHave {
                    // Only the guide of this lot: the loader still holds the last lot's while switching.
                    SuggestedPriceSection(model: model, lot: lot, guide: priceGuide.guide.flatMap { $0.key == guideKey ? $0 : nil })
                }
                ItemInfo(item: item, lot: lot)
                PriceGuideSection(key: .init(item: item, color: lot.color), condition: lot.condition,
                                  currencyCode: model.document.inventory.currencyCode,
                                  digits: model.priceFractionDigits, loader: priceGuide) { price in
                    model.setNumber(price, field: .price, for: [lot.id])
                }
                Relationships(item: item, color: lot.color)
            } else {
                Section {
                    Label("This item isn’t in the catalog.", systemImage: "questionmark.circle")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .task(id: guideKey) { await priceGuide.load(guideKey, workspace: workspace, force: false) }
    }
}

/// Have/need (Build) or received/ordered (Purchase), with a stepper.
private struct HaveSection: View {
    let model: InventoryViewModel
    let row: LotRow

    var body: some View {
        let lot = row.lot
        let purpose = model.document.purpose
        Section {
            Stepper(value: Binding { lot.have } set: { model.setNumber(Double($0), field: .have, for: [lot.id]) }, in: 0...Int.max) {
                LabeledContent(LotField.have.title(for: purpose)) {
                    Text("\(lot.have) of \(lot.quantity)").monospacedDigit()
                }
            }
            ProgressView(value: Double(min(lot.have, max(lot.quantity, 0))), total: Double(max(lot.quantity, 1)))
                .tint(lot.isMissingItems ? .accentColor : .green)
            if lot.isMissingItems {
                Button(purpose == .purchase ? "Mark Received" : "Mark as Complete", systemImage: "checkmark.circle") {
                    model.markHaveComplete([lot.id])
                }
            }
        }
    }
}

private struct ItemInfo: View {
    let item: BrickLink.Item
    let lot: BrickLink.Lot

    var body: some View {
        Section("Item") {
            if let type = item.itemType {
                LabeledContent("Type") { Text(type.name) }
            }
            if let category = item.category {
                LabeledContent("Category") { Text(category.name).multilineTextAlignment(.trailing) }
            }
            if let years = years {
                LabeledContent("Years") { Text(years) }
            }
            let weight = lot.customWeight > 0 ? lot.customWeight : item.weight
            if weight > 0 {
                LabeledContent("Weight") {
                    Text(Measurement(value: weight, unit: UnitMass.grams),
                         format: .measurement(width: .abbreviated, usage: .general, numberFormatStyle: .number.precision(.fractionLength(0...2))))
                }
            }
            if let dimensions = item.dimensions.first, dimensions.isValid {
                LabeledContent("Dimensions") {
                    Text(verbatim: [dimensions.x, dimensions.y, dimensions.z].filter { $0 != 0 }
                        .map { $0.formatted(.number.precision(.fractionLength(0...2))) }.joined(separator: " × "))
                }
            }
        }
        .monospacedDigit()
    }

    private var years: String? {
        guard let from = item.yearReleased else { return nil }
        let to = item.yearLastProduced ?? from
        return from == to ? String(from) : "\(from)–\(to)"
    }
}

// MARK: - Price guide

/// Loads the price guide for a key, honouring the VAT preference; shared by `PriceGuideSection` and
/// the Add Items quick picks so both show the same data from one request.
@MainActor @Observable
final class PriceGuideLoader {
    private(set) var guide: BrickLink.PriceGuide?
    private(set) var isLoading = false
    private(set) var failure: String?

    func load(_ key: BrickLink.PriceGuide.Key?, workspace: Workspace, force: Bool) async {
        guard let key else { guide = nil; return }
        failure = nil
        guard let cache = await workspace.priceGuides() else {
            failure = String(localized: "The catalog isn’t available.")
            return
        }
        // Show an outdated guide right away while the current one loads.
        if !force, guide?.key != key { guide = await cache.cachedPriceGuide(for: key) }
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await cache.priceGuide(for: key, forceUpdate: force, highPriority: true)
            guard !Task.isCancelled else { return }
            guide = fresh
        } catch is CancellationError {
        } catch {
            if guide == nil { failure = error.localizedDescription }
        }
    }
}

extension BrickLink.PriceGuide.Key {
    /// The key with the price guide VAT preference applied.
    func applyingVAT(_ vat: BrickLink.VatType) -> Self {
        var key = self
        key.vatType = vat
        return key
    }
}

/// The price guide of an item in a color (inspector, Add Items); choosing a price calls `setPrice`.
/// Pass `loader` to share an already-loading guide (its owner loads it); `isExpanded` folds the tables.
struct PriceGuideSection: View {
    let key: BrickLink.PriceGuide.Key?
    let condition: BrickLink.Condition
    /// The inventory's currency.
    let currencyCode: String
    /// Decimals for prices (the inventory's precision).
    var digits = 2
    var footer: LocalizedStringKey = "Choose a price to set it for this lot."
    var loader: PriceGuideLoader?
    var isExpanded: Binding<Bool>?
    let setPrice: (Double) -> Void
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.priceGuideVAT) private var vat = BrickLink.VatType.excluded
    @State private var ownLoader = PriceGuideLoader()

    private var source: PriceGuideLoader { loader ?? ownLoader }
    private var effectiveKey: BrickLink.PriceGuide.Key? { key?.applyingVAT(vat) }

    var body: some View {
        // Guides are in USD; without a rate for the inventory's currency, show (but don't apply) USD.
        let code = currencyCode
        let rate = workspace.exchangeRates.rate(for: code)
        let shownCode = rate == nil ? "USD" : code
        let source = source
        Section {
            if let isExpanded {
                DisclosureGroup("All Prices", isExpanded: isExpanded) {
                    tables(source: source, rate: rate)
                }
            } else {
                tables(source: source, rate: rate)
            }
        } header: {
            HStack {
                Text("Price Guide · \(shownCode)")
                Spacer()
                if let guide = source.guide {
                    Text(guide.lastUpdated, format: .relative(presentation: .named))
                        .font(.caption)
                        .textCase(nil)
                }
            }
        } footer: {
            if source.guide?.data.isEmpty == false, isExpanded?.wrappedValue != false {
                Text(footer)
            }
        }
        .task(id: effectiveKey) {
            if loader == nil { await ownLoader.load(effectiveKey, workspace: workspace, force: false) }
        }
    }

    @ViewBuilder
    private func tables(source: PriceGuideLoader, rate: Double?) -> some View {
        if let guide = source.guide {
            if guide.data.isEmpty {
                Text("Nobody has sold or listed this item.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(BrickLink.PriceGuide.Time.allCases, id: \.self) { time in
                    PriceGuideTable(time: time, guide: guide, condition: condition,
                                    digits: digits, rate: rate ?? 1,
                                    canSetPrice: rate != nil, setPrice: setPrice)
                }
            }
        } else if source.isLoading {
            ProgressView().frame(maxWidth: .infinity)
        }
        if let failure = source.failure {
            Label(failure, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        }
    }
}

/// Sold or current: new and used side by side, one tappable price per cell.
private struct PriceGuideTable: View {
    let time: BrickLink.PriceGuide.Time
    let guide: BrickLink.PriceGuide
    let condition: BrickLink.Condition
    let digits: Int
    let rate: Double
    let canSetPrice: Bool
    let setPrice: (Double) -> Void

    private static let priceRows: [(BrickLink.PriceGuide.PriceType, LocalizedStringKey)] = [
        (.lowest, "Lowest"), (.average, "Average"), (.quantityAverage, "Qty. Average"), (.highest, "Highest"),
    ]

    var body: some View {
        Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 4) {
            GridRow {
                Text(time == .pastSix ? "Sold, Last 6 Months" : "Currently for Sale")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                ForEach(BrickLink.Condition.allCases, id: \.self) { condition in
                    Text(condition.title)
                        .gridColumnAlignment(.trailing)
                        .font(.subheadline.weight(condition == self.condition ? .semibold : .regular))
                        .foregroundStyle(condition == self.condition ? .primary : .secondary)
                }
            }
            GridRow {
                Text("Lots").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                ForEach(BrickLink.Condition.allCases, id: \.self) { Text(guide[time, $0].lots, format: .number) }
            }
            GridRow {
                Text("Items").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                ForEach(BrickLink.Condition.allCases, id: \.self) { Text(guide[time, $0].quantity, format: .number) }
            }
            ForEach(Self.priceRows, id: \.0) { type, title in
                GridRow {
                    Text(title).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                    ForEach(BrickLink.Condition.allCases, id: \.self) { condition in
                        let value = guide.price(time, condition, type) * rate
                        if value > 0 {
                            Button { setPrice(value) } label: {
                                Text(value, format: .number.precision(.fractionLength(digits)))
                            }
                            .buttonStyle(.borderless)
                            .disabled(!canSetPrice)
                            .help("Set Price")
                        } else {
                            Text("–").foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .monospacedDigit()
        .font(.callout)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }
}

// MARK: - Relationships

/// Where the item appears, what it consists of, and its catalog relationships (molds, alternates…).
private struct Relationships: View {
    let item: BrickLink.Item
    let color: BrickLink.Color?

    private static let limit = 100

    var body: some View {
        let database = item.database
        let appearsIn = appearsInEntries
        let parts = item.consistsOf
        let matches = item.relationshipMatches

        if !appearsIn.isEmpty {
            Section {
                DisclosureGroup("Appears In (\(appearsIn.count.formatted()))") {
                    ForEach(appearsIn.prefix(Self.limit).enumerated(), id: \.offset) { _, entry in
                        entryRow(quantity: entry.quantity, item: database.items[entry.itemIndex], color: nil)
                    }
                    truncation(appearsIn.count)
                }
            }
        }
        if !parts.isEmpty {
            Section {
                DisclosureGroup("Consists Of (\(parts.count.formatted()))") {
                    ForEach(parts.prefix(Self.limit).enumerated(), id: \.offset) { _, part in
                        entryRow(quantity: part.quantity, item: database.items[part.itemIndex],
                                 color: database.colors[part.colorIndex], note: note(for: part))
                    }
                    truncation(parts.count)
                }
            }
        }
        ForEach(matches) { match in
            if let relationship = database.relationship(id: match.relationshipID) {
                Section {
                    DisclosureGroup("\(relationship.name) (\(match.itemIndexes.count.formatted()))") {
                        ForEach(match.itemIndexes.prefix(Self.limit).enumerated(), id: \.offset) { _, index in
                            entryRow(quantity: nil, item: database.items[Int(index)], color: nil)
                        }
                        truncation(match.itemIndexes.count)
                    }
                }
            }
        }
    }

    /// Entries for the lot's color, merged and sorted by quantity.
    private var appearsInEntries: [(quantity: Int, itemIndex: Int)] {
        item.appearsIn(colorIndex: color?.index).flatMap(\.entries).sorted { $0.quantity > $1.quantity }
    }

    private func note(for part: BrickLink.ConsistsOf) -> String? {
        if part.isExtra { String(localized: "Extra") } else if part.isCounterPart { String(localized: "Counterpart") } else if part.isAlternate { String(localized: "Alternate") } else { nil }
    }

    private func entryRow(quantity: Int?, item: BrickLink.Item, color: BrickLink.Color?, note: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            if let quantity {
                Text("\(quantity)×").monospacedDigit().foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(item.name).lineLimit(2)
                HStack(spacing: 4) {
                    Text(verbatim: [item.id, color?.name].compactMap { $0 }.joined(separator: " · "))
                    if let note { Text(verbatim: "· \(note)") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func truncation(_ count: Int) -> some View {
        if count > Self.limit {
            Text("And \((count - Self.limit).formatted()) more")
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
