import BrickStoreKit
import SwiftUI

/// A row of picker menus above the lot table: item type, condition, color, category, locations.
/// Each picks one value of its field among the inventory's lots; the choice is a filter token
/// in the search field (clear it there or choose Any).
struct LotFilterBar: View {
    @Bindable var model: InventoryViewModel
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.defaultTagSeparator
    @State private var values: [LotField: [Option]] = [:]

    nonisolated static let fields: [LotField] = [.itemType, .category, .condition, .color, .remarks]
    /// The remarks field is filtered by its individual locations.
    private static func title(_ field: LotField) -> String { field == .remarks ? String(localized: "Location") : field.title }

    var body: some View {
        HStack(spacing: 8) {
            Text("Filters:")
                .foregroundStyle(.secondary)
            ForEach(Self.fields, id: \.self) { field in
                let options = values[field] ?? []
                // Hide pickers with nothing to choose, unless one of its values is applied. A view fixed to one
                // location (Locations) has no Location picker.
                if options.count > 1 || selection(field).wrappedValue != nil, field != .remarks || model.location == nil {
                    picker(field, options: options)
                }
            }
            if model.hasFill { fillPicker }
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .task(id: [model.document.revision.description, separator]) {
            values = await Self.values(in: model.document.inventory, separator: separator)
        }
        .accessibilityIdentifier("LotFilterBar")
    }

    private var fillPicker: some View {
        Picker("Fill", selection: $model.fill) {
            Text("Fill").tag(InventoryViewModel.Fill?.none)
            Divider()
            ForEach(InventoryViewModel.Fill.allCases) { fill in
                Text(fill.title).tag(InventoryViewModel.Fill?.some(fill))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }

    private func picker(_ field: LotField, options: [Option]) -> some View {
        Picker(Self.title(field), selection: selection(field)) {
            Text(Self.title(field)).tag(String?.none)
            Divider()
            ForEach(options) { option in
                Text("\(field == .remarks ? FilterToken.locationName(option.value) : option.value) (\(option.count))")
                    .tag(String?.some(option.value))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
    }

    /// The value of this field's token, if any; setting replaces it. Locations are tokens of their own kind: they
    /// match one of a lot's `locations`, not text.
    private func selection(_ field: LotField) -> Binding<String?> {
        if field == .remarks {
            return Binding {
                model.tokens.first { $0.location != nil }?.location
            } set: { value in
                model.tokens.removeAll { $0.location != nil }
                if let value { model.tokens.append(FilterToken(location: value)) }
            }
        }
        return Binding {
            model.tokens.first { $0.filter.field == field && $0.filter.comparison == .is }?.filter.expression
        } set: { value in
            model.tokens.removeAll { $0.filter.field == field && $0.filter.comparison == .is }
            if let value {
                model.tokens.append(FilterToken(filter: BrickLink.Filter(field: field, comparison: .is, expression: value)))
            }
        }
    }

    struct Option: Identifiable, Sendable {
        let value: String
        let count: Int
        var id: String { value }
    }

    @concurrent
    private static func values(in inventory: BrickLink.Inventory, separator: String) async -> [LotField: [Option]] {
        let rows = inventory.rows(matching: [])
        var result: [LotField: [Option]] = [:]
        for field in fields {
            var counts: [String: Int] = [:]
            for row in rows {
                if field == .remarks {
                    let locations = row.lot.locations(separator: separator)
                    // "" is No Location: lots with empty remarks.
                    for location in locations.isEmpty ? [""] : locations { counts[location, default: 0] += 1 }
                } else {
                    let text = field.displayText(row)
                    if !text.isEmpty { counts[text, default: 0] += 1 }
                }
            }
            // No Location ("") last.
            result[field] = counts.sorted { $0.key.isEmpty != $1.key.isEmpty ? !$0.key.isEmpty
                : $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                .map { Option(value: $0.key, count: $0.value) }
        }
        return result
    }
}
