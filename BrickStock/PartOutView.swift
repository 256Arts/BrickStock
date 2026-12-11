import BrickStoreKit
import SwiftUI

/// Parts out a set, minifig or anything else with an inventory: its parts with the options that matter for it,
/// listed as they'd be added. Add Items' "Add Parts…" adds them; the lots' "Part Out…" replaces the lots with them.
struct PartOutView: View {
    enum Source: Identifiable, Hashable {
        /// Adds the parts of `quantity`× the item (Add Items).
        case item(BrickLink.Item, color: BrickLink.Color?, condition: BrickLink.Condition, consolidates: Bool)
        /// Replaces these lots with their parts, keeping each lot's quantity, condition and status.
        case lots(Set<BrickLink.Lot.ID>)

        var id: Self { self }
    }

    let model: InventoryViewModel
    let source: Source
    /// After adding: how many lots were added (Add Items' confirmation).
    var didAdd: (Int) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var quantity = 1
    @State private var condition = BrickLink.Condition.new
    @AppStorage("partOutExtraParts") private var extraParts = ExtraParts.mark
    @AppStorage("partOutInclusions") private var storedInclusions = ""
    @State private var parts: [BrickLink.Lot]?

    private enum ExtraParts: String, CaseIterable {
        case mark, include, leaveOut

        var title: LocalizedStringKey {
            switch self {
            case .mark: "Mark as Extra"
            case .include: "Include"
            case .leaveOut: "Leave Out"
            }
        }

        var status: BrickLink.Status {
            switch self {
            case .mark: .extra
            case .include: .include
            case .leaveOut: .exclude
            }
        }
    }

    /// One thing to part out: an item in a color, `quantity` times, as `condition`/`status` lots.
    private struct Part: Hashable, Sendable {
        var item: BrickLink.Item
        var color: BrickLink.Color?
        var quantity: Int
        var condition: BrickLink.Condition
        var status: BrickLink.Status
    }

