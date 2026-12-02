import BrickStoreKit
import SwiftUI

/// How far back the order list goes; refreshing downloads that period.
enum OrderPeriod: Int, CaseIterable, Identifiable {
    case month = 30, quarter = 90, year = 365

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .month: "Last 30 Days"
        case .quarter: "Last 3 Months"
        case .year: "Last 12 Months"
        }
    }
}

/// How All Orders sorts.
enum OrderSort: String, CaseIterable, Identifiable {
    case date, otherParty, total

    var id: Self { self }

    func title(_ kind: BrickLink.Order.Kind) -> LocalizedStringResource {
        switch self {
        case .date: "Date"
        case .otherParty: kind == .received ? "Buyer" : "Seller"
        case .total: "Total"
        }
    }

    /// Newest, biggest and furthest along first; names A to Z.
    func areInIncreasingOrder(_ a: BrickLink.Order, _ b: BrickLink.Order) -> Bool {
        switch self {
        case .date: a.date > b.date
        case .otherParty: a.otherParty.localizedStandardCompare(b.otherParty) == .orderedAscending
        case .total: a.grandTotal > b.grandTotal
        }
    }
}

/// Received or placed orders, listed in their own column between the sidebar and the selected order's
/// page (`OrderView`). Received orders are grouped into To Do (pick, ship), Open (waiting on the customer)
/// and Done (nothing further to do); placed orders are one list.
struct OrdersView: View {
    let kind: BrickLink.Order.Kind
    @Bindable var window: WindowModel
    @Environment(Workspace.self) private var workspace
    @AppStorage("orders.period") private var period = OrderPeriod.month
    @AppStorage("orders.sort") private var sort = OrderSort.date
    @State private var statuses: Set<BrickLink.Order.Status> = []
    @State private var searchText = ""

    private var account: BrickLinkAccount { workspace.account }

    private var orders: [BrickLink.Order] {
        let from = BrickLink.Day(.now).adding(days: -period.rawValue)
        return account.orders(kind: kind, status: statuses.isEmpty ? nil : statuses, from: from).filter(matchesSearch)
            .sorted(by: sort.areInIncreasingOrder)
    }

