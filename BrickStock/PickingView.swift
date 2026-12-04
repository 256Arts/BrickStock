import BrickStoreKit
import SwiftUI

/// Picking an order, presented over its page: lots in walking order (by storage location, then item),
/// each row one big tap target that checks the lot off. Progress is per order and synced through
/// iCloud (`PickProgress`), so closing the sheet — or switching devices — never loses picks.
struct PickingView: View {
    /// The key picks are stored under: an order's ID, or `wanted-<id>` for a wanted list.
    let pickID: String
    /// "Order #123" or a wanted list's name.
    let heading: String
    let currencyCode: String
    /// Wanted lists: units already filled (`Lot.have`) count as picked.
    var countsHave = false
    /// In the order's own order: a lot's position is its key in `PickProgress`.
    let lots: [BrickLink.Lot]
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.pickingHidesPicked) private var hidesPicked = false
    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.defaultTagSeparator

    init(order: BrickLink.Order, lots: [BrickLink.Lot]) {
        self.init(pickID: order.id, heading: String(localized: "Order #\(order.id)"), currencyCode: order.currencyCode, lots: lots)
    }

    init(pickID: String, heading: String, currencyCode: String = "USD", countsHave: Bool = false, lots: [BrickLink.Lot]) {
        self.countsHave = countsHave
        self.pickID = pickID
        self.heading = heading
        self.currencyCode = currencyCode
        self.lots = lots
    }

    private var progress: PickProgress { workspace.pickProgress }

    /// How each lot's card is arranged.
    enum Layout: String, CaseIterable, Identifiable {
        case stacked, compact
        var id: Self { self }
        var title: LocalizedStringKey { self == .stacked ? "Cards" : "Rows" }
        var symbol: String { self == .stacked ? "square.grid.2x2" : "rectangle.grid.1x2" }
    }

    @AppStorage("pickingLayout") private var layout = Layout.stacked

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: layout == .stacked ? 130 : 340, maximum: layout == .stacked ? 200 : 600), spacing: 12, alignment: .top)]
    }

    var body: some View {
        let picked = progress.picked(in: pickID).union(lots.indices.filter { have(at: $0) >= lots[$0].quantity && countsHave })
        let isComplete = !lots.isEmpty && picked.count >= lots.count
        let plan = PickList.plan(for: lots, separator: separator)
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12, pinnedViews: .sectionHeaders) {
                    ForEach(plan.groups, id: \.location) { group in
                        let shown = hidesPicked ? group.positions.filter { !picked.contains($0) } : group.positions
                        if !shown.isEmpty {
                            Section {
                                ForEach(shown, id: \.self) { card($0, alsoIn: plan.alsoIn[$0] ?? []) }
                            } header: {
                                header(group)
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
            .overlay {
                if hidesPicked, isComplete {
                    ContentUnavailableView("All Lots Picked", systemImage: "checkmark.circle",
                                           description: Text("\(heading) is ready."))
                }
            }
            .animation(.default, value: hidesPicked ? picked : [])
            .sensoryFeedback(.selection, trigger: picked)
            .sensoryFeedback(.success, trigger: isComplete) { _, complete in complete }
            .safeAreaBar(edge: .bottom) { progressBar(picked: picked, isComplete: isComplete) }
            .navigationTitle(Text("Pick \(heading)"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
                }
                ToolbarItem(placement: .automatic) {
                    Button("Print…", systemImage: "printer") { printPickList() }
                }
                ToolbarItem(placement: .automatic) {
                    Menu("Layout", systemImage: layout.symbol) {
                        Picker("Layout", selection: $layout) {
                            ForEach(Layout.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                        }
                        .pickerStyle(.inline)
                        Toggle("Hide Picked", systemImage: "eye.slash", isOn: $hidesPicked)
                    }
                }
            }
        }
        .presentationSizing(.page)
    }

    /// Prints the lots in the pick-list layout, whichever layout the screen is showing.
    private func printPickList() {
        var job = PrintJob(title: heading, currencyCode: currencyCode,
                           template: .pickList, paper: .default, lots: lots)
        let cache = workspace.pictures
        Task { @MainActor in
            await job.loadPictures(from: cache)
            PDFPrinter.print(job.pdfData(), jobName: job.title)
        }
    }

    private func header(_ group: PickList.Location) -> some View {
        HStack {
            Label {
                if group.location.isEmpty { Text("No Location") } else { Text(group.location) }
            } icon: {
                Image(systemName: "shippingbox")
            }
            .font(.headline)
            Spacer()
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(.bar)
    }

    private func card(_ position: Int, alsoIn otherLocations: [String]) -> some View {
        let lot = lots[position]
        let count = Binding {
            max(progress.count(at: position, quantity: lot.quantity, in: pickID), min(have(at: position), lot.quantity))
        } set: {
            progress.setCount(max(0, $0), of: lot.quantity, at: position, in: pickID, lotCount: lots.count)
        }
        return PickLotCard(lot: lot, count: count, layout: layout, otherLocations: otherLocations)
            .accessibilityIdentifier("pickLot.\(position)")
    }

    private func have(at position: Int) -> Int { countsHave ? max(lots[position].have, 0) : 0 }

    private func progressBar(picked: Set<Int>, isComplete: Bool) -> some View {
        VStack(spacing: 6) {
            ProgressView(value: Double(picked.count), total: Double(max(lots.count, 1)))
                .tint(isComplete ? .green : nil)
            HStack {
                if isComplete {
                    Label("All Lots Picked", systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.green)
                } else {
                    Text("\(picked.count) of ^[\(lots.count) lot](inflect: true) picked")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if !progress.picked(in: pickID).isEmpty || progress.entry(for: pickID)?.partial != nil {
                    Button("Reset Picks", systemImage: "arrow.counterclockwise", role: .destructive) { progress.reset(pickID) }
                        .labelStyle(.iconOnly)
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal)
    }
}

/// A lot to pick: picture, what it is, where else it's stored, `picked / quantity`, and a stepper plus an
/// "all picked" button.
private struct PickLotCard: View {
    let lot: BrickLink.Lot
    @Binding var count: Int
    let layout: PickingView.Layout
    /// The lot's locations besides the section it's shown in.
    let otherLocations: [String]

    private var isPicked: Bool { count >= lot.quantity }

    var body: some View {
        Group {
            switch layout {
            case .stacked:
                VStack(spacing: 8) {
                    picture
                    Group {
                        comment
                        alsoIn
                    }
                    .multilineTextAlignment(.center)
                    tallyAndControls
                }
            case .compact:
                HStack(spacing: 12) {
                    picture.frame(width: 84)
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        comment
                        alsoIn
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    tallyAndControls
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
        .help(lot.itemName.isEmpty ? lot.itemID : lot.itemName)
        .opacity(isPicked ? 0.5 : 1)
        .animation(.default, value: isPicked)
    }

    private var picture: some View {
        LotPicture(item: lot.item, color: lot.color)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
    }

    private var title: some View {
        Text(lot.itemName.isEmpty ? lot.itemID : lot.itemName)
            .font(.headline)
    }

    @ViewBuilder private var comment: some View {
        if !lot.comments.isEmpty {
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
                Image(systemName: "shippingbox")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var tallyAndControls: some View {
        #if os(macOS)
        HStack(spacing: 6) {
            TextField("Picked", value: $count, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 44)
            Stepper("Picked", value: $count, in: 0 ... max(lot.quantity, 0))
                .labelsHidden()
            Text("/ \(lot.quantity)")
                .font(.title3.monospacedDigit().weight(.semibold))
            checkButton
        }
        #else
        VStack(spacing: 8) {
            tally
            controls
        }
        #endif
    }

    private var tally: some View {
        Text("\(count) / \(lot.quantity)")
            .font(.title.monospacedDigit().weight(.bold))
            .contentTransition(.numericText())
            .animation(.default, value: count)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Stepper("Picked", value: $count, in: 0 ... max(lot.quantity, 0))
                .labelsHidden()
            checkButton
        }
    }

    private var checkButton: some View {
        Button {
            count = isPicked ? 0 : lot.quantity
        } label: {
            Image(systemName: isPicked ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.title)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isPicked ? Color.accentColor : .secondary)
        .accessibilityLabel(Text("All Picked"))
        .accessibilityValue(isPicked ? Text("Picked") : Text("Not Picked"))
    }
}

/// An order's lots in picking order: by storage location (the lot's remarks), "No Location" last,
/// then by item ID. A lot whose remarks list several locations (consolidated lots) is picked from one
/// that's on the route anyway, else from the fewest extra stops. Shared by the picking sheet and the shared pick list.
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
