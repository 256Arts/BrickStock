import BrickStoreKit
import SwiftUI

/// Browses and searches the whole catalog: item type and category, a search field that keeps
/// focus while the arrow keys move the selection, and results as pictures or a list.
///
/// `choose` is the primary action: double-click or Return on a Mac, a tap on iPhone and iPad.
struct ItemBrowser: View {
    @Bindable var model: ItemBrowserModel
    /// A category list beside the results (wide layouts); otherwise categories are a menu.
    var showsCategoryList = false
    var choose: (BrickLink.Item) -> Void

    @AppStorage("catalogLayout") private var layout = Layout.pictures
    @FocusState private var isSearchFocused: Bool
    @State private var gridColumns = 1
    @State private var filterPopover: FilterPopover?

    enum FilterPopover: Identifiable {
        case color, years
        var id: Self { self }
    }

    enum Layout: String, CaseIterable {
        case pictures, list
    }

    var body: some View {
        HStack(spacing: 0) {
            if showsCategoryList {
                CategoryList(model: model)
                    .frame(width: 210)
                Divider()
            }
            VStack(spacing: 0) {
                header
                Divider()
                results
            }
        }
        // Start typing right away (`defaultFocus` loses to the category list in sheets).
        .task(id: model.index == nil) { isSearchFocused = true }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 8) {
            searchField
            HStack(spacing: 12) {
                Picker("Item Type", selection: $model.itemTypeIndex) {
                    Text("All Types").tag(Int?.none)
                    Divider()
                    ForEach(model.catalog?.itemTypes ?? []) { type in
                        Text(type.name).tag(Optional(type.index))
                    }
                }
                .fixedSize()
                if !showsCategoryList {
                    Picker("Category", selection: $model.categoryIndex) {
                        Text("All Categories").tag(Int?.none)
                        Divider()
                        ForEach(model.categories) { category in
                            Text(category.name).tag(Optional(category.index))
                        }
                    }
                    .frame(maxWidth: 220)
                }
                Spacer(minLength: 0)
                Menu("Sort and Filter", systemImage: "line.3.horizontal.decrease") {
                    Picker("Sort By", selection: $model.order) {
                        Text("Item ID").tag(BrickLink.ItemOrder.id)
                        Text("Name").tag(BrickLink.ItemOrder.name)
                        Text("Year Released").tag(BrickLink.ItemOrder.yearReleased)
                    }
                    Toggle("Only Items with Inventories", isOn: $model.requiresInventory)
                    Divider()
                    Button("Color: \(model.filterColor?.name ?? String(localized: "Any Color"))…", systemImage: "paintpalette") {
                        filterPopover = .color
                    }
                    Button("Years…", systemImage: "calendar") { filterPopover = .years }
                }
                .popover(item: $filterPopover) { popover in
                    switch popover {
                    case .color: colorFilter
                    case .years: yearFilter
                    }
                }
                .labelStyle(.iconOnly)
                .menuIndicator(.hidden)
                .fixedSize()
                Picker("Layout", selection: $layout) {
                    Label("Pictures", systemImage: "square.grid.2x2").tag(Layout.pictures)
                    Label("List", systemImage: "list.bullet").tag(Layout.list)
                }
                .pickerStyle(.segmented)
                .labelStyle(.iconOnly)
                .fixedSize()
            }
            .labelsHidden()
            activeFilters
        }
        .padding(12)
    }

    // MARK: Filters

    private var colorFilter: some View {
        VStack(spacing: 0) {
            if let catalog = model.catalog {
                ColorChooser(catalog: catalog, item: nil, selection: Binding {
                    model.filterColor
                } set: { model.colorIndex = $0?.index }) { _ in filterPopover = nil }
            }
            Divider()
            Button("Any Color") {
                model.colorIndex = nil
                filterPopover = nil
            }
            .disabled(model.colorIndex == nil)
            .padding(10)
        }
        .frame(minWidth: 300, idealWidth: 320, minHeight: 360, idealHeight: 480)
        .presentationCompactAdaptation(.sheet)
    }

    private var yearFilter: some View {
        Form {
            TextField("From", value: $model.minYear, format: .number.grouping(.never), prompt: Text("Released"))
            TextField("To", value: $model.maxYear, format: .number.grouping(.never), prompt: Text("Last produced"))
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            Button("Any Year") {
                model.minYear = nil
                model.maxYear = nil
            }
            .disabled(model.minYear == nil && model.maxYear == nil)
        }
        .formStyle(.grouped)
        .frame(minWidth: 260, idealWidth: 280, minHeight: 180)
        .presentationCompactAdaptation(.sheet)
    }

    /// Color and year filters hide items without a visible reason, so they're listed here.
    @ViewBuilder
    private var activeFilters: some View {
        if model.hasAttributeFilters {
            HStack(spacing: 8) {
                if let color = model.filterColor {
                    FilterChip(title: color.name, swatch: color) { model.colorIndex = nil }
                }
                if model.minYear != nil || model.maxYear != nil {
                    FilterChip(title: yearTitle, swatch: nil) {
                        model.minYear = nil
                        model.maxYear = nil
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var yearTitle: String {
        switch (model.minYear, model.maxYear) {
        case let (min?, max?): "\(min)–\(max)"
        case let (min?, nil): String(localized: "\(min) or later")
        case let (nil, max?): String(localized: "Up to \(max)")
        default: ""
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search Catalog", text: $model.searchText,
                      prompt: Text("Item ID, name or part color code"))
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .focused($isSearchFocused)
                .onSubmit { if let item = model.selectedItem ?? model.results.first { choose(item) } }
                // Spotlight-style: typing stays in the field while the arrows pick a result.
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    let step = layout == .pictures ? gridColumns : 1
                    model.moveSelection(by: press.key == .upArrow ? -step : step)
                    return .handled
                }
            if model.isSearching {
                ProgressView().controlSize(.small)
            }
            if !model.searchText.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { model.searchText = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.fill.tertiary, in: .capsule)
    }

    // MARK: Results

    @ViewBuilder
    private var results: some View {
        if model.isUnavailable {
            ContentUnavailableView("Catalog Unavailable", systemImage: "books.vertical",
                                   description: Text("The BrickLink catalog hasn’t been downloaded yet."))
        } else if model.index == nil {
            ProgressView("Loading Catalog…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.matches.isEmpty, !model.isSearching {
            if model.searchText.isEmpty {
                ContentUnavailableView("No Items", systemImage: "square.dashed",
                                       description: Text("No items match the chosen filters."))
            } else {
                ContentUnavailableView.search(text: model.searchText)
            }
        } else {
            switch layout {
            case .pictures: grid
            case .list: list
            }
        }
    }

    private var grid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.cellWidth), spacing: Self.spacing)],
                          spacing: Self.spacing) {
                    ForEach(model.results, id: \.self) { item in
                        ItemCell(item: item, color: model.pictureColor(for: item), isSelected: model.selectedItem == item)
                            .id(item)
                            #if os(macOS)
                            .onTapGesture(count: 2) { choose(item) }
                            .simultaneousGesture(TapGesture().onEnded { model.selectedItem = item })
                            #else
                            .onTapGesture {
                                model.selectedItem = item
                                choose(item)
                            }
                            #endif
                    }
                }
                .padding(Self.spacing)
                truncationFooter
            }
            .onGeometryChange(for: Int.self) { geometry in
                // `.adaptive` fits as many minimum-width columns as possible.
                max(1, Int((geometry.size.width - Self.spacing) / (Self.cellWidth + Self.spacing)))
            } action: { gridColumns = $0 }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                switch press.key {
                case .upArrow: model.moveSelection(by: -gridColumns)
                case .downArrow: model.moveSelection(by: gridColumns)
                case .leftArrow: model.moveSelection(by: -1)
                default: model.moveSelection(by: 1)
                }
                return .handled
            }
            .onKeyPress(.return) {
                guard let item = model.selectedItem else { return .ignored }
                choose(item)
                return .handled
            }
            .onChange(of: model.selectedItem) {
                if let item = model.selectedItem { proxy.scrollTo(item) }
            }
            .task(id: model.resultsRevision) {
                // New results (and the first ones): after a layout pass, so the lazy container finds the item.
                await Task.yield()
                if let item = model.selectedItem { proxy.scrollTo(item, anchor: .center) }
            }
        }
    }

    private static let cellWidth: CGFloat = 116
    private static let spacing: CGFloat = 10

    private var list: some View {
        ScrollViewReader { proxy in
            List(selection: $model.selectedItem) {
                ForEach(model.results, id: \.self) { item in
                    ItemRow(item: item, color: model.pictureColor(for: item))
                        .id(item)
                }
                truncationFooter
                    .selectionDisabled()
            }
            .contextMenu(forSelectionType: BrickLink.Item.self) { _ in
            } primaryAction: { items in
                guard let item = items.first else { return }
                model.selectedItem = item
                choose(item)
            }
            .onChange(of: model.selectedItem) {
                if let item = model.selectedItem { proxy.scrollTo(item) }
            }
            .task(id: model.resultsRevision) {
                // New results (and the first ones): after a layout pass, so the lazy container finds the item.
                await Task.yield()
                if let item = model.selectedItem { proxy.scrollTo(item, anchor: .center) }
            }
        }
    }

    @ViewBuilder
    private var truncationFooter: some View {
        if model.isTruncated {
            Button("Show All \(model.matches.count.formatted()) Items") { model.showsAllResults = true }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity)
                .padding()
        }
    }
}

