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
    private static func usesCents(_ currencyCode: String) -> Bool {
        ["USD", "CAD", "AUD", "NZD", "HKD", "SGD", "MXN"].contains(currencyCode.uppercased())
    }

    /// 1 for yen, 0.01 for euros, 0.001 for dinars.
    private static func minorUnit(_ currencyCode: String) -> Double {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        return pow(10, -Double(formatter.maximumFractionDigits))
    }

    func title(currencyCode: String) -> String {
        switch self {
        case .exact: String(localized: "None")
        case .minorUnit:
            Self.usesCents(currencyCode) ? String(localized: "Nearest Cent")
                : String(localized: "Nearest \(Self.minorUnit(currencyCode).formatted())")
        case .roundNumber: String(localized: "Round Numbers")
        case .endingInFourOrNine: String(localized: "Round Ending in 4 or 9")
        case .endingInFiveOrZero: String(localized: "Round Ending in 5 or 0")
        case .endingInNine:
            Self.usesCents(currencyCode)
                ? String(localized: "Ending in 9¢") : String(localized: "Ending in 9")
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

/// “Modifying 14 lots · Show” in orange while a bulk edit is open in the inspector.
struct ModifyingStatusView: View {
    let model: InventoryViewModel

    static func isShown(for model: InventoryViewModel) -> Bool { model.editTool != nil }

    var body: some View {
        if let request = model.editTool {
            let isShowing: Bool = if case .modifying = model.subset { true } else { false }
            // Only lots the open edit would actually change (a lot already at the new value doesn't count).
            let changed: Set<BrickLink.Lot.ID> = model.proposal.map {
                request.lots.intersection(Set($0.proposedLots.keys).union($0.removedLots))
            } ?? request.lots
            HStack(spacing: 6) {
                Label {
                    Text("Modifying ^[\(changed.count) lot](inflect: true)")
                } icon: {
                    Image(systemName: "circle.fill").imageScale(.small)
                }
                .foregroundStyle(.orange)
                Button(isShowing ? "Show All" : "Show") {
                    model.subset = isShowing ? nil : .modifying(changed)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

// MARK: - Inspector

/// “Suggested $0.12 — Use” for one lot, from the loaded price guide.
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
            } footer: {
                Text(strategy.summary)
            }
        }
    }
}
