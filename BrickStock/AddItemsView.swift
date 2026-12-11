import BrickStoreKit
import SwiftUI

/// Add Items: browse or search the catalog, pick a color (known colors first), set condition,
/// quantity and price, and add lots to the inventory. Stays open for adding many lots.
///
/// Wide: categories | results | lot details side by side. Narrow (iPhone): choosing an item pushes
/// the lot details.
struct AddItemsView: View {
    let model: InventoryViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var browser = ItemBrowserModel()
    @State private var form = AddLotForm()
    @State private var width: CGFloat = 0
    @State private var pushedItem: BrickLink.Item?
    @FocusState private var focusedField: AddLotPanel.Field?
    @Environment(Workspace.self) private var workspace

    private var isWide: Bool { width >= 760 }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Add Items")
                .navigationSubtitle(model.document.title)
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                    }
                }
                .navigationDestination(item: $pushedItem) { item in
                    AddLotPanel(model: model, item: item, form: form, focusedField: $focusedField)
                        .navigationTitle(item.id)
                }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .frame(minWidth: 360, idealWidth: 1100, minHeight: 480, idealHeight: 720)
        .presentationSizing(.fitted)
        .task { await browser.start(workspace: workspace) }
        .onChange(of: browser.selectedItem) { form.itemDidChange(browser.selectedItem, pccColors: browser.pccColorIndexes, filterColor: browser.filterColor) }
    }

    @ViewBuilder
    private var content: some View {
        if isWide {
            HStack(spacing: 0) {
                ItemBrowser(model: browser, showsCategoryList: width >= 1000) { _ in focusedField = .quantity }
                Divider()
                Group {
                    if let item = browser.selectedItem {
                        AddLotPanel(model: model, item: item, form: form, focusedField: $focusedField)
                    } else {
                        ContentUnavailableView("No Item Selected", systemImage: "square.dashed",
                                               description: Text("Search or browse the catalog, then choose an item to add."))
                    }
                }
                .frame(width: 340)
            }
        } else {
            ItemBrowser(model: browser) { item in pushedItem = item }
        }
    }
}

/// What the next added lot gets; kept while browsing so a run of similar lots is quick to add.
@MainActor @Observable
final class AddLotForm {
    var color: BrickLink.Color?
    var condition = BrickLink.Condition(rawValue: UserDefaults.standard.string(forKey: AppSettings.defaultCondition) ?? "") ?? .new
    var subCondition = BrickLink.SubCondition.complete
    var quantity = "1"
    /// What's typed; empty uses `suggestedPrice`.
    var price = ""
    /// The pricing strategy's price for the item, color and condition, once its price guide has loaded.
    var suggestedPrice: Double?
    var cost = ""
    var bulk = "1"
    var comments = ""
    var remarks = ""
    var tierQuantities = ["", "", ""]
    var tierValues = ["", "", ""]
    /// Tier values are percent off the lot price instead of fixed prices (upstream's tier type).
    var tiersArePercent = false
    var consolidates = UserDefaults.standard.bool(forKey: "addItemsConsolidates") {
        didSet { UserDefaults.standard.set(consolidates, forKey: "addItemsConsolidates") }
    }
    /// Recently added lots, newest first.
    private(set) var added: [Added] = []

    struct Added: Identifiable {
        let id = UUID()
        let lot: BrickLink.Lot
        let consolidated: Bool
        /// Lots added by parting out `lot`'s item ("Add Parts…"); `nil` when the lot itself was added.
        var partLots: Int?

        var title: LocalizedStringKey {
            if let partLots { "Parts of \(lot.itemName) (^[\(partLots) lot](inflect: true))" } else { "\(lot.quantity)× \(lot.itemName)" }
        }
    }