    var body: some View {
        let sources = self.sources
        let available = sources.reduce(into: Set<BrickLink.PartOutInclusion>()) { $0.formUnion($1.item.partOutInclusions) }
        NavigationStack {
            Form {
                if sources.count == 1, let part = sources.first {
                    header(part)
                }
                options(available: available)
                list
            }
            .formStyle(.grouped)
            .navigationTitle(title(lotCount: sources.count))
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isAdding ? "Add Parts" : "Part Out", action: apply)
                        .disabled(parts?.isEmpty != false)
                }
            }
        }
        .frame(minWidth: 360, idealWidth: 480, minHeight: 480, idealHeight: 680)
        .task(id: TaskKey(sources: sources, options: options)) {
            let (sources, options) = (sources, options)
            parts = await Task.detached(priority: .userInitiated) { Self.parts(of: sources, options: options) }.value
        }
        .onAppear {
            if case let .item(_, _, condition, _) = source { self.condition = condition }
        }
    }

    private struct TaskKey: Hashable {
        var sources: [Part]
        var options: BrickLink.PartOutOptions
    }

    private var isAdding: Bool {
        if case .item = source { true } else { false }
    }

    private func title(lotCount: Int) -> String {
        isAdding ? String(localized: "Add Parts")
            : lotCount == 1 ? String(localized: "Part Out") : String(localized: "Part Out \(lotCount) Lots")
    }

    /// What's parted out; lots without an inventory (or quantity) are left as they are.
    private var sources: [Part] {
        switch source {
        case let .item(item, color, _, _):
            return [Part(item: item, color: color, quantity: quantity, condition: condition, status: .include)]
        case let .lots(ids):
            let lots = Dictionary(model.document.inventory.lots.lazy.filter { ids.contains($0.id) }.map { ($0.id, $0) },
                                  uniquingKeysWith: { first, _ in first })
            return model.ordered(ids).compactMap { id in
                guard let lot = lots[id], let item = lot.item, item.hasInventory, lot.quantity != 0 else { return nil }
                return Part(item: item, color: lot.color, quantity: lot.quantity, condition: lot.condition, status: lot.status)
            }
        }
    }

    private var inclusions: Set<BrickLink.PartOutInclusion> {
        get { Set(storedInclusions.split(separator: ",").compactMap { BrickLink.PartOutInclusion(rawValue: String($0)) }) }
        nonmutating set { storedInclusions = newValue.map(\.rawValue).sorted().joined(separator: ",") }
    }

    private var options: BrickLink.PartOutOptions {
        .init(quantity: quantity, condition: condition, extraStatus: extraParts.status, inclusions: inclusions)
    }

    private nonisolated static func parts(of sources: [Part], options: BrickLink.PartOutOptions) -> [BrickLink.Lot] {
        sources.flatMap { part in
            var options = options
            options.quantity = part.quantity
            options.condition = part.condition
            options.status = part.status
            return part.item.partOut(color: part.color, options: options)
        }
    }

    // MARK: Sections

    private func header(_ part: Part) -> some View {
        Section {
            HStack(spacing: 12) {
                LotPicture(item: part.item, color: part.color)
                    .frame(width: 80, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(part.item.name)
                        .font(.headline)
                        .lineLimit(2)
                    Text(verbatim: [part.item.id, part.item.itemType?.name].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !isAdding {
                        Text("\(part.quantity)× · \(Text(part.condition.title))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// Only the options this inventory has a use for (`Item.partOutInclusions`).
    @ViewBuilder
    private func options(available: Set<BrickLink.PartOutInclusion>) -> some View {
        Section {
            if isAdding {
                LabeledContent("Quantity") {
                    HStack {
                        TextField("Quantity", value: $quantity, format: .number)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(maxWidth: 80)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                        Stepper("Quantity", value: $quantity, in: 1 ... 9999)
                            .labelsHidden()
                    }
                }
                .onChange(of: quantity) { quantity = min(max(quantity, 1), 9999) }
                Picker(LotField.condition.title, selection: $condition) {
                    ForEach(BrickLink.Condition.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if available.contains(.extras) {
                Picker("Extra Parts", selection: $extraParts) {
                    ForEach(ExtraParts.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            toggle("Counterparts", .counterparts, available)
            toggle("Alternates", .alternates, available)
            toggle("Part Out Minifigures", .minifigures, available)
            toggle("Part Out Sets in Set", .subsets, available)
            toggle("Instructions", .instructions, available)
            toggle("Original Box", .box, available)
        } footer: {
            if !isAdding {
                Text("Each lot is replaced by its parts, keeping its quantity, condition and status.")
            }
        }
    }

    @ViewBuilder
    private func toggle(_ title: LocalizedStringKey, _ inclusion: BrickLink.PartOutInclusion,
                        _ available: Set<BrickLink.PartOutInclusion>) -> some View {
        if available.contains(inclusion) {
            Toggle(title, isOn: Binding {
                inclusions.contains(inclusion)
            } set: { isOn in
                if isOn { inclusions.insert(inclusion) } else { inclusions.remove(inclusion) }
            })
        }
    }

    @ViewBuilder
    private var list: some View {
        if let parts {
            Section {
                ForEach(parts) { lot in
                    PartRow(lot: lot)
                }
            } header: {
                let items = parts.reduce(0) { $0 + $1.quantity }
                Text("^[\(parts.count) lot](inflect: true) · ^[\(items) item](inflect: true)")
                    .monospacedDigit()
            }
        } else {
            Section {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    private func apply() {
        switch source {
        case let .item(_, _, _, consolidates):
            guard var parts, !parts.isEmpty else { return }
            let rule = SaleRules.current
            for i in parts.indices { rule.apply(to: &parts[i]) }
            if let result = model.apply(.add(lots: parts, consolidatingWith: consolidates ? BrickLink.MergePolicy(everyField: .fillEmpty) : nil)) {
                model.selection = Set(result.insertedLots)
                didAdd(parts.count)
            }
        case let .lots(ids):
            if let result = model.apply(.partOut(lots: ids, options: options)) {
                model.selection = Set(result.insertedLots)
            }
        }
        dismiss()
    }
}

private struct PartRow: View {
    let lot: BrickLink.Lot

    var body: some View {
        HStack(spacing: 10) {
            LotPicture(item: lot.item, color: lot.color)
                .frame(width: 40, height: 32)
            Text("\(lot.quantity)×")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 36, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                Text(lot.itemName)
                    .lineLimit(2)
                Text(verbatim: [lot.item?.id, lot.color?.id == 0 ? nil : lot.colorName].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var note: LocalizedStringKey? {
        if lot.status == .extra { "Extra" } else if lot.counterPart { "Counterpart" } else if lot.alternate { "Alternate" } else { nil }
    }
}

extension InventoryViewModel {
    /// Whether any of the lots is a set, minifig or other item with an inventory to part out.
    func canPartOut(_ ids: Set<BrickLink.Lot.ID>) -> Bool {
        canEditLots && document.inventory.lots.contains { ids.contains($0.id) && $0.quantity != 0 && $0.item?.hasInventory == true }
    }
}
