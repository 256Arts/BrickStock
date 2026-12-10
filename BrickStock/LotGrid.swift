import BrickStoreKit
import SwiftUI

/// How an inventory shows its lots, chosen from the toolbar's View menu (and the Mac's View menu).
enum LotViewMode: String, CaseIterable, Identifiable {
    case table, rows, cards
    var id: Self { self }

    /// At compact width the table is a list.
    func title(isCompact: Bool) -> LocalizedStringKey {
        switch self {
        case .table: isCompact ? "List" : "Table"
        case .rows: "Cards"
        case .cards: "Grid"
        }
    }

    func symbol(isCompact: Bool) -> String {
        switch self {
        case .table: isCompact ? "list.bullet" : "tablecells"
        case .rows: "rectangle.grid.1x2"
        case .cards: "square.grid.2x2"
        }
    }
}

/// An inventory's lots in the chosen view mode: the table (a list at compact width), or a grid of rows or cards.
/// In pick mode, lots lead with their picked count and check button, the grid walks them by location, and
/// picked lots can be hidden.
struct LotsView: View {
    @Bindable var model: InventoryViewModel
    let isCompact: Bool
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.lotViewMode) private var mode = LotViewMode.table

    var body: some View {
        let rows = shownRows
        Group {
            switch mode {
            case .table where !isCompact:
                // Each purpose has its own column layout.
                LotTable(model: model, rows: rows)
                    .id(model.document.purpose)
            case .table where !model.isPicking:
                LotList(model: model)
            case .table, .rows:
                LotGrid(model: model, rows: rows, layout: .rows, isCompact: isCompact)
            case .cards:
                LotGrid(model: model, rows: rows, layout: .cards, isCompact: isCompact)
            }
        }
        .safeAreaBar(edge: .top) {
            if !isCompact { LotFilterBar(model: model) }
        }
        .overlay {
            if model.fill != nil, model.hasFill, rows.isEmpty, !model.shownRows.isEmpty {
                ContentUnavailableView("No Matching Lots", systemImage: "line.3.horizontal.decrease.circle")
            }
        }
        .animation(.default, value: model.fill != nil ? rows.count : 0)
    }

    private var shownRows: [LotRow] {
        guard let fill = model.fill, model.hasFill else { return model.shownRows }
        let progress = workspace.pickProgress
        return model.shownRows.filter {
            fill.matches(count: model.filledCount(of: $0, in: progress), quantity: $0.lot.quantity)
        }
    }
}

/// The toolbar's View menu: Table, Cards or Grid, and pick mode.
struct LotViewMenu: View {
    @Bindable var model: InventoryViewModel
    let isCompact: Bool
    @AppStorage(AppSettings.lotViewMode) private var mode = LotViewMode.table

    var body: some View {
        Menu("View", systemImage: mode.symbol(isCompact: isCompact)) {
            Picker("View", selection: $mode) {
                ForEach(LotViewMode.allCases) { mode in
                    Label(mode.title(isCompact: isCompact), systemImage: mode.symbol(isCompact: isCompact)).tag(mode)
                }
            }
            .pickerStyle(.inline)
            Menu("Sort By", systemImage: "arrow.up.arrow.down") {
                Picker("Sort By", selection: sortField) {
                    Text("Default").tag(BrickLink.LotField?.none)
                    Divider()
                    ForEach(Self.sortFields, id: \.self) { Text($0 == .description ? String(localized: "Name") : $0.title).tag(BrickLink.LotField?.some($0)) }
                }
                .pickerStyle(.inline)
                if model.sortOrder.first != nil {
                    Divider()
                    Picker("Order", selection: sortDirection) {
                        Text("Ascending").tag(SortOrder.forward)
                        Text("Descending").tag(SortOrder.reverse)
                    }
                    .pickerStyle(.inline)
                }
            }
            Section {
                Toggle("Pick Mode", systemImage: "checklist", isOn: $model.isPicking)
            }
        }
        .help("Choose how lots are shown")
    }

    /// The same sort the table's column headers set, so it carries across view modes.
    private static let sortFields: [BrickLink.LotField] = [.itemID, .description, .quantity, .price, .dateAdded, .dateLastSold]