    /// Uses the browser's color filter if set; else keeps the chosen color if the new item comes in it; otherwise its part color code's color,
    /// its default color or "(Not Applicable)".
    func itemDidChange(_ item: BrickLink.Item?, pccColors: [Int: Int], filterColor: BrickLink.Color? = nil) {
        guard let item else { return }
        if let pcc = pccColors[item.index] {
            color = item.catalog.colors[pcc]
        } else if let filterColor {
            color = item.lotColor(preferring: filterColor)
        } else if let color, item.itemType?.hasColors == true, item.knownColorIndexes.contains(UInt16(color.index)) {
            return
        } else {
            color = item.lotColor(preferring: nil)
        }
        price = ""
    }

    static func number(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return 0 }
        return try? FloatingPointFormatStyle<Double>.number.parseStrategy.parse(trimmed)
    }

    /// Per-tier result: nil when blank/disabled, `.invalid` when that tier breaks a rule.
    enum TierState: Equatable { case off, valid(BrickLink.TierPrice), invalid }

    /// Tiers enable in order; quantities ascend and each price is below the previous one
    /// (and below the lot price), matching upstream's `checkTieredPrices`.
    var tierStates: [TierState] {
        let base = priceValue ?? 0
        var states: [TierState] = []
        var previousQty = 0
        var previousPrice = base
        var ended = false
        for i in 0 ..< 3 {
            let qtyText = tierQuantities[i].trimmingCharacters(in: .whitespaces)
            let valueText = tierValues[i].trimmingCharacters(in: .whitespaces)
            if qtyText.isEmpty && valueText.isEmpty { states.append(.off); ended = true; continue }
            guard !ended, let qty = Int(qtyText), qty > previousQty, !valueText.isEmpty,
                  let value = Self.number(valueText), value > 0 else { states.append(.invalid); ended = true; continue }
            let tierPrice = tiersArePercent ? base * (100 - value) / 100 : value
            guard value < 100 || !tiersArePercent, tierPrice > 0, tierPrice < previousPrice else {
                states.append(.invalid); ended = true; continue
            }
            states.append(.valid(.init(quantity: qty, price: tierPrice)))
            previousQty = qty
            previousPrice = tierPrice
        }
        return states
    }

    var tiersAreValid: Bool { !tierStates.contains(.invalid) }

    var quantityValue: Int? { Int(quantity.trimmingCharacters(in: .whitespaces)) }

    /// The typed price, else the suggestion (0 without one); `nil` when what's typed isn't a number.
    var priceValue: Double? {
        price.trimmingCharacters(in: .whitespaces).isEmpty ? suggestedPrice ?? 0 : Self.number(price)
    }

    func lot(for item: BrickLink.Item) -> BrickLink.Lot? {
        guard let quantity = quantityValue, quantity != 0, let price = priceValue, let cost = Self.number(cost), tiersAreValid else { return nil }
        var lot = BrickLink.Lot(item: item, color: item.lotColor(preferring: color))
        lot.condition = condition
        if item.itemType?.hasSubConditions == true { lot.subCondition = subCondition }
        lot.quantity = quantity
        lot.price = price
        lot.cost = cost
        lot.bulkQuantity = Int(bulk) ?? 1
        lot.comments = comments
        lot.remarks = remarks
        for (i, state) in tierStates.enumerated() {
            if case .valid(let tier) = state { lot.tierPrices[i] = tier }
        }
        SaleRules.current.apply(to: &lot)
        return lot
    }

    @discardableResult
    func didAdd(_ lot: BrickLink.Lot, partLots: Int? = nil) -> Added {
        let entry = Added(lot: lot, consolidated: consolidates, partLots: partLots)
        added.insert(entry, at: 0)
        if added.count > 5 { added.removeLast() }
        return entry
    }

    /// A price as typed into the Price field (locale decimals, no grouping).
    static func priceText(_ price: Double) -> String {
        price.formatted(.number.precision(.fractionLength(0 ... 3)).grouping(.never))
    }
}

