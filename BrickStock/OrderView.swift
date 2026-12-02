import BrickStoreKit
import SwiftUI

/// An order's lots shown as an inventory (lot table, editing, export), pushed from its page.
struct OrderInventoryDestination: Hashable {
    let orderID: String
}

/// One page per order: who and what (buyer, total, shipping, address), its lots, then payment and
/// totals. The order's next step is the primary toolbar action — Start Picking for paid received
/// orders (the `PickingView` sheet), then shipping on BrickLink. The page only shows which lots are
/// picked; an order with every lot picked counts as picked.
///
/// BrickLink doesn't let apps change an order's status (the desktop app can't either), so marking it
/// packed or shipped opens the order list on bricklink.com (status is set there, not on the detail page).
struct OrderView: View {
    let orderID: String
    let openInventory: () -> Void
    @Environment(Workspace.self) private var workspace
    @Environment(WindowModel.self) private var window
    @Environment(\.openURL) private var openURL
    /// In the order's own order: a lot's position is its key in `PickProgress`.
    @State private var lots: [BrickLink.Lot] = []
    @State private var loadError: String?
    @State private var isPicking = false
    @State private var isFetchingAddress = false
    @State private var addressError: String?

    private var progress: PickProgress { workspace.pickProgress }

    private var order: BrickLink.Order? {
        workspace.account.orders.value?.first { $0.id == orderID }
    }

    var body: some View {
        if let order {
            content(order)
        } else {
            ContentUnavailableView("Order Not Found", systemImage: "shippingbox",
                                   description: Text("Order #\(orderID) is no longer in the downloaded orders."))
        }
    }