    private var sortField: Binding<BrickLink.LotField?> {
        Binding {
            model.sortOrder.first?.field
        } set: { field in
            model.sortOrder = field.map { [BrickLink.LotComparator($0, order: model.sortOrder.first?.order ?? .forward)] } ?? []
        }
    }

    private var sortDirection: Binding<SortOrder> {
        Binding {
            model.sortOrder.first?.order ?? .forward
        } set: { order in
            guard var first = model.sortOrder.first else { return }
            first.order = order
            model.sortOrder = [first]
        }
    }
}

// MARK: - Picking

extension InventoryViewModel {
    /// Where pick mode keeps its progress (`PickProgress`): an order's ID (shared with its page), `wanted-<id>` for a
    /// wanted list, else the inventory's ID. Lots are keyed by their position in the inventory.
    var pickID: String {
        switch document.id {
        case let .brickLink(.order(id)): id
        case let .brickLink(.wantedList(id)): "wanted-\(id)"
        case .brickLink(.allWantedLists): "wanted-all"
        default: document.id.description
        }
    }

    /// Wanted lists: units already filled (`Lot.have`) count as picked.
    var pickCountsHave: Bool {
        switch document.id {
        case .brickLink(.wantedList), .brickLink(.allWantedLists): true
        default: false
        }
    }

    /// Positions (`LotRow.index`) of the picked lots.
    func picked(_ progress: PickProgress) -> Set<Int> {
        let picked = progress.picked(in: pickID)
        guard pickCountsHave else { return picked }
        let lots = document.inventory.lots
        return picked.union(lots.indices.filter { lots[$0].have >= lots[$0].quantity })
    }

    /// Units picked of the row's lot.
    func pickCount(of row: LotRow, in progress: PickProgress) -> Binding<Int> {
        let id = pickID, position = row.index, quantity = row.lot.quantity
        let lotCount = document.inventory.lots.count
        let have = pickCountsHave ? max(row.lot.have, 0) : 0
        return Binding {
            max(progress.count(at: position, quantity: quantity, in: id), min(have, quantity))
        } set: {
            progress.setCount(max(0, $0), of: quantity, at: position, in: id, lotCount: lotCount)
        }
    }
}

/// Pick mode's bottom bar: progress over every lot of the inventory, Reset, Print Pick List and Done.
/// Progress is synced through iCloud, so leaving pick mode — or switching devices — never loses picks.
struct PickBar: View {
    let model: InventoryViewModel
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let progress = workspace.pickProgress
        let lotCount = model.document.inventory.lots.count
        let picked = model.picked(progress)
        let isComplete = lotCount > 0 && picked.count >= lotCount
        VStack(spacing: 6) {
            ProgressView(value: Double(min(picked.count, lotCount)), total: Double(max(lotCount, 1)))
                .tint(isComplete ? .green : nil)
            HStack(spacing: 12) {
                if isComplete {
                    Label("All Lots Picked", systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.green)
                } else {
                    Text("\(picked.count) of ^[\(lotCount) lot](inflect: true) picked")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
                if !progress.picked(in: model.pickID).isEmpty || progress.entry(for: model.pickID)?.partial != nil {
                    Button("Reset Picks", systemImage: "arrow.counterclockwise", role: .destructive) { progress.reset(model.pickID) }
                        .labelStyle(.iconOnly)
                }
                Button("Print Pick List…", systemImage: "printer") { printPickList() }
                    .labelStyle(.iconOnly)
                Button("Done") { model.isPicking = false }
                    .fontWeight(.semibold)
                    .accessibilityHint("Leaves pick mode")
            }
            .buttonStyle(.borderless)
        }
        .sensoryFeedback(.selection, trigger: picked)
        .sensoryFeedback(.success, trigger: isComplete) { _, complete in complete }
        .asksForReview(after: isComplete)
        .padding(.vertical, 6)
        .padding(.horizontal)
    }

    private func printPickList() {
        var job = PrintJob(title: model.document.title, currencyCode: model.document.inventory.currencyCode,
                           template: .pickList, paper: .default, lots: model.document.inventory.lots)
        let cache = workspace.pictures
        Task { @MainActor in
            await job.loadPictures(from: cache)
            PDFPrinter.print(job.pdfData(), jobName: job.title)
        }
    }
}

// MARK: - Grid

