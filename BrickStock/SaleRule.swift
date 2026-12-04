import BrickStoreKit
import SwiftUI

/// The global sale: a sale percentage for every lot matching the filters (a filter left empty matches everything).
/// Lots added to an inventory (Add Items, Part Out) get it automatically; Set Sale Price applies it to existing lots.
struct SaleRule: Codable, Hashable {
    var percent = 0
    var itemType: String?
    var categoryID: UInt32?
    /// `BrickLink.Condition` raw value.
    var condition: String?
    var colorID: UInt32?

    var isOn: Bool { percent != 0 }

    var conditionValue: BrickLink.Condition? {
        get { condition.flatMap(BrickLink.Condition.init(rawValue:)) }
        set { condition = newValue?.rawValue }
    }

    func matches(_ lot: BrickLink.Lot) -> Bool {
        (itemType == nil || lot.itemType.map { String($0.id) } == itemType)
            && (categoryID == nil || lot.categoryID == categoryID)
            && (condition == nil || lot.condition == conditionValue)
            && (colorID == nil || lot.color?.id == colorID)
    }

    /// Puts the sale on `lot` if the rule is on and matches it.
    func apply(to lot: inout BrickLink.Lot) {
        if isOn, matches(lot) { lot.sale = percent }
    }

    static var current: SaleRule {
        UserDefaults.standard.string(forKey: AppSettings.saleRule).flatMap(SaleRule.init(rawValue:)) ?? SaleRule()
    }
}

extension SaleRule: RawRepresentable {
    init?(rawValue: String) {
        guard let value = try? JSONDecoder().decode(Self.self, from: Data(rawValue.utf8)) else { return nil }
        self = value
    }

    var rawValue: String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

/// Settings > Pricing: the global sale.
struct SaleRuleSection: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.saleRule) private var rule = SaleRule()
    @State private var database: BrickLink.Database?

    var body: some View {
        Section {
            LabeledContent("Sale (%)") {
                TextField("", value: $rule.percent, format: .number)
                    .multilineTextAlignment(.trailing)
                    .numberEntry()
            }
            if let database {
                Picker("Item Type", selection: $rule.itemType) {
                    Text("Any").tag(String?.none)
                    ForEach(database.itemTypes) { Text($0.name).tag(Optional(String($0.id))) }
                }
                Picker("Category", selection: $rule.categoryID) {
                    Text("Any").tag(UInt32?.none)
                    ForEach(database.categories.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                        Text($0.name).tag(Optional($0.id))
                    }
                }
                Picker("Color", selection: $rule.colorID) {
                    Text("Any").tag(UInt32?.none)
                    ForEach(database.colors.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                        Text($0.name).tag(Optional($0.id))
                    }
                }
            }
            Picker("Condition", selection: $rule.conditionValue) {
                Text("Any").tag(BrickLink.Condition?.none)
                ForEach(BrickLink.Condition.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
        } header: {
            Text("Sale")
        } footer: {
            Text("Lots you add that match all of these filters get this sale percentage automatically; a filter set to Any matches everything. 0 turns it off. Set Sale Price applies it to lots already in an inventory.")
        }
        .task { database = await workspace.loadedDatabase() }
    }
}