/// An active filter with a button to remove it.
private struct FilterChip: View {
    let title: String
    let swatch: BrickLink.Color?
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let swatch { ColorSwatch(color: swatch, size: 12) }
            Text(title).lineLimit(1)
            Button("Remove Filter", systemImage: "xmark.circle.fill", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.fill.tertiary, in: .capsule)
    }
}

/// "All Categories" and the item type's categories.
private struct CategoryList: View {
    @Bindable var model: ItemBrowserModel
    private static let all = -1

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: Binding { model.categoryIndex ?? Self.all } set: { model.categoryIndex = $0 == Self.all ? nil : $0 }) {
                Label("All Categories", systemImage: "square.grid.3x3")
                    .tag(Self.all)
                Section(model.itemTypeIndex.flatMap { model.catalog?.itemTypes[$0].name } ?? String(localized: "Categories")) {
                    ForEach(model.categories) { category in
                        Text(category.name)
                            .lineLimit(2)
                            .tag(category.index)
                            .id(category.index)
                    }
                }
            }
            .listStyle(.sidebar)
            .onChange(of: model.index == nil, initial: true) {
                if let category = model.categoryIndex { proxy.scrollTo(category, anchor: .center) }
            }
        }
    }
}

/// A result in the pictures layout.
private struct ItemCell: View {
    let item: BrickLink.Item
    let color: BrickLink.Color?
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 4) {
            LotPicture(item: item, color: color)
                .frame(height: 72)
                .padding(6)
                .background(.background.secondary, in: .rect(cornerRadius: 8))
            Text(item.name)
                .font(.caption)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.center)
            Text(item.id)
                .font(.caption2)
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
        }
        .padding(6)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 10).fill(.tint.opacity(0.25))
            }
        }
        .contentShape(.rect(cornerRadius: 10))
        .help(Text(verbatim: "\(item.id) \(item.name)"))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A result in the list layout.
struct ItemRow: View {
    let item: BrickLink.Item
    var color: BrickLink.Color?

    var body: some View {
        HStack(spacing: 10) {
            LotPicture(item: item, color: color)
                .frame(width: 44, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .lineLimit(2)
                Text(verbatim: [item.id, item.category?.name, item.yearReleased.map(String.init)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}