/// The lots as rows or cards. Clicking a lot selects it (⌘-click adds to the selection) and double-clicking edits
/// it; at compact width a tap edits, as in the list. In pick mode lots are grouped by location in walking order
/// (`PickList`) and clicking does nothing: the picked count and check button are what's there to press.
struct LotGrid: View {
    @Bindable var model: InventoryViewModel
    let rows: [LotRow]
    let layout: LotCard.Layout
    let isCompact: Bool
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.defaultTagSeparator

    private var columns: [GridItem] {
        // Pick mode's cards fit the count, stepper, quantity and check side by side.
        let size: (CGFloat, CGFloat) = layout == .rows ? (model.isPicking ? (400, 640) : (280, 420)) : model.isPicking ? (210, 250) : (140, 200)
        return [GridItem(.adaptive(minimum: size.0, maximum: size.1), spacing: 12, alignment: .top)]
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12, pinnedViews: .sectionHeaders) {
                if model.isPicking {
                    let plan = PickList.plan(for: rows.map(\.lot), separator: separator)
                    ForEach(plan.groups, id: \.location) { group in
                        Section {
                            ForEach(group.positions.map { (row: rows[$0], alsoIn: plan.alsoIn[$0] ?? []) }, id: \.row.id) { item in
                                card(item.row, alsoIn: item.alsoIn)
                            }
                        } header: {
                            header(group.location)
                        }
                    }
                } else {
                    ForEach(rows) { card($0, alsoIn: []) }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .accessibilityIdentifier("Lots")
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.delete) {
            guard !model.isPicking, !model.isReadOnly, !model.selection.isEmpty else { return .ignored }
            model.delete(model.selection)
            return .handled
        }
    }

    private func header(_ location: String) -> some View {
        HStack {
            Label {
                if location.isEmpty { Text("No Location") } else { Text(location) }
            } icon: {
                Image(systemName: "tray")
            }
            .font(.headline)
            Spacer()
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(.bar)
    }

    @ViewBuilder
    private func card(_ row: LotRow, alsoIn: [String]) -> some View {
        let lotCard = LotCard(row: row, layout: layout,
                              count: model.isPicking ? model.pickCount(of: row, in: workspace.pickProgress) : nil,
                              otherLocations: alsoIn, currencyCode: model.document.inventory.currencyCode,
                              digits: model.priceFractionDigits,
                              tracksHave: model.document.purpose.tracksHave,
                              isSelected: !model.isPicking && model.selection.contains(row.id))
            .excludedAppearance(row.lot)
            .removedByProposal(model.isRemovedByProposal(row.id))
            .contentShape(.rect(cornerRadius: LotCard.cornerRadius))
            .contextMenu {
                LotMenuItems(model: model, ids: model.selection.contains(row.id) ? model.selection : [row.id])
            }
        if model.isPicking {
            // Taps belong to the count and the check button.
            lotCard
        } else {
            lotCard
                .lotTransferable(row, model: model)
                .onTapGesture { tap(row) }
                .simultaneousGesture(TapGesture(count: 2).onEnded { edit(row) })
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { edit(row) }
                .accessibilityIdentifier("lot.\(row.index)")
        }
    }

    private func tap(_ row: LotRow) {
        guard !isCompact else { return edit(row) }
        #if os(macOS)
        if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) {
            if model.selection.remove(row.id) == nil { model.selection.insert(row.id) }
            return
        }
        #endif
        model.selection = [row.id]
    }

    private func edit(_ row: LotRow) {
        guard !model.isReadOnly else { return }
        model.selection = [row.id]
        model.editing = .init(id: row.id)
    }
}

/// A lot as a row or a card: picture, what it is, and its quantity and price — or in pick mode, where else it's
/// stored, `picked / quantity`, and a stepper plus an "all picked" button.
struct LotCard: View {
    enum Layout { case rows, cards }

    static let cornerRadius: CGFloat = 16

