import BrickStoreKit
import SwiftUI

/// A bulk edit with options, previewed in place: it opens in the inspector, beside the lots, which show the proposed
/// values until Apply (a sheet would cover them; a popover invoked from a menu has nothing to point at). Plain field
/// changes (Condition, Quantity, "+10%" on prices…) are edited directly in the cells and the inspector instead.
enum EditTool: Hashable {
    case consolidate, applySuggestedPrices, setSale, doorbusters, tierPrices, spreadCost, changeCurrency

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

    /// Opens the "As I Go" consolidation walk for `ids` (default: the selection; empty means all lots).
    func showConsolidationWalk(for ids: Set<BrickLink.Lot.ID>? = nil) {
        let ids = ids ?? selection
        let all = Set(document.inventory.lots.map(\.id))
        consolidationWalk = EditToolRequest(tool: .consolidate, lots: ids.isEmpty ? all : ids.intersection(all), isAllLots: ids.isEmpty)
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
        case .store: return [.consolidate, .applySuggestedPrices, .setSale, .doorbusters, .tierPrices, .spreadCost, .changeCurrency]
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
        if model?.availableTools.contains(.consolidate) ?? true {
            Menu("Consolidate Lots", systemImage: "arrow.triangle.merge") {
                Button("Instantly…", systemImage: "bolt") { model?.show(.consolidate, for: ids) }
                    .keyboardShortcut("k", modifiers: [.shift, .command])
                Button("As I Go…", systemImage: "figure.walk") { model?.showConsolidationWalk(for: ids) }
            }
            .disabled(model?.canShow(.consolidate, for: ids) != true)
        }
        button("Spread Cost…", systemImage: "divide", .spreadCost)
        button("Apply Suggested Prices…", systemImage: "tag", .applySuggestedPrices)
            .keyboardShortcut("g", modifiers: [.shift, .command])
        button("Apply Sale Prices…", systemImage: "percent", .setSale)
        button("Doorbuster Sales…", systemImage: "flame", .doorbusters)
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
            case .setSale: SalePricesTool(model: model, request: request)
            case .doorbusters: DoorbustersTool(model: model, request: request)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        .animation(reduceMotion ? nil : .default, value: changes)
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

/// The whole inventory's value before and after an edit: a green up or red down arrow, the difference and the percentage.
private struct ValueChangeLabel: View {
    let preview: BrickLink.InventoryEdit.Preview

    var body: some View {
        let before = preview.before.value, after = preview.after.value
        let difference = after - before
        if preview.currencyCode == preview.newCurrencyCode, abs(difference) >= 0.0005 {
            let isUp = difference > 0
            let amount = difference.formatted(.currency(code: preview.newCurrencyCode).sign(strategy: .always()))
            let percent = before > 0 ? (difference / before).formatted(.percent.sign(strategy: .always()).precision(.fractionLength(1))) : nil
            Label(percent.map { "\(amount) (\($0))" } ?? amount, systemImage: isUp ? "arrow.up" : "arrow.down")
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(isUp ? .green : .red)
                .padding(.horizontal)
                .padding(.top, 4)
                .accessibilityLabel(Text("Store value \(isUp ? "up" : "down") \(amount)"))
        }
    }
}

/// A tool's options with Cancel and Apply, filling the inspector; while open, the lots show what Apply would do (`InventoryViewModel.proposal`).
/// Apply is disabled while the options are incomplete, the edit is impossible, or nothing would change.
private struct ToolPanel<Content: View, Options: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: InventoryViewModel
    let title: LocalizedStringKey
    var applyTitle: LocalizedStringKey = "Apply"
    /// Shows how the whole inventory's value changes (up/down arrow, difference and percentage).
    var showsValueChange = false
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
            if showsValueChange, case let .ready(preview) = state {
                ValueChangeLabel(preview: preview.preview)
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
        .animation(reduceMotion ? nil : .default, value: summaryAnimationValue)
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

/// Which lot of each group survives a consolidation.
enum ConsolidateDestinationChoice: CaseIterable, Hashable {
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
        case .first: .firstGiven
        case .last: .lastGiven
        case .highestQuantity: .largestQuantity
        case .lowestIndex: .earliestInInventory
        case .highestIndex: .latestInInventory
        }
    }
}

/// The options of a consolidation, shared by the inspector tool and the "As I Go" walk's options popover.
struct ConsolidateOptions: View {
    @Binding var destination: ConsolidateDestinationChoice
    @Binding var keepsEmptyLots: Bool
    @Binding var modes: BrickLink.MergePolicy
    /// The walk picks the lot to keep itself (the one in the drawer that most needs it).
    var choosesDestination = true