    private func content(_ order: BrickLink.Order) -> some View {
        let picked = progress.picked(in: order.id)
        return Form {
            OrderSummarySection(order: order, step: workspace.step(for: order), isPicked: progress.isComplete(order.id),
                                isFetchingAddress: isFetchingAddress, addressError: addressError) {
                Task { await fetchAddress(order) }
            }
            lotSections(order, picked: picked)
            OrderDetailsSections(order: order)
        }
        .formStyle(.grouped)
        .sheet(isPresented: $isPicking) { PickingView(order: order, lots: lots) }
        .navigationTitle(Text("Order #\(order.id)"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar(order, picked: picked) }
        .refreshable { await refresh() }
        .focusedSceneValue(\.refreshAction, RefreshAction(perform: refresh))
        .task(id: order.id) {
            await load(order)
            if order.address == nil { await fetchAddress(order) }
        }
    }

    // MARK: Lots

    @ViewBuilder
    private func lotSections(_ order: BrickLink.Order, picked: Set<Int>) -> some View {
        Section {
            if let loadError {
                Label("Can’t show the lots: \(loadError)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else if lots.isEmpty {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 12, alignment: .top)], spacing: 12) {
                    ForEach(lots.indices, id: \.self) { position in
                        let isPicked = picked.contains(position)
                        OrderLotCell(lot: lots[position], isPicked: isPicked, currencyCode: order.currencyCodeOrUSD)
                            .accessibilityIdentifier("orderLot.\(position)")
                            .accessibilityValue(order.kind == .received ? (isPicked ? Text("Picked") : Text("Not Picked")) : Text(""))
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            HStack {
                Button(action: openInventory) {
                    HStack {
                        Text("\(order.lotCount) Lots \(Text("(\(order.itemCount) Items)").foregroundStyle(.secondary))")
                        Spacer()
                        if order.kind == .received, !picked.isEmpty, !lots.isEmpty {
                            Text("\(picked.count) of \(lots.count) picked").monospacedDigit()
                        }
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the lots as an inventory")
                if order.kind == .received {
                    pickButton(picked: picked)
                        .textCase(nil)
                }
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ order: BrickLink.Order, picked: Set<Int>) -> some ToolbarContent {
        let step = workspace.step(for: order)
        ToolbarItem(placement: .primaryAction) {
            switch step {
            case .ship:
                Button("Ship on BrickLink", systemImage: "shippingbox") { openURL(BrickLink.WebPage.orderList(order.kind)) }
                    .help("Opens your orders on bricklink.com, where an order is marked packed or shipped; apps can’t change an order’s status")
            case .pick, .awaitPayment, nil:
                openOnBrickLink(order)
            }
        }
        ToolbarItemGroup(placement: .secondaryAction) {
            if order.kind == .received {
                Button("Reset Picks", systemImage: "arrow.counterclockwise", role: .destructive) { progress.reset(order.id) }
                    .disabled(picked.isEmpty)
                ShareLink(item: PickList.text(for: order, lots: lots), subject: Text("Order \(order.id)")) {
                    Label("Share Pick List", systemImage: "square.and.arrow.up")
                }
                .disabled(lots.isEmpty)
            }
            Button("Duplicate to Library", systemImage: "plus.square.on.square") {
                window.duplicate(.brickLink(.order(order.id)), in: workspace)
            }
            if step == .ship { openOnBrickLink(order) }
        }
    }

    private func pickButton(picked: Set<Int>) -> some View {
        Button("Pick") { isPicking = true }
            .disabled(lots.isEmpty)
    }

    private func openOnBrickLink(_ order: BrickLink.Order) -> some View {
        Button("Open on BrickLink", systemImage: "safari") { openURL(BrickLink.WebPage.order(order.id)) }
    }

    // MARK: Loading

    private func load(_ order: BrickLink.Order) async {
        do {
            lots = try await workspace.account.inventory(for: order).inventory.lots
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func refresh() async {
        _ = try? await workspace.account.updateOrders(.id(orderID))
        if let order { await load(order) }
    }

    private func fetchAddress(_ order: BrickLink.Order) async {
        guard !isFetchingAddress else { return }
        isFetchingAddress = true
        defer { isFetchingAddress = false }
        do {
            try await workspace.account.fetchAddress(for: order)
            addressError = nil
        } catch {
            addressError = error.localizedDescription
        }
    }
}

/// The top of an order's page: the other party, status (with the local Picked state), total,
/// shipping and the address.
private struct OrderSummarySection: View {
    let order: BrickLink.Order
    let step: BrickLink.Order.Step?
    let isPicked: Bool
    let isFetchingAddress: Bool
    let addressError: String?
    let fetchAddress: () -> Void

    private var currency: FloatingPointFormatStyle<Double>.Currency { .currency(code: order.currencyCodeOrUSD) }

    var body: some View {
        Section {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "\(flagEmoji(order.countryCode)) \(order.otherParty)")
                        .font(.title2)
                        .fontWeight(.semibold)
                    Button { Pasteboard.copy(order.id) } label: { summary }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Copy Order Number")
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(order.grandTotal, format: currency)
                        .font(.title2)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                    HStack(spacing: 4) {
                        Text(order.status.localizedName).foregroundStyle(order.status.tint)
                        if isPicked, order.kind == .received {
                            Text(verbatim: "·").foregroundStyle(.secondary)
                            Label("Picked", systemImage: "checkmark.circle.fill")
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(.green)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            if let step {
                LabeledContent("Next Step") { Text(step.title) }
            }
            if !order.trackingNumber.isEmpty {
                LabeledContent("Tracking", value: order.trackingNumber)
            }
            address
        } footer: {
            if let addressError { Text(addressError).foregroundStyle(.red) }
        }
        .textSelection(.enabled)
    }

    private var summary: Text {
        let date = order.date.localDate.formatted(date: .long, time: .omitted)
        return order.kind == .received
            ? Text("#\(order.id) · Received \(date)")
            : Text("#\(order.id) · Placed \(date)")
    }

    @ViewBuilder
    private var address: some View {
        if let address = order.address {
            LabeledContent(order.kind == .received ? "Ship To" : "Seller") {
                Text(address).multilineTextAlignment(.trailing)
            }
            if let phone = order.phone, !phone.isEmpty {
                LabeledContent("Phone", value: phone)
            }
        } else {
            Button(action: fetchAddress) {
                HStack {
                    Label("Show Address", systemImage: "mappin.and.ellipse")
                    if isFetchingAddress {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(isFetchingAddress)
        }
    }
}

/// An order's lot as a grid cell: picture, then quantity × price and the total; a check once it's picked.
private struct OrderLotCell: View {
    let lot: BrickLink.Lot
    let isPicked: Bool
    let currencyCode: String

    var body: some View {
        VStack(spacing: 4) {
            LotPicture(item: lot.item, color: lot.color)
                .frame(height: 72)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topTrailing) {
                    if isPicked {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.white, .green)
                            .accessibilityHidden(true)
                    }
                }
            Text("\(lot.quantity, format: .number) × \(lot.price, format: .currency(code: currencyCode))")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(lot.total, format: .currency(code: currencyCode))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .help(lot.itemName.isEmpty ? lot.itemID : lot.itemName)
        .accessibilityElement(children: .combine)
    }
}

/// Payment, the totals breakdown and the order's remarks (`OrderInformationDialog`).
private struct OrderDetailsSections: View {
    let order: BrickLink.Order

    private var currency: FloatingPointFormatStyle<Double>.Currency { .currency(code: order.currencyCodeOrUSD) }

    /// VAT charged by the seller (or else by BrickLink), and the rounded rate it implies.
    private var vat: (amount: Double, percent: Double) {
        let amount = order.vatChargeSeller != 0 ? order.vatChargeSeller : order.vatChargeBrickLink
        let net = order.grandTotal - amount
        let percent = net == 0 ? 0 : ((order.grandTotal / net - 1) * 100).rounded()
        return (amount, percent)
    }

    var body: some View {
        Section("Payment") {
            if !order.paymentType.isEmpty { LabeledContent("Method", value: order.paymentType) }
            if !order.paymentStatus.isEmpty {
                LabeledContent("Status") {
                    if let day = order.paymentLastUpdated {
                        Text("\(order.paymentStatus) (\(day.localDate, format: .dateTime.year().month().day()))")
                    } else {
                        Text(order.paymentStatus)
                    }
                }
            }
            LabeledContent("Currency", value: order.paymentCurrencyCode.isEmpty || order.paymentCurrencyCode == order.currencyCode
                           ? order.currencyCode : String(localized: "\(order.currencyCode), paid in \(order.paymentCurrencyCode)"))
            if let updated = order.lastUpdated {
                LabeledContent("Last Updated") { Text(updated.localDate, format: .dateTime.year().month().day()) }
            }
        }
        .textSelection(.enabled)

        Section("Totals") {
            amount("Order Total", order.orderTotal, always: true)
            amount("Shipping", order.shipping)
            amount("Insurance", order.insurance)
            amount("Additional Charges", order.additionalCharges1)
            amount("Additional Charges", order.additionalCharges2)
            amount("Credit", -order.credit)
            amount("Coupon", -order.creditCoupon)
            amount("Sales Tax (by BrickLink)", order.usSalesTax)
            if order.vatChargeSeller != 0 {
                amount("Net Grand Total", order.grandTotal - vat.amount)
                amount("VAT \(vat.percent.formatted())% (by Seller)", vat.amount)
            } else {
                amount("VAT \(vat.percent.formatted())% (by BrickLink)", order.vatChargeBrickLink)
            }
            amount("Grand Total", order.grandTotal, always: true)
                .fontWeight(.semibold)
        }
        .textSelection(.enabled)

        if !order.remarks.isEmpty {
            Section("Remarks") { Text(order.remarks).textSelection(.enabled) }
        }
    }

    @ViewBuilder
    private func amount(_ title: LocalizedStringResource, _ value: Double, always: Bool = false) -> some View {
        if always || value != 0 {
            LabeledContent { Text(value, format: currency).monospacedDigit() } label: { Text(title) }
        }
    }
}

extension BrickLink.Order.Step {
    var title: LocalizedStringResource {
        switch self {
        case .pick: "To Pick"
        case .ship: "To Ship"
        case .awaitPayment: "Waiting for Payment"
        }
    }
}

extension BrickLink.Order {
    var currencyCodeOrUSD: String { currencyCode.isEmpty ? "USD" : currencyCode }
}