    let row: LotRow
    let layout: Layout
    /// Pick mode: units picked.
    let count: Binding<Int>?
    /// Pick mode: the lot's locations besides the section it's shown in.
    let otherLocations: [String]
    let currencyCode: String
    let digits: Int
    /// Build and Purchase: "have/need" instead of the quantity.
    let tracksHave: Bool
    let isSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// iPhone and iPad keep the picture size but trim the cell around it.
    private var isDense: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }
    private var lot: BrickLink.Lot { row.lot }
    private var isPicked: Bool { count.map { $0.wrappedValue >= lot.quantity } ?? false }

    var body: some View {
        Group {
            switch layout {
            case .cards:
                VStack(spacing: isDense ? 4 : 8) {
                    picture.frame(height: 64)
                    VStack(spacing: isDense ? 1 : 2) {
                        title
                        details()
                        alsoIn
                        comment
                    }
                    .multilineTextAlignment(.center)
                    if let count { PickControls(count: count, quantity: lot.quantity, position: row.index) } else { amounts.padding(.top, 4) }
                }
            case .rows:
                HStack(spacing: 12) {
                    picture.frame(width: count == nil ? 96 : 84, height: count == nil ? 76 : 64)
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        if let count {
                            // Pick mode: what it is on the left, the pick UI on the right.
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    details()
                                    comment
                                    alsoIn
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                PickControls(count: count, quantity: lot.quantity, position: row.index)
                            }
                        } else {
                            details(showsID: true)
                            amounts.padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(isDense ? 8 : 12)
        .frame(maxWidth: .infinity)
        .background(isSelected ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.5)),
                    in: .rect(cornerRadius: Self.cornerRadius))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: Self.cornerRadius).strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .help(lot.itemName.isEmpty ? lot.itemID : lot.itemName)
        .opacity(isPicked ? 0.5 : 1)
        .animation(reduceMotion ? nil : .default, value: isPicked)
        .accessibilityElement(children: count == nil ? .combine : .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var picture: some View {
        LotPicture(item: lot.item, color: lot.color)
            .frame(maxWidth: .infinity)
    }

    private var title: some View {
        Text(lot.itemName.isEmpty ? lot.itemID : lot.itemName)
            .font(count == nil ? (isDense ? .subheadline : .body) : .headline)
            .lineLimit(2, reservesSpace: true)
    }

    private func details(showsID: Bool = false) -> some View {
        HStack(spacing: 4) {
            // Empty indicator/tag stacks would still add spacing before the text, so only add them when shown.
            if row.conflict != nil || lot.isIncomplete || row.isChanged { LotIndicator(row: row) }
            if lot.status == .extra || lot.counterPart || lot.alternateID != 0 { LotTags(lot: lot) }
            Text(showsID ? "\(Text(lot.condition.title)) · \(lot.colorName) · \(lot.itemID)"
                         : "\(Text(lot.condition.title)) · \(lot.colorName)")
                .lineLimit(1)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var comment: some View {
        if count != nil, !lot.comments.isEmpty {
            Text(lot.comments)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var alsoIn: some View {
        if !otherLocations.isEmpty {
            Label {
                Text("Also in \(otherLocations.formatted(.list(type: .or)))")
            } icon: {
                Image(systemName: "tray")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private var amounts: some View {
        let quantity = tracksHave
            ? Text(verbatim: "\(lot.have.formatted())/\(lot.quantity.formatted())")
                .foregroundStyle(lot.isMissingItems ? AnyShapeStyle(.primary) : AnyShapeStyle(.green))
            : Text(lot.quantity, format: .number)
                .foregroundStyle(lot.quantity <= 0 ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
        let price = Text.price(lot.price, code: currencyCode, maxDigits: digits, narrowSymbol: true)
        return Group {
            switch layout {
            case .cards:
                Text("\(quantity) × \(price)")
                    .font(.subheadline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            case .rows:
                HStack(spacing: 4) {
                    Text("\(quantity) × \(price)")
                    if lot.sale != 0 {
                        Text("\(lot.sale, format: .number)%")
                            .foregroundStyle(lot.sale > 0 ? .green : .red)
                    }
                }
                .font(.body)
                .lineLimit(1)
            }
        }
        .monospacedDigit()
    }
}

/// `picked / quantity` with a stepper and an "all picked" button: what a lot in pick mode leads with.
private struct PickControls: View {
    @Binding var count: Int
    let quantity: Int
    /// The lot's `LotRow.index`.
    let position: Int

    private var isPicked: Bool { count >= quantity }

    var body: some View {
        #if os(macOS)
        HStack(spacing: 6) {
            TextField("Picked", value: $count, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 56)
            Stepper("Picked", value: $count, in: 0 ... max(quantity, 0))
                .labelsHidden()
            Text("/ \(quantity)")
                .font(.title3.monospacedDigit().weight(.semibold))
                .lineLimit(1)
            checkButton
        }
        .fixedSize()
        #else
        VStack(spacing: 8) {
            Text("\(count) / \(quantity)")
                .font(.title.monospacedDigit().weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText())
                .animation(.default, value: count)
            HStack(spacing: 12) {
                Stepper("Picked", value: $count, in: 0 ... max(quantity, 0))
                    .labelsHidden()
                checkButton
            }
        }
        #endif
    }

    private var checkButton: some View {
        Button {
            count = isPicked ? 0 : quantity
        } label: {
            Image(systemName: isPicked ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.title)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isPicked ? Color.accentColor : .secondary)
        .accessibilityLabel(Text("All Picked"))
        .accessibilityValue(isPicked ? Text("Picked") : Text("Not Picked"))
        .accessibilityIdentifier("pickLot.\(position)")
    }
}

/// An order's lots in picking order: by storage location (the lot's remarks), "No Location" last,
/// then by item ID. A lot whose remarks list several locations (consolidated lots) is picked from one
/// that's on the route anyway, else from the fewest extra stops. Shared by pick mode and the shared pick list.
enum PickList {
    typealias Location = (location: String, positions: [Int])

    struct Plan {
        var groups: [Location]
        /// Per position: the lot's other locations, for lots stored in several.
        var alsoIn: [Int: [String]]
    }

    static func plan(for lots: [BrickLink.Lot], separator: String = BrickLink.Lot.defaultTagSeparator) -> Plan {
        let places = lots.map { $0.locations(separator: separator) }
        let inOrder: (String, String) -> Bool = { $0.localizedStandardCompare($1) == .orderedAscending }
        var stops = Set(places.compactMap { $0.count == 1 ? $0[0] : nil })
        var assigned: [Int: String] = [:]
        for (position, lotPlaces) in places.enumerated() where lotPlaces.count <= 1 { assigned[position] = lotPlaces.first ?? "" }
        var open = places.indices.filter { places[$0].count > 1 }
        while !open.isEmpty {
            for position in open {
                if let stop = places[position].filter(stops.contains).min(by: inOrder) { assigned[position] = stop }
            }
            open.removeAll { assigned[$0] != nil }
            // No stop on the route has them: add the one that has the most of the rest (first in walking order on a tie).
            let counts = Dictionary(open.flatMap { places[$0] }.map { ($0, 1) }, uniquingKeysWith: +)
            guard let best = counts.max(by: { $0.value != $1.value ? $0.value < $1.value : inOrder($1.key, $0.key) }) else { break }
            stops.insert(best.key)
        }

        let groups = Dictionary(grouping: lots.indices) { assigned[$0] ?? "" }
        let named = groups.keys.filter { !$0.isEmpty }.sorted(by: inOrder)
        let sorted: [Location] = (named + (groups[""] == nil ? [] : [""])).map { location in
            (location, (groups[location] ?? []).sorted { inOrder(lots[$0].itemID, lots[$1].itemID) })
        }
        var alsoIn: [Int: [String]] = [:]
        for (position, lotPlaces) in places.enumerated() where lotPlaces.count > 1 {
            alsoIn[position] = lotPlaces.filter { $0 != assigned[position] }
        }
        return Plan(groups: sorted, alsoIn: alsoIn)
    }

    static func text(for order: BrickLink.Order, lots: [BrickLink.Lot], separator: String = BrickLink.Lot.defaultTagSeparator) -> String {
        let plan = plan(for: lots, separator: separator)
        let lines = plan.groups.flatMap { group in group.positions.map { (group.location, $0) } }.map { location, position in
            let lot = lots[position]
            let also = plan.alsoIn[position].map { " (" + String(localized: "also in \($0.formatted(.list(type: .or)))") + ")" } ?? ""
            let place = location.isEmpty ? "" : "[\(location)] "
            return "☐ \(place)\(lot.quantity) × \(lot.itemID) \(lot.itemName) — \(lot.colorName), \(lot.condition == .new ? String(localized: "New") : String(localized: "Used"))\(also)"
        }
        return ([order.title] + lines).joined(separator: "\n")
    }
}