    /// Merge modes: the least lossy for each field, with prices left alone unless asked (Average); `keepsLocations` combines
    /// the remarks (storage locations). Quantities are always added up by the consolidation itself.
    static func defaultModes(keepsLocations: Bool) -> BrickLink.MergePolicy {
        var modes = BrickLink.MergePolicy.combining
        // Consolidating moves stock; it leaves prices alone unless asked.
        for field: LotField in [.price, .cost, .tierP1, .tierP2, .tierP3] { modes[field] = .keep }
        if !keepsLocations { modes[.remarks] = .keep }
        return modes
    }

    private static let fields: [LotField] = [.price, .cost, .tierP1, .tierP2, .tierP3, .bulk, .sale, .reserved, .comments, .remarks,
                                             .retain, .stockroom]

    var body: some View {
        Section {
            if choosesDestination {
                Picker("Keep", selection: $destination) {
                    ForEach(ConsolidateDestinationChoice.allCases, id: \.self) { Text($0.title) }
                }
            }
            Toggle("Keep Merged Lots with Quantity 0", isOn: $keepsEmptyLots)
        } footer: {
            Text(choosesDestination ? "Lots with the same item, color and condition are merged into one; quantities are added."
                 : "Parts move out of drawers that are mostly the other condition first, then out of the fullest drawers.")
        }
        Section("When Merging Fields") {
            ForEach(Self.fields, id: \.self) { field in
                Picker(field.title, selection: Binding { modes[field] } set: { modes[field] = $0 }) {
                    ForEach(BrickLink.MergePolicy.supportedModes(for: field), id: \.self) {
                        Text($0.title(for: field.mergeKind)).tag($0)
                    }
                }
            }
        }
    }
}

private struct ConsolidateTool: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    @State private var destination = ConsolidateDestinationChoice.first
    @State private var keepsEmptyLots = false
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.tagSeparator
    @State private var modes = ConsolidateOptions.defaultModes(keepsLocations: true)
    @AppStorage(AppSettings.pricingStrategy) private var strategy = BrickLink.PricingStrategy()

