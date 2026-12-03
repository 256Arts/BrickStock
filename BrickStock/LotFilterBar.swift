import BrickStoreKit
import SwiftUI

/// A row of picker menus above the lot table: item type, condition, color, category, remarks.
/// Each picks one value of its field among the inventory's lots; the choice is a filter token
/// in the search field (clear it there or choose Any).
struct LotFilterBar: View {
    @Bindable var model: InventoryViewModel
    @State private var values: [LotField: [String]] = [:]

    nonisolated static let fields: [LotField] = [.itemType, .condition, .color, .category, .remarks]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Self.fields, id: \.self) { field in
                let options = values[field] ?? []
                // Hide pickers with nothing to choose, unless one of its values is applied.
                if options.count > 1 || selection(field).wrappedValue != nil {
                    picker(field, options: options)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .task(id: model.document.revision) {
            values = await Self.values(in: model.document.inventory)
        }
        .accessibilityIdentifier("LotFilterBar")
    }

    private func picker(_ field: LotField, options: [String]) -> some View {
        Picker(field.title, selection: selection(field)) {
            Text("Any \(field.title)").tag(String?.none)
            Divider()
            ForEach(options, id: \.self) { Text($0).tag(String?.some($0)) }
        }
        .pickerStyle(.menu)
        .fixedSize()
    }

    /// The value of this field's token, if any; setting replaces it.
    private func selection(_ field: LotField) -> Binding<String?> {
        Binding {
            model.tokens.first { $0.filter.field == field && $0.filter.comparison == .is }?.filter.expression
        } set: { value in
            model.tokens.removeAll { $0.filter.field == field && $0.filter.comparison == .is }
            if let value {
                model.tokens.append(FilterToken(filter: BrickLink.Filter(field: field, comparison: .is, expression: value)))
            }
        }
    }

    @concurrent
    private static func values(in inventory: BrickLink.Inventory) async -> [LotField: [String]] {
        let rows = inventory.rows(matching: [])
        var result: [LotField: [String]] = [:]
        for field in fields {
            let texts = Set(rows.lazy.map { field.displayText($0) }.filter { !$0.isEmpty })
            result[field] = texts.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        return result
    }
}
