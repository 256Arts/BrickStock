import BrickStoreKit
import SwiftUI

// MARK: - Strategy

nonisolated extension BrickLink.PriceGuide.Time {
    var title: String {
        self == .pastSix ? String(localized: "Sold, Past 6 Months") : String(localized: "Currently for Sale")
    }
}

nonisolated extension BrickLink.PriceGuide.PriceType {
    var title: String {
        switch self {
        case .lowest: String(localized: "Minimum")
        case .average: String(localized: "Average")
        case .quantityAverage: String(localized: "Quantity Average")
        case .highest: String(localized: "Maximum")
        }
    }
}

nonisolated extension BrickLink.PricingStrategy.Rounding {
    /// `currencyCode` decides whether “9¢” makes sense: only currencies whose minor unit is written as a cent.
    func title(currencyCode: String) -> String {
        switch self {
        case .exact: String(localized: "None")
        case .minorUnit: String(localized: "Nearest Cent")
        case .roundNumber: String(localized: "Round Numbers")
        case .endingInNine:
            ["USD", "CAD", "AUD", "NZD", "HKD", "SGD", "MXN"].contains(currencyCode.uppercased())
                ? String(localized: "Ending in 9¢") : String(localized: "Ending in 9")
        case .endingInFourOrNine: String(localized: "Round Numbers Ending in 4 or 9")
        }
    }
}

nonisolated extension BrickLink.PricingStrategy {
    /// “Sold, Past 6 Months · Quantity Average · +10%”
    var summary: String {
        var parts = [time.title, price.title]
        if adjustment != 0 {
            parts.append((adjustment / 100).formatted(.percent.sign(strategy: .always()).precision(.fractionLength(0 ... 1))))
        }
        if minimumPrice > 0 {
            parts.append(String(localized: "At least \(minimumPrice.formatted(.number.precision(.fractionLength(2 ... 3))))"))
        }
        return parts.joined(separator: " · ")
    }
}

/// The pricing strategy's options, shared by Settings > Pricing and Apply Suggested Prices.
struct PricingStrategyFields: View {
    @Binding var strategy: BrickLink.PricingStrategy
    /// The currency the prices are in (names the rounding patterns).
    var currencyCode: String

