import BrickStoreKit
import SwiftUI

/// A bulk edit with options, previewed in place: it opens in the inspector, beside the lots, which show the proposed
/// values until Apply (a sheet would cover them; a popover invoked from a menu has nothing to point at). Plain field
/// changes (Condition, Quantity, "+10%" on prices…) are edited directly in the cells and the inspector instead.
enum EditTool: Hashable {
    case consolidate, applySuggestedPrices, setSale, tierPrices, spreadCost, changeCurrency

    /// Merging and spreading need several lots.
    var needsSeveralLots: Bool { self == .consolidate || self == .spreadCost }
}

/// A tool applied to a set of lots: the selection, or every lot when nothing was selected.
struct EditToolRequest: Identifiable {
    let id = UUID()
    let tool: EditTool
    let lots: Set<BrickLink.Lot.ID>
    let isAllLots: Bool
}

extension InventoryViewModel {
    /// Opens `tool` for `ids` (default: the selection; empty means all lots).
    func show(_ tool: EditTool, for ids: Set<BrickLink.Lot.ID>? = nil) {
        let ids = ids ?? selection
        if let first = ids.first, ids.count > 1 || !selection.contains(first) { selection = ids }
        let all = Set(document.inventory.lots.map(\.id))
        editTool = EditToolRequest(tool: tool, lots: ids.isEmpty ? all : ids.intersection(all), isAllLots: ids.isEmpty)
    }

    /// Lot ids in the table's order, then any others (filtered out) in inventory order.
    func ordered(_ ids: Set<BrickLink.Lot.ID>) -> [BrickLink.Lot.ID] {
        var result = rows.map(\.id).filter(ids.contains)
        let shown = Set(result)
        result += document.inventory.lots.map(\.id).filter { ids.contains($0) && !shown.contains($0) }
        return result
    }

    /// Orders are records of what was sold: their lots can be looked at, not changed.
    var isReadOnly: Bool {
        if case .brickLink(.order) = document.id { true } else { false }
    }

    var canEditLots: Bool { document.state == .ready && !isReadOnly }

    /// The tools that make sense for this inventory: pricing tools only where lots are priced for sale, nothing
    /// for read-only BrickLink orders and carts, merging only for wanted lists.
    var availableTools: Set<EditTool> {
        if case let .brickLink(source) = document.id {
            switch source {
            case .store: break
            case .wantedList, .allWantedLists: return [.consolidate]
            case .order, .cart: return []
            }
        }
        switch document.purpose {
        case .store: return [.consolidate, .applySuggestedPrices, .setSale, .tierPrices, .spreadCost, .changeCurrency]
        case .collection: return [.consolidate, .changeCurrency]
        case .build: return [.consolidate]
        case .purchase: return [.consolidate, .spreadCost, .changeCurrency]
        }
    }

    /// Whether `tool` can run on `ids` (default: the selection; empty means all lots).
    func canShow(_ tool: EditTool, for ids: Set<BrickLink.Lot.ID>? = nil) -> Bool {
        guard canEditLots, !document.inventory.lots.isEmpty else { return false }
        let ids = ids ?? selection
        let count = ids.isEmpty ? document.inventory.lots.count : ids.count
        return !tool.needsSeveralLots || count > 1
    }
}

// MARK: Menu

/// The bulk edits as menu items, shared by the Edit menu, the toolbar's More menu and the lots' context menu.
struct EditToolButtons: View {
    let model: InventoryViewModel?
    var ids: Set<BrickLink.Lot.ID>?

    var body: some View {
        button("Consolidate Lots…", systemImage: "arrow.triangle.merge", .consolidate)
            .keyboardShortcut("k", modifiers: [.shift, .command])
        button("Spread Cost…", systemImage: "divide", .spreadCost)
        button("Apply Suggested Prices…", systemImage: "tag", .applySuggestedPrices)
            .keyboardShortcut("g", modifiers: [.shift, .command])
        button("Set Sale Price…", systemImage: "percent", .setSale)
        button("Set Tier Prices…", systemImage: "list.number", .tierPrices)
        button("Change Currency…", systemImage: "dollarsign.arrow.trianglehead.counterclockwise.rotate.90", .changeCurrency)
    }

