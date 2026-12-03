import BrickStoreKit
import SwiftUI

/// How Carts sorts.
enum CartSort: String, CaseIterable, Identifiable {
    case store, seller, total, lots

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .store: "Store"
        case .seller: "Seller"
        case .total: "Total"
        case .lots: "Lots"
        }
    }

    /// Names A to Z; biggest first.
    func areInIncreasingOrder(_ a: BrickLink.Cart, _ b: BrickLink.Cart) -> Bool {
        switch self {
        case .store: a.storeName.localizedStandardCompare(b.storeName) == .orderedAscending
        case .seller: a.sellerName.localizedStandardCompare(b.sellerName) == .orderedAscending
        case .total: a.total > b.total
        case .lots: a.lotCount > b.lotCount
        }
    }
}

/// Shopping carts, domestic first, listed in their own column next to the selected cart's lots.
struct CartsView: View {
    @Bindable var window: WindowModel
    @Environment(Workspace.self) private var workspace
    @AppStorage("carts.sort") private var sort = CartSort.store

    private var account: BrickLinkAccount { workspace.account }

    var body: some View {
        let carts = (account.carts.value ?? []).sorted(by: sort.areInIncreasingOrder)
        List(selection: $window.selectedCart) {
            ForEach([true, false], id: \.self) { domestic in
                let section = carts.filter { $0.domestic == domestic }
                if !section.isEmpty {
                    Section(domestic ? "Domestic" : "International") {
                        ForEach(section) { CartRow(cart: $0) }
                    }
                }
            }
        }
        // Two-line rows: macOS lists otherwise keep single-line row heights.
        .environment(\.defaultMinListRowHeight, 44)
        .contextMenu(forSelectionType: BrickLink.Cart.ID.self) { ids in
            if ids.count == 1, let id = ids.first {
                SourceMenuItems(source: .cart(sellerID: id), window: window)
            }
        }
        .overlay {
            if carts.isEmpty {
                RemoteEmptyView(title: "No Shopping Carts", systemImage: "cart", status: account.carts.status,
                                hasValue: account.carts.value != nil, retry: refresh)
            }
        }
        .refreshable { await refresh() }
        .focusedSceneValue(\.refreshAction, RefreshAction(perform: refresh))
        .safeAreaBar(edge: .bottom) {
            RemoteStatusBar(status: account.carts.status, lastUpdated: account.carts.lastUpdated)
        }
        .navigationTitle("Carts")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                SortMenu(selection: $sort) { Text($0.title) }
            }
        }
        .task { if account.carts.lastUpdated == nil { await refresh() } }
    }

    private func refresh() async { _ = try? await account.updateCarts() }
}

private extension BrickLink.Cart {
    var currencyCodeOrUSD: String { currencyCode.isEmpty ? "USD" : currencyCode }
}

private struct CartRow: View {
    let cart: BrickLink.Cart

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(flagEmoji(cart.countryCode)) \(cart.storeName)")
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text("\(cart.sellerName) · ^[\(cart.lotCount) lot](inflect: true) · ^[\(cart.itemCount) item](inflect: true)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(cart.total, format: .currency(code: cart.currencyCodeOrUSD))
                .monospacedDigit()
        }
    }
}

/// How Wanted Lists sorts.
enum WantedListSort: String, CaseIterable, Identifiable {
    case name, lots, itemsLeft, filled

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .name: "Name"
        case .lots: "Lots"
        case .itemsLeft: "Items Left"
        case .filled: "Filled"
        }
    }

    /// Names A to Z; biggest and furthest along first.
    func areInIncreasingOrder(_ a: BrickLink.WantedList, _ b: BrickLink.WantedList) -> Bool {
        switch self {
        case .name: a.name.localizedStandardCompare(b.name) == .orderedAscending
        case .lots: a.lotCount > b.lotCount
        case .itemsLeft: a.itemLeftCount > b.itemLeftCount
        case .filled: a.filled > b.filled
        }
    }
}

/// Wanted lists, listed in their own column next to the selected list's lots.
struct WantedListsView: View {
    @Bindable var window: WindowModel
    @Environment(Workspace.self) private var workspace
    @AppStorage("wantedLists.sort") private var sort = WantedListSort.name

    private var account: BrickLinkAccount { workspace.account }

    var body: some View {
        let lists = (account.wantedLists.value ?? []).sorted(by: sort.areInIncreasingOrder)
        List(selection: $window.selectedSource) {
            if !lists.isEmpty {
                Label("All Wanted Lists", systemImage: "heart.text.square")
                    .fontWeight(.medium)
                    .tag(BrickLink.Source.allWantedLists)
            }
            ForEach(lists) { list in
                WantedListRow(list: list).tag(BrickLink.Source.wantedList(list.id))
            }
        }
        // Multi-line rows: macOS lists otherwise keep single-line row heights.
        .environment(\.defaultMinListRowHeight, 44)
        .contextMenu(forSelectionType: BrickLink.Source.self) { sources in
            if sources.count == 1, let source = sources.first {
                SourceMenuItems(source: source, window: window)
            }
        }
        .overlay {
            if lists.isEmpty {
                RemoteEmptyView(title: "No Wanted Lists", systemImage: "heart", status: account.wantedLists.status,
                                hasValue: account.wantedLists.value != nil, retry: refresh)
            }
        }
        .refreshable { await refresh() }
        .focusedSceneValue(\.refreshAction, RefreshAction(perform: refresh))
        .safeAreaBar(edge: .bottom) {
            RemoteStatusBar(status: account.wantedLists.status, lastUpdated: account.wantedLists.lastUpdated)
        }
        .navigationTitle("Wanted Lists")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                SortMenu(selection: $sort) { Text($0.title) }
            }
        }
        .task { if account.wantedLists.lastUpdated == nil { await refresh() } }
    }

    private func refresh() async { _ = try? await account.updateWantedLists() }
}

private struct WantedListRow: View {
    let list: BrickLink.WantedList

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(list.name)
                    .fontWeight(.medium)
                    .lineLimit(1)
                if !list.description.isEmpty {
                    Text(list.description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text("^[\(list.lotCount) lot](inflect: true) · \(list.itemLeftCount) of ^[\(list.itemCount) item](inflect: true) left")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            FilledGauge(filled: list.filled)
                .frame(width: 96)
        }
    }
}

/// How much of a wanted list is filled: a bar and the percentage.
private struct FilledGauge: View {
    let filled: Double

    var body: some View {
        HStack(spacing: 6) {
            ProgressView(value: filled)
                .accessibilityLabel("Filled")
            Text(filled, format: .percent.precision(.fractionLength(0)))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 36, alignment: .trailing)
        }
    }
}

/// A list column's Sort By menu.
private struct SortMenu<Sort: CaseIterable & Identifiable & Hashable, Title: View>: View where Sort.AllCases: RandomAccessCollection {
    @Binding var selection: Sort
    @ViewBuilder var title: (Sort) -> Title

    var body: some View {
        Menu {
            Picker("Sort By", selection: $selection) {
                ForEach(Sort.allCases) { title($0).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Sort By", systemImage: "arrow.up.arrow.down")
        }
    }
}