    var body: some View {
        Picker("Based on", selection: $strategy.time) {
            ForEach(BrickLink.PriceGuide.Time.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Picker("Price", selection: $strategy.price) {
            ForEach(BrickLink.PriceGuide.PriceType.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        LabeledContent("Adjust By") {
            HStack {
                TextField("Adjust By", value: $strategy.adjustment, format: .number.precision(.fractionLength(0 ... 1)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .numberEntry()
                Text(verbatim: "%").foregroundStyle(.secondary)
                Stepper("Adjust By", value: $strategy.adjustment, in: -90 ... 900, step: 5)
                    .labelsHidden()
            }
        }
        Picker("Rounding", selection: $strategy.rounding) {
            ForEach(BrickLink.PricingStrategy.Rounding.allCases, id: \.self) { Text($0.title(currencyCode: currencyCode)).tag($0) }
        }
        Toggle("Exclude Lots with Comments", isOn: $strategy.excludesCommentedLots)
        LabeledContent("Minimum Price") {
            // 0 shows as "None".
            TextField("Minimum Price", value: Binding { strategy.minimumPrice > 0 ? strategy.minimumPrice : nil }
                                                set: { strategy.minimumPrice = max(0, $0 ?? 0) },
                      format: .number.precision(.fractionLength(0 ... 3)), prompt: Text("None"))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .numberEntry()
        }
        .onChange(of: strategy.minimumPrice) { if strategy.minimumPrice < 0 || !strategy.minimumPrice.isFinite { strategy.minimumPrice = 0 } }
        .onChange(of: strategy.adjustment) { if !strategy.adjustment.isFinite { strategy.adjustment = 0 } }
    }
}

extension View {
    @ViewBuilder func numberEntry() -> some View {
        #if os(iOS)
        keyboardType(.decimalPad)
        #else
        self
        #endif
    }
}

// MARK: - Market check

extension InventoryViewModel {
    /// How far (percent) a price may be from the suggested one before it's flagged.
    static let marketCheckThreshold = 25

    /// Whether this inventory gets a market check: Store inventories.
    var checksMarket: Bool {
        document.purpose == .store && document.state == .ready
    }

    /// Re-runs the market check from the cached price guides (off the main actor).
    func updateMarketCheck(strategy: BrickLink.PricingStrategy, vatType: BrickLink.VatType, workspace: Workspace) async {
        guard checksMarket else { marketCheck = nil; return }
        guard let cache = await workspace.priceGuides() else { return }
        let check = await document.marketCheck(strategy: strategy, threshold: Double(Self.marketCheckThreshold), vatType: vatType,
                                               priceGuides: cache, exchangeRates: workspace.exchangeRates)
        guard !Task.isCancelled else { return }
        marketCheck = check
    }
}

/// Keeps `InventoryViewModel.marketCheck` current as lots, the strategy or exchange rates change.
private struct MarketCheckUpdater: ViewModifier {
    let model: InventoryViewModel
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.pricingStrategy) private var strategy = BrickLink.PricingStrategy()
    @AppStorage(AppSettings.priceGuideVAT) private var vat = BrickLink.VatType.excluded
    @State private var hasChecked = false

    private struct Inputs: Hashable {
        var revision: Int
        var purpose: BrickLink.InventoryPurpose
        var strategy: BrickLink.PricingStrategy
        var vat: BrickLink.VatType
        var rate: Double?
    }

    func body(content: Content) -> some View {
        let document = model.document
        content.task(id: Inputs(revision: document.revision, purpose: document.purpose, strategy: strategy,
                                vat: vat, rate: workspace.exchangeRates.rate(for: document.inventory.currencyCode))) {
            // Typing a run of prices shouldn't re-check after every one.
            if hasChecked {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
            }
            hasChecked = true
            await model.updateMarketCheck(strategy: strategy, vatType: vat, workspace: workspace)
        }
    }
}

extension View {
    func marketCheck(_ model: InventoryViewModel) -> some View { modifier(MarketCheckUpdater(model: model)) }
}

/// The status bar's market hint: “14 lots priced below market · Show”, then Apply Suggested Prices for them.
struct MarketCheckStatusView: View {
    let model: InventoryViewModel

    var body: some View {
        let check = model.marketCheck ?? BrickLink.MarketCheck()
        let flagged = check.flaggedLots
        let isShowing = Self.isShowingFlagged(model)
        HStack(spacing: 6) {
            if flagged.isEmpty {
                Label("All lots priced", systemImage: "checkmark.circle")
            } else {
                Label {
                    Text(message(check))
                } icon: {
                    Image(systemName: "tag").foregroundStyle(.orange)
                }
            }
            Button(isShowing ? "Show All" : "Show") {
                model.subset = isShowing ? nil : .priceCheck(flagged)
            }
            .buttonStyle(.borderless)
            if isShowing, !flagged.isEmpty {
                Button("Apply Suggested Prices…") { model.show(.applySuggestedPrices, for: flagged) }
                    .buttonStyle(.borderless)
                    .disabled(!model.canEditLots)
            }
        }
    }

    private func message(_ check: BrickLink.MarketCheck) -> AttributedString {
        let total = check.flags.count
        let below = check.count(.belowMarket), above = check.count(.aboveMarket), unpriced = check.count(.noPrice)
        return switch total {
        case below: AttributedString(localized: "^[\(total) lot](inflect: true) priced below market")
        case above: AttributedString(localized: "^[\(total) lot](inflect: true) priced above market")
        case unpriced: AttributedString(localized: "^[\(total) lot](inflect: true) without a price")
        default: AttributedString()
        }
    }

    private static func isShowingFlagged(_ model: InventoryViewModel) -> Bool {
        if case .priceCheck = model.subset { true } else { false }
    }

    /// Whether there's anything to show (the status bar adds a separator after it).
    static func isShown(for model: InventoryViewModel) -> Bool {
        isShowingFlagged(model)
    }
}

/// “Modifying 14 lots · Show” in orange while a bulk edit is open in the inspector.
struct ModifyingStatusView: View {
    let model: InventoryViewModel

    static func isShown(for model: InventoryViewModel) -> Bool { model.editTool != nil }

    var body: some View {
        if let request = model.editTool {
            let isShowing: Bool = if case .modifying = model.subset { true } else { false }
            HStack(spacing: 6) {
                Label("Modifying ^[\(request.lots.count) lot](inflect: true)", systemImage: "pencil.circle")
                    .foregroundStyle(.orange)
                Button(isShowing ? "Show All" : "Show") {
                    model.subset = isShowing ? nil : .modifying(request.lots)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

// MARK: - Inspector

/// “Suggested $0.12 — Use” for one lot, with how far its price is off; from the loaded price guide.
struct SuggestedPriceSection: View {
    let model: InventoryViewModel
    let lot: BrickLink.Lot
    let guide: BrickLink.PriceGuide?
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.pricingStrategy) private var strategy = BrickLink.PricingStrategy()

    var body: some View {
        let code = model.document.inventory.currencyCode
        if let rate = workspace.exchangeRates.rate(for: code),
           let suggested = strategy.price(from: guide, condition: lot.condition, currencyRate: rate, currencyCode: code) {
            let deviation = model.checksMarket && !(strategy.excludesCommentedLots && !lot.comments.isEmpty)
                ? BrickLink.MarketCheck.deviation(price: lot.price, suggested: suggested,
                                                  threshold: Double(InventoryViewModel.marketCheckThreshold)) : nil
            let isCurrent = abs(suggested - lot.price) < 0.0005
            Section {
                LabeledContent("Suggested") {
                    HStack {
                        Text(suggested, format: .currency(code: code).precision(.fractionLength(2 ... 3)))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                        Button("Use") { model.setNumber(suggested, field: .price, for: [lot.id]) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isCurrent || !model.canEditLots)
                    }
                }
                if let deviation {
                    Label(deviationText(deviation, suggested: suggested), systemImage: "tag")
                        .foregroundStyle(.orange)
                }
            } footer: {
                Text(strategy.summary)
            }
        }
    }

    private func deviationText(_ deviation: BrickLink.MarketCheck.Deviation, suggested: Double) -> String {
        let percent = (abs(lot.price - suggested) / suggested).formatted(.percent.precision(.fractionLength(0)))
        return switch deviation {
        case .noPrice: String(localized: "This lot has no price.")
        case .belowMarket: String(localized: "Priced \(percent) below the suggested price.")
        case .aboveMarket: String(localized: "Priced \(percent) above the suggested price.")
        }
    }
}