    @ViewBuilder
    private func button(_ title: LocalizedStringKey, systemImage: String, _ tool: EditTool) -> some View {
        if model?.availableTools.contains(tool) ?? true {
            Button(title, systemImage: systemImage) { model?.show(tool, for: ids) }
                .disabled(model?.canShow(tool, for: ids) != true)
        }
    }
}

/// The options of an open bulk edit, in the inspector.
struct EditToolView: View {
    let model: InventoryViewModel
    let request: EditToolRequest

    var body: some View {
        Group {
            switch request.tool {
            case .consolidate: ConsolidateTool(model: model, request: request)
            case .applySuggestedPrices: SuggestedPricesTool(model: model, request: request)
            case .setSale: SalePriceTool(model: model, request: request)
            case .tierPrices: TierPricesTool(model: model, request: request)
            case .spreadCost: SpreadCostTool(model: model, request: request)
            case .changeCurrency: ChangeCurrencyTool(model: model)
            }
        }
        .presentationDetents([.medium, .large])
        .id(request.id)
        .onDisappear {
            model.proposal = nil
            if case .modifying = model.subset { model.subset = nil }
        }
    }
}

// MARK: Shared panel

/// What a tool's current options would do: proposed in the lots, summarized under its options.
private struct ToolPreview {
    var preview: BrickLink.InventoryEdit.Preview
    /// Based on incomplete data (price guides not downloaded yet), so Apply stays enabled when it shows no change.
    var isEstimate = false
    var note: Text?
    /// The changes worth a look before applying, by `PriceChange.logScaledScore`.
    var notablePriceChanges: [BrickLink.PriceChange]

    init(preview: BrickLink.InventoryEdit.Preview, isEstimate: Bool = false, note: Text? = nil) {
        self.preview = preview
        self.isEstimate = isEstimate
        self.note = note
        notablePriceChanges = preview.notablePriceChanges(limit: 4)
    }
}

/// The most notable repricings among the proposed lots: picture, new price, old price and change.
private struct NotablePriceChanges: View {
    let changes: [BrickLink.PriceChange]
    let lots: [BrickLink.Lot.ID: BrickLink.Lot]
    let currencyCode: String
    let priceDigits: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notable Changes")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 8) {
                ForEach(changes) { change in
                    tile(change, lot: lots[change.id])
                }
            }
        }
        .padding(.horizontal)
        .padding(.top, 4)
        .animation(.default, value: changes)
    }

    private func tile(_ change: BrickLink.PriceChange, lot: BrickLink.Lot?) -> some View {
        let price = FloatingPointFormatStyle<Double>.Currency(code: currencyCode).precision(.fractionLength(priceDigits))
        let percent = change.pctDelta.formatted(.percent.precision(.fractionLength(0)))
        let isIncrease = change.newPrice > change.oldPrice
        return VStack(spacing: 2) {
            LotPicture(item: lot?.item, color: lot?.color)
                .frame(height: 44)
                .padding(.bottom, 4)
            Text(change.newPrice, format: price)
                .font(.callout.weight(.semibold))
            Text(change.oldPrice, format: price)
                .strikethrough()
                .font(.caption)
                .foregroundStyle(.secondary)
            Label(percent, systemImage: isIncrease ? "arrow.up" : "arrow.down")
                .labelStyle(.titleAndIcon)
                .font(.caption2.weight(.medium))
                .foregroundStyle(isIncrease ? .green : .red)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(.fill.quaternary, in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lot.map { "\($0.itemName), \($0.colorName)" } ?? "")
        .accessibilityValue(Text("\(change.oldPrice, format: price) to \(change.newPrice, format: price)"))
        .help(lot?.itemName ?? "")
        .transition(.opacity)
    }
}

/// A tool's options with Cancel and Apply, filling the inspector; while open, the lots show what Apply would do (`InventoryViewModel.proposal`).
/// Apply is disabled while the options are incomplete, the edit is impossible, or nothing would change.
private struct ToolPanel<Content: View, Options: Hashable>: View {
    let model: InventoryViewModel
    let title: LocalizedStringKey
    var applyTitle: LocalizedStringKey = "Apply"
    /// The lots the tool applies to; `nil` for the whole inventory.
    let request: EditToolRequest?
    /// The preview re-runs, debounced, when these change.
    let options: Options
    /// `nil` while the options are incomplete.
    let preview: () async throws -> ToolPreview?
    let action: () async throws -> BrickLink.InventoryEdit.Result?
    @ViewBuilder var content: Content
    @State private var isBusy = false
    @State private var state = PreviewState.pending
    @State private var hasPreviewed = false