    var body: some View {
        ToolPanel(model: model, title: "Consolidate Lots", applyTitle: "Consolidate", request: request,
                  options: [AnyHashable(destination), keepsEmptyLots, modes, separator]) {
            var modes = modes
            modes.tagSeparator = separator
            modes.rounding = strategy.rounding
            modes.currencyCode = model.document.inventory.currencyCode
            return .consolidate(lots: model.ordered(request.lots), into: destination.value, policy: modes, keepEmptyLots: keepsEmptyLots)
        } content: {
            ConsolidateOptions(destination: $destination, keepsEmptyLots: $keepsEmptyLots, modes: $modes)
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
        ToolPanel(model: model, title: "Apply Suggested Prices", showsValueChange: true, request: request,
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


// MARK: Sale prices

/// Puts the global sales (Settings > Pricing) on the lots in scope; lots no sale matches are left alone.
private struct SalePricesTool: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    @AppStorage(SaleRules.key) private var sales = SaleRules()

    var body: some View {
        ToolPanel(model: model, title: "Apply Sale Prices", applyTitle: "Apply", request: request, options: sales) {
            guard !sales.rules.isEmpty else { return nil }
            let sales = sales
            return model.document.updateEdit(request.lots, actionName: String(localized: "Apply Sale Prices")) { sales.apply(to: &$0) }
        } content: {
            Section {
                if sales.rules.isEmpty {
                    Text("No sales yet. Add them in Settings > Pricing.")
                } else {
                    ForEach(sales.rules) { Text(summary(of: $0)) }
                }
            } header: {
                Text("Sales")
            } footer: {
                Text("Each lot gets the first sale that matches it. Lots that match none keep theirs.")
            }
        }
    }

    private func summary(of rule: SaleRule) -> String {
        let filters = [rule.itemType.map { "Type \($0)" }, rule.categoryID.map { _ in "category" }, rule.condition?.capitalized,
                       rule.colorID.map { _ in "color" }].compactMap { $0 }
        return "\(rule.percent)%" + (filters.isEmpty ? "" : " · " + filters.joined(separator: ", "))
    }
}

// MARK: Doorbusters

/// A rotating handful of random lots over a minimum price, put on a bigger sale to bring customers in. Apply again
/// (or Shuffle first) to rotate: lots still at the doorbuster percentage that aren't picked again go back to their
/// regular sale (the global sales, else none).
private struct DoorbustersTool: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    @AppStorage(SaleRules.key) private var sales = SaleRules()
    @AppStorage("doorbusters.lotPercent") private var lotPercent = 5
    @AppStorage("doorbusters.percent") private var percent = 30
    @AppStorage("doorbusters.minimumPrice") private var minimumPrice = 1.0
    @State private var seed = UInt64.random(in: .min ... .max)

    var body: some View {
        ToolPanel(model: model, title: "Doorbuster Sales", applyTitle: "Apply", request: request,
                  options: [AnyHashable(lotPercent), percent, minimumPrice, seed, sales]) {
            guard lotPercent > 0, percent != 0 else { return nil }
            let picks = picks(), percent = percent, sales = sales
            return model.document.updateEdit(request.lots, actionName: String(localized: "Doorbuster Sales")) { lot in
                if picks.contains(lot.id) {
                    lot.sale = min(max(percent, 0), 99)
                } else if lot.sale == percent {
                    lot.sale = sales.percent(for: lot) ?? 0
                }
            }
        } content: {
            Section {
                LabeledContent("Minimum Item Price (\(model.document.inventory.currencyCode))") {
                    TextField("", value: $minimumPrice, format: .number)
                        .multilineTextAlignment(.trailing)
                        .numberEntry()
                }
                LabeledContent("% of Lots") {
                    TextField("", value: $lotPercent, format: .number)
                        .multilineTextAlignment(.trailing)
                        .numberEntry()
                }
                LabeledContent("Sale %") {
                    TextField("", value: $percent, format: .number)
                        .multilineTextAlignment(.trailing)
                        .numberEntry()
                }
                Button("Shuffle", systemImage: "shuffle") { seed = .random(in: .min ... .max) }
            } footer: {
                Text("Picks random lots priced at or above the minimum and puts them on sale. Apply again whenever you want to rotate them.")
            }
        }
    }

    /// The lots on sale this round: a stable function of the seed, so the preview and Apply agree.
    private func picks() -> Set<BrickLink.Lot.ID> {
        let lots = model.document.inventory.lots
            .filter { request.lots.contains($0.id) && $0.status != .exclude && $0.quantity > 0 && $0.price >= minimumPrice }
            .map(\.id)
            .sorted { $0.uuidString < $1.uuidString }
        var generator = SeededGenerator(state: seed)
        // A percentage of the lots that qualify, at least one.
        let count = lots.isEmpty || lotPercent <= 0 ? 0 : min(lots.count, max(1, Int((Double(lots.count) * Double(lotPercent) / 100).rounded())))
        return Set(lots.shuffled(using: &generator).prefix(count))
    }
}

/// SplitMix64: the same seed always gives the same shuffle.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: Spread cost

private struct SpreadCostTool: View {
    let model: InventoryViewModel
    let request: EditToolRequest
    @State private var amount = 0.0
    @State private var share = BrickLink.CostShare.value

    var body: some View {
        ToolPanel(model: model, title: "Spread Cost", request: request, options: [AnyHashable(amount), share]) {
            amount > 0 ? .spreadCost(amount: amount, lots: request.lots, share: share) : nil
        } content: {
            Section {
                LabeledContent("Total Cost (\(model.document.inventory.currencyCode))") {
                    TextField("", value: $amount, format: .number)
                        .multilineTextAlignment(.trailing)
                        .numberEntry()
                }
                Picker("Distribute by", selection: $share) {
                    Text("Price").tag(BrickLink.CostShare.value)
                    Text("Weight").tag(BrickLink.CostShare.weight)
                    Text("Quantity").tag(BrickLink.CostShare.quantity)
                }
            } footer: {
                Text("Divides the total over the lots’ unit costs, in proportion to their price, weight or quantity.")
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
            let tiers: [(LotField, Double)] = zip([LotField.tierP1, .tierP2, .tierP3], percents).filter { $0.1 != 0 }
            guard !tiers.isEmpty else { return nil }
            // Each tier price is the lot's price less its discount.
            return .group(edits: tiers.map { field, percent in
                .modify(field: field, operation: .relative(to: .price, percent: -percent), lots: request.lots)
            }, name: String(localized: "Set Tier Prices"))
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
                  options: [AnyHashable(code), rates.rate(from: current, to: code)]) {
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
        .task { try? await rates.refreshIfStale() }
    }
}

private extension LotField {
    var mergeKind: BrickLink.MergeKind { BrickLink.MergePolicy.kind(of: self) ?? .choice }
}