    private func matchesSearch(_ order: BrickLink.Order) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || order.id.localizedStandardContains(query) || order.otherParty.localizedStandardContains(query)
    }

    var body: some View {
        Group {
            if kind == .received { grouped } else { allOrders }
        }
        // Two-line rows: macOS lists otherwise keep single-line row heights.
        .environment(\.defaultMinListRowHeight, 44)
        .contextMenu(forSelectionType: BrickLink.Order.ID.self) { ids in
            if ids.count == 1, let id = ids.first {
                SourceMenuItems(source: .order(id), window: window)
            }
        }
        
        .refreshable { await refresh() }
        .focusedSceneValue(\.refreshAction, RefreshAction(perform: refresh))
        // A field in the column rather than `.searchable`: the lot table pushed from an order has its own search
        // field, and two search items in one window's toolbar crash AppKit.
        .safeAreaBar(edge: .top) {
            VStack(spacing: 8) {
                TextField("Order or Name", text: $searchText, prompt: Text("Order or Name"))
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("ordersSearch")
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .safeAreaBar(edge: .bottom) {
            RemoteStatusBar(status: account.orders.status, lastUpdated: account.orders.lastUpdated)
        }
        .navigationTitle(kind == .received ? "Orders Received" : "Orders Placed")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { filterMenu }
        }
        .task(id: period) {
            // Fresh enough from earlier in the session, or just loaded from the cache.
            if account.orders.lastUpdated.map({ $0.timeIntervalSinceNow < -15 * 60 }) ?? true { await refresh() }
        }
    }

    // MARK: Received

    private var grouped: some View {
        let queue = workspace.fulfillmentQueue()
            .map { (step: $0.step, orders: $0.orders.filter { matchesSearch($0) && matchesStatus($0) }) }
        let toDo = queue.filter { $0.step != .awaitPayment }.flatMap { group in group.orders.map { (order: $0, step: group.step) } }
        let open = queue.filter { $0.step == .awaitPayment }.flatMap(\.orders)
        let queued = Set(workspace.fulfillmentQueue().flatMap(\.orders).map(\.id))
        let done = orders.filter { !queued.contains($0.id) }
        let isEmpty = toDo.isEmpty && open.isEmpty && done.isEmpty
        return List(selection: $window.selectedOrder) {
            if !toDo.isEmpty {
                Section {
                    ForEach(toDo, id: \.order.id) { item in
                        QueueRow(order: item.order, step: item.step, picked: workspace.pickProgress.picked(in: item.order.id).count)
                    }
                } header: { header("To Do", count: toDo.count) }
            }
            if !open.isEmpty {
                Section {
                    ForEach(open) { order in
                        QueueRow(order: order, step: .awaitPayment, picked: 0)
                    }
                } header: { header("Open", count: open.count) }
            }
            if !done.isEmpty {
                Section {
                    ForEach(done) { OrderRow(order: $0) }
                } header: { header("Done", count: done.count) }
            }
        }
        .overlay {
            if isEmpty {
                if !searchText.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    RemoteEmptyView(title: "No Orders", systemImage: "shippingbox", status: account.orders.status,
                                    hasValue: account.orders.value != nil, retry: refresh)
                }
            }
        }
    }

    private func header(_ title: LocalizedStringResource, count: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(count, format: .number).monospacedDigit()
        }
    }

    private func matchesStatus(_ order: BrickLink.Order) -> Bool { statuses.isEmpty || statuses.contains(order.status) }

    // MARK: All Orders

    private var allOrders: some View {
        let orders = orders
        return List(orders, selection: $window.selectedOrder) { order in
            OrderRow(order: order)
        }
        .overlay {
            if orders.isEmpty {
                if !searchText.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    RemoteEmptyView(title: "No Orders", systemImage: "shippingbox", status: account.orders.status,
                                    hasValue: account.orders.value != nil, retry: refresh)
                }
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Sort By", selection: $sort) {
                ForEach(OrderSort.allCases) { Text($0.title(kind)).tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Period", selection: $period) {
                ForEach(OrderPeriod.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            Menu("Status") {
                Toggle("All", isOn: Binding { statuses.isEmpty } set: { if $0 { statuses = [] } })
                ForEach(BrickLink.Order.Status.allCases.filter { $0 != .unknown }, id: \.self) { status in
                    Toggle(status.localizedName, isOn: Binding {
                        statuses.contains(status)
                    } set: {
                        if $0 { statuses.insert(status) } else { statuses.remove(status) }
                    })
                }
            }
        } label: {
            Label("Sort and Filter", systemImage: "line.3.horizontal.decrease")
        }
        .badge(statuses.count) // Number of statuses filtered on; hidden when showing all.
    }

    /// Downloads the period's orders — received ones far enough back to cover every order still to do.
    private func refresh() async {
        let days = kind == .received ? workspace.fulfillmentRefreshDays(minimumDays: period.rawValue) : period.rawValue
        _ = try? await account.updateOrders(.lastDays(days))
    }
}

private struct OrderRow: View {
    let order: BrickLink.Order

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(flagEmoji(order.countryCode)) \(order.otherParty)")
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text("\(order.id) · \(order.localDate, format: .dateTime.year().month().day()) · ^[\(order.lotCount) lot](inflect: true)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(order.grandTotal, format: .currency(code: order.currencyCodeOrUSD))
                    .monospacedDigit()
                Text(order.status.localizedName)
                    .font(.subheadline)
                    .foregroundStyle(order.status.tint)
            }
        }
    }
}

/// A To Do row: the buyer and order, the total and where it stands in its step.
private struct QueueRow: View {
    let order: BrickLink.Order
    let step: BrickLink.Order.Step
    let picked: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: "\(flagEmoji(order.countryCode)) \(order.otherParty)")
                    .fontWeight(.medium)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(order.grandTotal, format: .currency(code: order.currencyCodeOrUSD))
                    .monospacedDigit()
            }
            HStack {
                Text("\(order.id) · \(order.localDate, format: .relative(presentation: .named))")
                Spacer(minLength: 8)
                Group {
                    switch step {
                    case .pick:
                        if picked > 0 {
                            Text("\(picked) of \(order.lotCount) picked")
                        } else {
                            Text("^[\(order.lotCount) lot](inflect: true)")
                        }
                    case .ship:
                        Text(order.status == .packed ? order.status.localizedName : String(localized: "Picked"))
                    case .awaitPayment:
                        Text(order.status.localizedName)
                    }
                }
                .monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private extension BrickLink.Order {
    var localDate: Date { date.localDate }
}

extension BrickLink.Order.Status {
    /// Sorts statuses in workflow order (pending → completed) rather than alphabetically.
    var sortIndex: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    /// Received orders in these statuses need the seller to act (see `Order.step(isPicked:)`).
    var needsAttention: Bool {
        switch self {
        case .pending, .updated, .processing, .ready, .paid, .packed: true
        default: false
        }
    }

    /// Statuses that need the seller's attention stand out.
    var tint: Color {
        switch self {
        case _ where needsAttention: .orange
        case .npb, .npx, .nrs, .nss, .ocr: .red
        default: .secondary
        }
    }
}