    private enum PreviewState {
        case pending
        case incomplete
        case ready(ToolPreview)
        case failed(String)
    }

    private struct PreviewKey: Hashable {
        var options: Options
        var revision: Int
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.headline)
                .padding(.top, 14)
            Form { content }
                .formStyle(.grouped)
            if case let .ready(preview) = state, !preview.notablePriceChanges.isEmpty {
                NotablePriceChanges(changes: preview.notablePriceChanges, lots: preview.preview.proposedLots,
                                    currencyCode: preview.preview.newCurrencyCode, priceDigits: model.priceFractionDigits)
            }
            summary
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(applyTitle) { run() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canApply || isBusy)
            }
            .controlSize(.large)
            .padding([.horizontal, .bottom])
        }
        .interactiveDismissDisabled(isBusy)
        .task(id: PreviewKey(options: options, revision: model.document.revision)) { await updatePreview() }
    }

    /// Returns the inspector to the selection.
    private func dismiss() {
        model.editTool = nil
    }

    private var canApply: Bool {
        switch state {
        case .pending: true
        case .incomplete, .failed: false
        case let .ready(preview): !preview.preview.isEmpty || preview.isEstimate
        }
    }

    private func updatePreview() async {
        if hasPreviewed {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
        }
        hasPreviewed = true
        do {
            let result = try await preview()
            guard !Task.isCancelled else { return }
            state = result.map(PreviewState.ready) ?? .incomplete
            model.proposal = result?.preview
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed(error.localizedDescription)
            model.proposal = nil
        }
    }

    private func run() {
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                if let result = try await action(), result.isEmpty { model.editError = String(localized: "No lots were changed.") }
            } catch is CancellationError {
            } catch {
                model.editError = error.localizedDescription
            }
            model.proposal = nil
            dismiss()
        }
    }

    // MARK: Summary

    private var scopeCount: Int { request?.lots.count ?? model.document.inventory.lots.count }
    private var isAllLots: Bool { request?.isAllLots ?? true }

    private var summary: some View {
        VStack(spacing: 4) {
            switch state {
            case .pending, .incomplete:
                Text(scopeDescription)
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            case let .ready(preview):
                Text(changeDescription(preview))
                    .contentTransition(.numericText())
                if let note = preview.note { note }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .animation(.default, value: summaryAnimationValue)
    }

    private var summaryAnimationValue: Int {
        if case let .ready(preview) = state { preview.preview.result.changedLots } else { -1 }
    }

    private var scopeDescription: AttributedString {
        isAllLots ? AttributedString(localized: "Applies to all ^[\(scopeCount) lot](inflect: true).")
            : AttributedString(localized: "Applies to ^[\(scopeCount) selected lot](inflect: true).")
    }

    /// “Changes 42 of 120 lots · Value $310.20 → $341.22”
    private func changeDescription(_ toolPreview: ToolPreview) -> AttributedString {
        let preview = toolPreview.preview
        let changed = preview.result.changedLots
        var parts: [AttributedString] = []
        switch (changed, toolPreview.isEstimate, isAllLots) {
        case (0, true, _): break
        case (0, false, true): parts.append(AttributedString(localized: "No changes to ^[\(scopeCount) lot](inflect: true)"))
        case (0, false, false): parts.append(AttributedString(localized: "No changes to ^[\(scopeCount) selected lot](inflect: true)"))
        case (_, true, true): parts.append(AttributedString(localized: "Changes about \(changed) of ^[\(scopeCount) lot](inflect: true)"))
        case (_, true, false): parts.append(AttributedString(localized: "Changes about \(changed) of ^[\(scopeCount) selected lot](inflect: true)"))
        case (_, false, true): parts.append(AttributedString(localized: "Changes \(changed) of ^[\(scopeCount) lot](inflect: true)"))
        case (_, false, false): parts.append(AttributedString(localized: "Changes \(changed) of ^[\(scopeCount) selected lot](inflect: true)"))
        }
        let (before, after) = (preview.before, preview.after)
        if before.lots != after.lots {
            parts.append(AttributedString(localized: "Lots \(before.lots.formatted()) → \(after.lots.formatted())"))
        }
        if before.items != after.items {
            parts.append(AttributedString(localized: "Items \(before.items.formatted()) → \(after.items.formatted())"))
        }
        let currencyChanged = preview.currencyCode != preview.newCurrencyCode
        func money(_ value: Double, _ code: String) -> String { value.formatted(.currency(code: code)) }
        if currencyChanged || money(before.value, preview.currencyCode) != money(after.value, preview.newCurrencyCode) {
            parts.append(AttributedString(localized:
                "Value \(money(before.value, preview.currencyCode)) → \(money(after.value, preview.newCurrencyCode))"))
        }
        if (currencyChanged && before.cost != 0) || money(before.cost, preview.currencyCode) != money(after.cost, preview.newCurrencyCode) {
            parts.append(AttributedString(localized:
                "Cost \(money(before.cost, preview.currencyCode)) → \(money(after.cost, preview.newCurrencyCode))"))
        }
        if preview.result.skippedLots > 0 {
            parts.append(AttributedString(localized: "^[\(preview.result.skippedLots) lot](inflect: true) without price data"))
        }
        var result = AttributedString()
        for (i, part) in parts.enumerated() {
            if i > 0 { result += AttributedString(" · ") }
            result += part
        }
        return result
    }
}

extension ToolPanel {
    /// A tool whose options make one `InventoryEdit` (`nil` while incomplete), previewed off the main actor and applied with undo.
    init(model: InventoryViewModel, title: LocalizedStringKey, applyTitle: LocalizedStringKey = "Apply", request: EditToolRequest?,
         options: Options, edit: @escaping () throws -> BrickLink.InventoryEdit?, @ViewBuilder content: () -> Content) {
        self.init(model: model, title: title, applyTitle: applyTitle, request: request, options: options) {
            guard let edit = try edit() else { return nil }
            return try await ToolPreview(preview: model.document.preview(edit, scope: request?.lots))
        } action: {
            guard let edit = try edit() else { return nil }
            return try model.document.apply(edit)
        } content: {
            content()
        }
    }
}

// MARK: Consolidate

private struct ConsolidateTool: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    @State private var destination = Destination.first
    @State private var keepsEmptyLots = false
    @State private var modes: BrickLink.FieldMergeModes = {
        var modes = BrickLink.FieldMergeModes(.mergeText)
        // Consolidation adds the quantities itself.
        modes[.quantity] = .ignore
        return modes
    }()

    private enum Destination: CaseIterable {
        case first, last, highestQuantity, lowestIndex, highestIndex
        var title: LocalizedStringKey {
            switch self {
            case .first: "Highest in Current Table Sort"
            case .last: "Lowest in Current Table Sort"
            case .highestQuantity: "Highest Quantity"
            case .lowestIndex: "Lowest Original Position"
            case .highestIndex: "Highest Original Position"
            }
        }
        var value: BrickLink.ConsolidationDestination {
            switch self {
            case .first: .first
            case .last: .last
            case .highestQuantity: .highestQuantity
            case .lowestIndex: .lowestIndex
            case .highestIndex: .highestIndex
            }
        }
    }

    private static let fields: [LotField] = [.price, .cost, .tierP1, .tierP2, .tierP3, .bulk, .sale, .reserved, .comments, .remarks,
                                             .retain, .stockroom]

    var body: some View {
        ToolPanel(model: model, title: "Consolidate Lots", applyTitle: "Consolidate", request: request,
                  options: [AnyHashable(destination), keepsEmptyLots, modes]) {
            .consolidate(model.ordered(request.lots), into: destination.value, modes: modes, keepEmptyLots: keepsEmptyLots)
        } content: {
            Section {
                Picker("Keep", selection: $destination) {
                    ForEach(Destination.allCases, id: \.self) { Text($0.title) }
                }
                Toggle("Keep Merged Lots with Quantity 0", isOn: $keepsEmptyLots)
            } footer: {
                Text("Lots with the same item, color and condition are merged into one; quantities are added.")
            }
            Section("When Merging Fields") {
                ForEach(Self.fields, id: \.self) { field in
                    Picker(field.title, selection: Binding { modes[field] } set: { modes[field] = $0 }) {
                        Text("Keep Destination").tag(BrickLink.MergeMode.ignore)
                        ForEach(BrickLink.FieldMergeModes.possibleModes(for: field), id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
        }
    }
}

private extension BrickLink.MergeMode {
    var title: LocalizedStringKey {
        switch self {
        case .ignore: "Keep Destination"
        case .copy: "Use Source"
        case .merge: "Fill if Empty"
        case .mergeAverage: "Weighted Average"
        case .mergeText: "Combine Tags"
        }
    }
}

// MARK: Suggested prices

/// Sets lots to the pricing strategy's price; the strategy's options here are the defaults everywhere.
private struct SuggestedPricesTool: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.pricingStrategy) private var strategy = BrickLink.PricingStrategy()
    @AppStorage(AppSettings.priceGuideVAT) private var vat = BrickLink.VatType.excluded
    /// Lots whose price guide is downloaded, as reported by the background download; re-runs the preview.
    @State private var ready: Int?
    @State private var isDownloading = true

    var body: some View {
        ToolPanel(model: model, title: "Apply Suggested Prices", request: request,
                    options: [AnyHashable(strategy), vat, ready ?? -1, isDownloading]) {
            // Previews what's downloaded so far; the rest downloads in the background while the dialog is open.
            guard let cache = await workspace.priceGuides() else { throw CatalogUnavailable() }
            let (edit, uncached) = try await model.document.suggestedPricesEdit(
                request.lots, strategy: strategy, vatType: vat, cachedOnly: true, priceGuides: cache,
                exchangeRates: workspace.exchangeRates)
            let preview = try await model.document.preview(edit, scope: request.lots)
            let total = request.lots.count
            let note: Text? = if uncached == 0 {
                nil
            } else if isDownloading {
                Text("Downloading price guides… \(total - uncached) of \(total) lots ready.")
            } else {
                Text("No price guide could be downloaded for ^[\(uncached) lot](inflect: true).")
            }
            return ToolPreview(preview: preview, isEstimate: note != nil, note: note)
        } action: {
            guard let cache = await workspace.priceGuides() else { throw CatalogUnavailable() }
            let (edit, _) = try await model.document.suggestedPricesEdit(
                request.lots, strategy: strategy, vatType: vat, cachedOnly: false, priceGuides: cache,
                exchangeRates: workspace.exchangeRates)
            return try model.document.apply(edit)
        } content: {
            Section {
                PricingStrategyFields(strategy: $strategy, currencyCode: model.document.inventory.currencyCode)
            } header: {
                Text("Pricing Strategy")
            } footer: {
                Text("Also used by Add Items.")
            }
        }
        .task(id: vat) {
            guard let cache = await workspace.priceGuides() else { return }
            isDownloading = true
            await model.document.prefetchPriceGuides(request.lots, vatType: vat, priceGuides: cache) { ready = $0 }
            isDownloading = false
        }
    }
}

private struct CatalogUnavailable: LocalizedError {
    var errorDescription: String? { String(localized: "The catalog isn’t available.") }
}


// MARK: Sale price

/// Sets the sale percentage (the price shown struck through on BrickLink) on every lot that matches the filters; no filter
/// matches all. The filter choices are what the lots in scope actually use.
private struct SalePriceTool: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    /// Starts from the global sale (Settings > Pricing).
    @State private var percent = SaleRule.current.percent == 0 ? 10 : SaleRule.current.percent
    @State private var itemType = SaleRule.current.itemType.flatMap(\.first)
    @State private var categoryID = SaleRule.current.categoryID
    @State private var condition = SaleRule.current.conditionValue
    @State private var colorID = SaleRule.current.colorID

    private var scope: [BrickLink.Lot] { model.document.inventory.lots.filter { request.lots.contains($0.id) } }

    private var matching: Set<BrickLink.Lot.ID> {
        Set(scope.filter { lot in
            (itemType == nil || lot.itemType?.id == itemType)
                && (categoryID == nil || lot.categoryID == categoryID)
                && (condition == nil || lot.condition == condition)
                && (colorID == nil || lot.color?.id == colorID)
        }.map(\.id))
    }

    var body: some View {
        let scope = scope
        let itemTypes = Dictionary(scope.compactMap { $0.itemType }.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let categories = Dictionary(scope.filter { $0.item != nil }.map { ($0.categoryID, $0.categoryName) }, uniquingKeysWith: { a, _ in a })
        let colors = Dictionary(scope.compactMap { $0.color }.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        ToolPanel(model: model, title: "Set Sale Price", applyTitle: "Set Sale", request: request,
                  options: [AnyHashable(percent), itemType, categoryID, condition, colorID]) {
            let ids = matching
            return ids.isEmpty ? nil : .set([.sale(percent)], lots: ids)
        } content: {
            Section {
                LabeledContent("Sale (%)") {
                    TextField("", value: $percent, format: .number)
                        .multilineTextAlignment(.trailing)
                        .numberEntry()
                }
            } footer: {
                Text("Sets the sale percentage on the matching lots; their price stays as it is. 0 ends the sale.")
            }
            Section {
                filterPicker("Item Type", selection: $itemType, values: itemTypes)
                filterPicker("Category", selection: $categoryID, values: categories)
                Picker("Condition", selection: $condition) {
                    Text("Any").tag(BrickLink.Condition?.none)
                    ForEach(BrickLink.Condition.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                filterPicker("Color", selection: $colorID, values: colors)
            } header: {
                Text("Only Lots With")
            } footer: {
                Text("^[\(matching.count) lot](inflect: true) match. Leave a filter on Any to include everything.")
            }
        }
    }

    private func filterPicker<ID: Hashable>(_ title: LocalizedStringKey, selection: Binding<ID?>, values: [ID: String]) -> some View {
        Picker(title, selection: selection) {
            Text("Any").tag(ID?.none)
            ForEach(values.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }, id: \.key) {
                Text($0.value).tag(Optional($0.key))
            }
        }
    }
}

// MARK: Spread cost

private struct SpreadCostTool: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    @State private var amount = 0.0
    @State private var byWeight = false

    var body: some View {
        ToolPanel(model: model, title: "Spread Cost", request: request, options: [AnyHashable(amount), byWeight]) {
            amount > 0 ? .spreadCost(request.lots, amount: amount, byWeight: byWeight) : nil
        } content: {
            Section {
                LabeledContent("Total Cost (\(model.document.inventory.currencyCode))") {
                    TextField("", value: $amount, format: .number)
                        .multilineTextAlignment(.trailing)
                        .numberEntry()
                }
                Picker("Distribute by", selection: $byWeight) {
                    Text("Price").tag(false)
                    Text("Weight").tag(true)
                }
            } footer: {
                Text("Divides the total over the lots’ unit costs, in proportion to their price or weight.")
            }
        }
    }
}

// MARK: Tier prices

private struct TierPricesTool: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    @State private var percents = [5.0, 10.0, 15.0]

    var body: some View {
        ToolPanel(model: model, title: "Set Tier Prices", request: request, options: percents) {
            .setTierPricesRelative(request.lots, percentOff: percents)
        } content: {
            Section {
                ForEach(0 ..< 3, id: \.self) { tier in
                    LabeledContent("Tier \(tier + 1) Discount (%)") {
                        TextField("", value: $percents[tier], format: .number)
                            .multilineTextAlignment(.trailing)
                            .numberEntry()
                    }
                }
            } footer: {
                Text("Each tier price is the lot’s price less this discount. Tiers set to 0 are left alone.")
            }
        }
    }
}

// MARK: Currency

private struct ChangeCurrencyTool: View {
    let model: InventoryViewModel
    @Environment(Workspace.self) private var workspace
    @State private var code: String

    init(model: InventoryViewModel) {
        self.model = model
        _code = State(initialValue: model.document.inventory.currencyCode)
    }

    var body: some View {
        let rates = workspace.exchangeRates
        let current = model.document.inventory.currencyCode
        // The rate is part of the options so the preview updates once rates have downloaded.
        ToolPanel(model: model, title: "Change Currency", request: nil,
                  options: [AnyHashable(code), rates.crossRate(from: current, to: code)]) {
            code == current ? nil : try model.document.changeCurrencyEdit(to: code, exchangeRates: rates)
        } content: {
            Section {
                Picker("Currency", selection: $code) {
                    ForEach(Set(rates.currencyCodes).union([current]).sorted(), id: \.self) { code in
                        Text(verbatim: "\(code) – \(Locale.current.localizedString(forCurrencyCode: code) ?? code)").tag(code)
                    }
                }
            } footer: {
                Text("Converts every price and cost in the inventory from \(current) with the latest exchange rates.")
            }
        }
        .task { try? await rates.updateIfNeeded() }
    }
}