/// The selected item with its color and lot fields, and the Add button.
struct AddLotPanel: View {
    let model: InventoryViewModel
    let item: BrickLink.Item
    @Bindable var form: AddLotForm
    var focusedField: FocusState<Field?>.Binding
    @State private var choosesColor = false
    @State private var showsTiers = false
    @State private var showsFullGuide = false
    @State private var partOut: PartOutView.Source?
    @State private var priceGuide = PriceGuideLoader()
    /// The last added lot, shown briefly in the bottom bar.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmation: AddLotForm.Added?
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.priceGuideVAT) private var vat = BrickLink.VatType.excluded
    @AppStorage(AppSettings.pricingStrategy) private var strategy = BrickLink.PricingStrategy()

    enum Field: Hashable {
        case quantity, price
    }

    var body: some View {
        let hasColors = item.itemType?.hasColors == true
        let lot = form.lot(for: item)
        Form {
            Section {
                VStack(spacing: 6) {
                    LotPicture(item: item, color: hasColors ? form.color : nil)
                        .frame(height: 110)
                    Text(item.name)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text(verbatim: [item.id, item.itemType?.name, item.category?.name].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
            }

            if hasColors {
                Section("Color") {
                    KnownColorPalette(item: item, selection: $form.color)
                    Button {
                        choosesColor = true
                    } label: {
                        LabeledContent {
                            Text("All Colors…")
                        } label: {
                            HStack(spacing: 6) {
                                ColorSwatch(color: form.color, size: 14)
                                Text(form.color?.name ?? String(localized: "None"))
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                    .popover(isPresented: $choosesColor) {
                        ColorChooser(catalog: item.catalog, item: item, selection: $form.color) { _ in choosesColor = false }
                            .frame(minWidth: 300, idealWidth: 320, minHeight: 360, idealHeight: 480)
                            .presentationCompactAdaptation(.sheet)
                    }
                }
            }

            Section {
                Picker(LotField.condition.title, selection: $form.condition) {
                    ForEach(BrickLink.Condition.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if item.itemType?.hasSubConditions == true {
                    Picker("Completeness", selection: $form.subCondition) {
                        ForEach(BrickLink.SubCondition.allCases.filter { $0 != .none }, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                field(LotField.quantity.title, text: $form.quantity, valid: form.quantityValue.map { $0 != 0 } ?? false)
                    .focused(focusedField, equals: .quantity)
                field(LotField.price.title, text: $form.price, valid: AddLotForm.number(form.price) != nil,
                      prompt: Text(form.suggestedPrice ?? 0,
                                   format: .currency(code: model.document.inventory.currencyCode).precision(.fractionLength(2 ... 3))))
                    .focused(focusedField, equals: .price)
                    .help(form.suggestedPrice == nil ? Text(verbatim: "")
                          : Text("Suggested by your pricing strategy (\(strategy.summary)). Type a price to use another."))
                PriceQuickPicks(guide: priceGuide.guide, condition: form.condition, price: form.price,
                                rate: workspace.exchangeRates.rate(from: "USD", to: model.document.inventory.currencyCode),
                                digits: model.priceFractionDigits, setPrice: setPrice)
                field(LotField.cost.title, text: $form.cost, valid: AddLotForm.number(form.cost) != nil)
                field(LotField.bulk.title, text: $form.bulk, valid: (Int(form.bulk) ?? 0) >= 1)
            }

            Section {
                let states = form.tierStates
                TierPricesGroup(isExpanded: $showsTiers) {
                    Picker("Tier Prices", selection: $form.tiersArePercent) {
                        Text("Fixed Price").tag(false)
                        Text("% Off").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                } row: { i in
                    TextField("Qty", text: $form.tierQuantities[i], prompt: Text("Qty"))
                    TextField(form.tiersArePercent ? "% Off" : "Price", text: $form.tierValues[i],
                              prompt: Text(form.tiersArePercent ? "% Off" : "Price"))
                } style: { i in
                    states[i] == .invalid ? Color.red : .primary
                }
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .onSubmit(add)
            } footer: {
                if showsTiers {
                    Text("Tiers are enabled in order; quantities must increase and each price must be lower than the one before.")
                }
            }

            Section {
                LabeledContent(LotField.comments.title) {
                    TextField(LotField.comments.title, text: $form.comments).labelsHidden().multilineTextAlignment(.trailing)
                }
                LabeledContent(LotField.remarks.title) {
                    TextField(LotField.remarks.title, text: $form.remarks).labelsHidden().multilineTextAlignment(.trailing)
                }
            }

            PriceGuideSection(key: guideKey, condition: form.condition,
                              currencyCode: model.document.inventory.currencyCode,
                              digits: model.priceFractionDigits,
                              footer: "Choose a price to use it for the new lot.",
                              loader: priceGuide, isExpanded: $showsFullGuide, setPrice: setPrice)

            if !form.added.isEmpty {
                Section("Recently Added") {
                    ForEach(form.added) { added in
                        HStack(spacing: 8) {
                            LotPicture(item: added.lot.item, color: added.lot.color)
                                .frame(width: 32, height: 26)
                            Text(added.title)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if added.consolidated {
                                Image(systemName: "arrow.triangle.merge")
                                    .foregroundStyle(.secondary)
                                    .help("Consolidated")
                                    .accessibilityLabel("Consolidated")
                            }
                        }
                        .font(.callout)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .safeAreaBar(edge: .bottom) { addBar(canAdd: lot != nil) }
        .sensoryFeedback(.success, trigger: form.added.first?.id) { _, new in new != nil }
        .task(id: guideKey?.applyingVAT(vat)) {
            await priceGuide.load(guideKey?.applyingVAT(vat), workspace: workspace, force: false)
        }
        .onChange(of: suggestedPrice, initial: true) { form.suggestedPrice = suggestedPrice }
        .task(id: confirmation?.id) {
            guard confirmation != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .default) { confirmation = nil }
        }
    }

    private var guideKey: BrickLink.PriceGuide.Key? { .init(item: item, color: form.color) }

    /// The strategy's price from the loaded guide (only this item and color's: the loader keeps the last one while loading).
    private var suggestedPrice: Double? {
        let code = model.document.inventory.currencyCode
        guard let guide = priceGuide.guide, guide.key == guideKey?.applyingVAT(vat),
              let rate = workspace.exchangeRates.rate(from: "USD", to: code) else { return nil }
        return strategy.price(from: guide, condition: form.condition, currencyRate: rate, currencyCode: code)
    }

    /// Pinned below the form so adding never needs scrolling: the last addition, Consolidate, and Add.
    private func addBar(canAdd: Bool) -> some View {
        VStack(spacing: 10) {
            if let confirmation {
                Label {
                    Text("Added \(Text(confirmation.title))")
                        .lineLimit(1)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .accessibilityAddTraits(.updatesFrequently)
            }
            Toggle("Consolidate with Existing Lots", isOn: $form.consolidates)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("Quantities are added to a lot of the same item, color and condition if there is one.")
            HStack {
                // Sets, minifigs and anything else with an inventory can be added as their parts instead.
                if item.hasInventory {
                    Button {
                        partOut = .item(item, color: item.itemType?.hasColors == true ? form.color : nil,
                                        condition: form.condition, consolidates: form.consolidates)
                    } label: {
                        Text("Add Parts…")
                    }
                    .fixedSize()
                    .buttonStyle(.bordered)
                    .help("Add the parts this item consists of instead of the item itself.")
                }
                Button {
                    add()
                } label: {
                    Text("Add to Inventory").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canAdd)
            }
            .controlSize(.large)
        }
        .padding()
        .sheet(item: $partOut) { source in
            PartOutView(model: model, source: source) { count in
                var lot = BrickLink.Lot(item: item, color: nil)
                lot.quantity = 0
                withAnimation(reduceMotion ? nil : .default) { confirmation = form.didAdd(lot, partLots: count) }
            }
        }
    }

    private func setPrice(_ price: Double) {
        form.price = AddLotForm.priceText(price)
    }

    private func field(_ title: String, text: Binding<String>, valid: Bool, prompt: Text? = nil) -> some View {
        LabeledContent(title) {
            TextField(title, text: text, prompt: prompt)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .foregroundStyle(valid ? .primary : Color.red)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .onSubmit(add)
        }
    }

    private func add() {
        guard let lot = form.lot(for: item) else { return }
        if model.apply(.add(lots: [lot], consolidatingWith: form.consolidates ? BrickLink.MergePolicy(everyField: .fillEmpty) : nil)) != nil {
            withAnimation(reduceMotion ? nil : .default) {
                confirmation = form.didAdd(lot)
            }
        }
    }
}

/// Under the Price field: the price guide's Avg · Qty Avg · Low for the chosen condition (sold in the last
/// six months, else current listings), tap to fill. The full guide stays further down.
private struct PriceQuickPicks: View {
    let guide: BrickLink.PriceGuide?
    let condition: BrickLink.Condition
    /// The Price field's text, to mark the pick in use.
    let price: String
    /// USD → inventory currency; nil when there is no rate (prices can't be applied).
    let rate: Double?
    let digits: Int
    let setPrice: (Double) -> Void

    private static let picks: [(BrickLink.PriceGuide.PriceType, LocalizedStringKey)] = [
        (.average, "Avg"), (.quantityAverage, "Qty Avg"), (.lowest, "Low"),
    ]

    var body: some View {
        if let guide, let rate, let time = [.recentSales, .current].first(where: { !guide[$0, condition].isEmpty }) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    source(time)
                    Spacer(minLength: 4)
                    buttons(guide: guide, time: time, rate: rate)
                }
                HStack { buttons(guide: guide, time: time, rate: rate) }
            }
            .controlSize(.small)
        }
    }

    private func source(_ time: BrickLink.PriceGuide.Time) -> some View {
        Text(time == .recentSales ? "Sold" : "For Sale")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func buttons(guide: BrickLink.PriceGuide, time: BrickLink.PriceGuide.Time, rate: Double) -> some View {
        ForEach(Self.picks, id: \.0) { type, title in
            let value = (guide.price(time, condition, type) * rate).rounded(toPlaces: digits)
            let isCurrent = value > 0 && AddLotForm.priceText(value) == price.trimmingCharacters(in: .whitespaces)
            Button { setPrice(value) } label: {
                HStack(spacing: 3) {
                    Text(title).foregroundStyle(isCurrent ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    Text(value, format: .number.precision(.fractionLength(digits))).monospacedDigit()
                }
                .lineLimit(1)
                .fixedSize()
            }
            .buttonStyle(.bordered)
            .tint(isCurrent ? .accentColor : nil)
            .disabled(value <= 0)
            .help(time == .recentSales ? "Use the six-month sold price" : "Use the current asking price")
        }
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}

/// The item's known colors as swatches, for picking one with a click or tap.
private struct KnownColorPalette: View {
    let item: BrickLink.Item
    @Binding var selection: BrickLink.Color?
    @AppStorage("colorOrder") private var order = BrickLink.ColorOrder.hue

    var body: some View {
        let colors = item.knownColors.sorted(by: order)
        if colors.isEmpty {
            Text("No known colors").foregroundStyle(.secondary)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 22, maximum: 22), spacing: 6)], spacing: 6) {
                ForEach(colors) { color in
                    Button {
                        selection = color
                    } label: {
                        ColorSwatch(color: color, size: 22)
                            .overlay {
                                if selection == color {
                                    RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(.tint, lineWidth: 2)
                                        .padding(-3)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .help(color.name)
                    .accessibilityLabel(color.name)
                    .accessibilityAddTraits(selection == color ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// "Tier Prices" disclosure group with three "Tier n" rows (quantity and price side by side);
/// shared by the Add Items panel and the lot editor.
struct TierPricesGroup<Header: View, Row: View>: View {
    @Binding var isExpanded: Bool
    @ViewBuilder let header: () -> Header
    @ViewBuilder let row: (Int) -> Row
    var style: (Int) -> Color = { _ in .primary }

    var body: some View {
        DisclosureGroup("Tier Prices", isExpanded: $isExpanded) {
            header()
            ForEach(0 ..< 3, id: \.self) { i in
                LabeledContent("Tier \(i + 1)") {
                    HStack { row(i) }
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .foregroundStyle(style(i))
                }
            }
        }
    }
}
