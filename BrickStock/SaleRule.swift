import BrickStoreKit
import SwiftUI

/// One global sale: a sale percentage for every lot matching the filters (a filter left empty matches everything).
nonisolated struct SaleRule: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var percent = 10
    /// The BrickLink item type code.
    var itemType: String?
    var categoryID: UInt32?
    /// "new" or "used".
    var condition: String?
    var colorID: UInt32?

    func matches(_ lot: BrickLink.Lot) -> Bool {
        let lotCondition: String? = switch lot.condition {
        case .new: "new"
        case .used: "used"
        case .any: nil
        }
        return (itemType == nil || lot.itemType.map { String($0.id) } == itemType)
            && (categoryID == nil || lot.categoryID == categoryID)
            && (condition == nil || lotCondition == condition)
            && (colorID == nil || lot.color?.id == colorID)
    }
}

/// The global sales, in order: a lot gets the percentage of the first rule it matches (put specific rules first).
/// Lots added to an inventory (Add Items, Part Out) get it automatically; Apply Sale Prices does the same for existing lots.
/// Stored as one JSON `@AppStorage` value.
nonisolated struct SaleRules: Hashable, Sendable {
    var rules: [SaleRule] = []

    /// The percentage `lot` gets, if a rule matches.
    func percent(for lot: BrickLink.Lot) -> Int? {
        rules.first { $0.matches(lot) }?.percent
    }

    /// Puts the matching rule's sale on `lot`.
    func apply(to lot: inout BrickLink.Lot) {
        if let percent = percent(for: lot), percent != 0, lot.sale != percent { lot.sale = percent }
    }

    static let key = "pricing.saleRules"

    static var current: SaleRules {
        UserDefaults.standard.string(forKey: key).flatMap(SaleRules.init(rawValue:)) ?? SaleRules()
    }
}

// The coding is of the plain array, so `rawValue` doesn't encode `SaleRules` through itself.
nonisolated extension SaleRules: RawRepresentable {
    init?(rawValue: String) {
        guard let rules = try? JSONDecoder().decode([SaleRule].self, from: Data(rawValue.utf8)) else { return nil }
        self.rules = rules
    }

    var rawValue: String {
        (try? JSONEncoder().encode(rules)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}

/// Settings > Pricing: the global sales.
struct SaleRulesSections: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage(SaleRules.key) private var sales = SaleRules()
    @State private var database: BrickLink.Database?

    var body: some View {
        ForEach($sales.rules) { $rule in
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
                Picker("Condition", selection: $rule.condition) {
                    Text("Any").tag(String?.none)
                    Text("New").tag(Optional("new"))
                    Text("Used").tag(Optional("used"))
                }
            } header: {
                header(for: rule)
            }
        }
        Section {
            Button("Add Sale", systemImage: "plus") { withAnimation { sales.rules.append(SaleRule()) } }
        } header: {
            if sales.rules.isEmpty { Text("Sales") }
        } footer: {
            Text("Lots you add get the sale of the first one above that matches all its filters; a filter set to Any matches everything, so put specific sales first. Apply Sale Prices in the Edit menu does the same for lots already in an inventory.")
        }
        .task { database = await workspace.loadedDatabase() }
    }

    private func header(for rule: SaleRule) -> some View {
        let index = sales.rules.firstIndex { $0.id == rule.id } ?? 0
        return HStack {
            Text("Sale \(index + 1)")
            Spacer()
            Menu("Sale Options", systemImage: "ellipsis.circle") {
                Button("Move Up", systemImage: "arrow.up") {
                    withAnimation { sales.rules.move(fromOffsets: [index], toOffset: index - 1) }
                }
                .disabled(index == 0)
                Button("Move Down", systemImage: "arrow.down") {
                    withAnimation { sales.rules.move(fromOffsets: [index], toOffset: index + 2) }
                }
                .disabled(index == sales.rules.count - 1)
                Button("Delete", systemImage: "trash", role: .destructive) {
                    withAnimation { sales.rules.removeAll { $0.id == rule.id } }
                }
            }
            .labelStyle(.iconOnly)
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}
