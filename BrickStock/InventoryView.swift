import BrickStoreKit
import SwiftUI

/// An open inventory: its lots in the chosen view mode (`LotsView`), filtering, and totals or pick progress.
struct InventoryView: View {
    let document: InventoryDocument
    @State private var model: InventoryViewModel
    @SceneStorage("showsInspector") private var showsInspector = false
    @Environment(WindowModel.self) private var window
    @Environment(Workspace.self) private var workspace
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isCompact: Bool { horizontalSizeClass == .compact }
    #else
    private let isCompact = false
    #endif

    /// - Parameters:
    ///   - startsPicking: Opens in pick mode (an order's Pick button).
    ///   - location: Shows only the lots in this storage location ("" = No Location); Locations' detail.
    init(document: InventoryDocument, startsPicking: Bool = false, location: String? = nil) {
        self.document = document
        let model = InventoryViewModel(document: document, location: location)
        model.isPicking = startsPicking
        self.model = model
    }

    var body: some View {
        brickLinkContent
            .navigationTitle(model.location.map(FilterToken.locationName) ?? document.title)
            .navigationSubtitle(subtitle)
            .purposeTitleMenu(document)
            .focusedSceneValue(document)
            .focusedSceneValue(model)
            .catalogSheet($model.catalogTask, model: model)
            .sheet(item: $model.consolidationWalk) { request in
                ConsolidationWalkView(model: model, request: request)
            }
            .sheet(isPresented: $model.isPrinting) { PrintSheet(model: model) }
            .onChange(of: document.revision, initial: true) { model.documentDidChange() }
            .sheet(item: $model.editing) { target in
                LotEditor(model: model, id: target.id)
            }
            .alert("Can’t Edit Lots", isPresented: Binding { model.editError != nil } set: { if !$0 { model.editError = nil } }) {
            } message: {
                Text(model.editError ?? "")
            }
    }

    @ViewBuilder
    private var brickLinkContent: some View {
        if case let .brickLink(source) = document.id {
            content.brickLinkInventory(source, model: model, showsInspector: $showsInspector, isCompact: isCompact)
        } else {
            content
                .toolbar {
                    InventoryToolbar(model: model, showsInspector: $showsInspector, isCompact: isCompact) {
                        Group {
                            Button("Duplicate", systemImage: "plus.square.on.square") { window.duplicate(document.id, in: workspace) }
                            Button("Export…", systemImage: "square.and.arrow.up") {
                                window.export(document, database: workspace.database.database)
                            }
                        }
                        .disabled(document.state != .ready)
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch document.state {
        case .loading:
            ProgressView("Loading…")
        case let .failed(message):
            ContentUnavailableView("Can’t Open Inventory", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        case .ready where document.inventory.lots.isEmpty:
            ContentUnavailableView {
                Label("No Lots", systemImage: "square.stack.3d.up")
            } description: {
                Text("Lots you add to this inventory appear here.")
            } actions: {
                Button("Add Items…") { model.catalogTask = .addItems }
                    .buttonStyle(.borderedProminent)
                Button("Import Lots…") { window.importRequest = ImportRequest(destination: .inventory(model)) }
            }
            .lotImportDestination(model)
        case .ready:
            LotsView(model: model, isCompact: isCompact)
                .lotImportDestination(model)
                .overlay {
                    if model.rows.isEmpty, model.scope != .all, model.subset == nil, model.filters.isEmpty {
                        EmptyScopeView(model: model)
                    } else if model.rows.isEmpty, model.subset == .missing, model.filters.isEmpty {
                        ContentUnavailableView {
                            Label("Nothing Missing", systemImage: "checkmark.circle")
                        } description: {
                            Text("You have every part this build needs.")
                        } actions: {
                            Button("Show All Lots") { model.subset = nil }
                        }
                    } else if model.rows.isEmpty, model.subset != nil, model.filters.isEmpty {
                        ContentUnavailableView {
                            Label("No Lots", systemImage: "checkmark.circle")
                        } description: {
                            Text("These lots have been resolved or deleted.")
                        } actions: {
                            Button("Show All Lots") { model.subset = nil }
                        }
                    } else if model.rows.isEmpty, model.isFiltered {
                        ContentUnavailableView.search
                    } else if model.rows.isEmpty, model.location != nil {
                        ContentUnavailableView("No Lots", systemImage: BrickLinkSection.locations.systemImage,
                                               description: Text("No lots are in this location anymore."))
                    }
                }
                .safeAreaBar(edge: .top) { ScopeBar(model: model) }
                .searchable(text: $model.searchText, tokens: $model.tokens, prompt: Text("Filter")) { token in
                    Text(token.label)
                }
                .searchSuggestions { FilterSuggestions(model: model) }
                .onSubmit(of: .search) { model.commitSearchText() }
                .safeAreaBar(edge: .bottom) {
                    if model.isPicking { PickBar(model: model) } else { StatusBar(model: model) }
                }
                .inspector(isPresented: inspectorIsPresented) {
                    if let tool = model.editTool {
                        EditToolView(model: model, request: tool)
                            .inspectorColumnWidth(min: 300, ideal: 340, max: 480)
                    } else {
                        InspectorView(model: model)
                    }
                }
        }
    }

    /// Shown while a bulk edit is in it; closing it cancels the edit, leaving the inspector as it was.
    private var inspectorIsPresented: Binding<Bool> {
        Binding { showsInspector || model.editTool != nil } set: { isPresented in
            if !isPresented, model.editTool != nil { model.editTool = nil } else { showsInspector = isPresented }
        }
    }

    /// Context for the title: what this inventory is, not its totals (those are in the status bar).
    private var subtitle: Text {
        guard document.state == .ready else { return Text(verbatim: "") }
        let account = workspace.account
        switch document.id {
        case .brickLink(.store):
            let changed = document.lotChanges.total
            let changes = changed == 0 ? Text("No changes") : Text("^[\(changed) changed lot](inflect: true)")
            guard let updated = workspace.brickLinkCopies[.store]?.downloaded else { return changes }
            let when = updated.timeIntervalSinceNow > -60
                ? Text("Updated just now") : Text("Updated \(updated, format: .relative(presentation: .named))")
            return Text("\(when) · \(changes)")
        case let .brickLink(.order(id)):
            guard let order = account.orders.value?.first(where: { $0.id == id }) else { return Text(verbatim: "") }
            var parts = DateComponents(year: order.date.year, month: order.date.month, day: order.date.day)
            parts.calendar = Calendar(identifier: .gregorian)
            let formatted = parts.date?.formatted(.dateTime.month(.abbreviated).day()) ?? order.date.description
            return Text(verbatim: "\(order.status.localizedName) · \(formatted)")
        case let .brickLink(.cart(sellerID)):
            guard let cart = account.carts.value?.first(where: { $0.sellerID == sellerID }), !cart.sellerName.isEmpty
            else { return Text(verbatim: "") }
            return Text(verbatim: cart.sellerName)
        case let .brickLink(.wantedList(id)):
            guard let list = account.wantedLists.value?.first(where: { $0.id == id }) else { return Text(verbatim: "") }
            return Text("\(list.filled.formatted(.percent.precision(.fractionLength(0)))) filled")
        case .library, .recent, .brickLink(.allWantedLists):
            return Text("^[\(document.inventory.lots.count) lot](inflect: true)")
        }
    }
}

extension View {
    /// Files dropped and text pasted onto an inventory's lots are imported into it.
    func lotImportDestination(_ model: InventoryViewModel) -> some View {
        modifier(LotImportDestination(model: model))
    }
}

private struct LotImportDestination: ViewModifier {
    let model: InventoryViewModel
    @Environment(Workspace.self) private var workspace
    @Environment(WindowModel.self) private var window

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter { $0.isFileURL && BrickLink.ImportFormat(url: $0) != nil }
                guard model.canEditLots, !files.isEmpty else { return false }
                Task { await model.importFiles(files, workspace: workspace, window: window) }
                return true
            }
            .pasteDestination(for: String.self) { strings in
                guard let text = strings.first, model.canEditLots else { return }
                Task { await model.importText(text, workspace: workspace, window: window) }
            }
    }
}

/// Totals of the selection, or of the lots shown.
private struct StatusBar: View {
    let model: InventoryViewModel

    var body: some View {
        let currencyCode = model.document.inventory.currencyCode
        HStack {
            if case .brickLink = model.document.id, RefreshStatusView.isShown(for: model) {
                RefreshStatusView(model: model)
                Divider().frame(height: 12)
            }
            if ModifyingStatusView.isShown(for: model) {
                ModifyingStatusView(model: model)
                Divider().frame(height: 12)
            }
            if let error = model.document.saveError {
                Label("Couldn’t save: \(error)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Button("Try Again") { Task { await model.document.save() } }
                Divider().frame(height: 12)
            }
            if model.selection.count > 1 {
                Text("Selected: \(StatisticsText(statistics: model.selectionStatistics, currencyCode: currencyCode, priceDigits: model.priceFractionDigits).text)")
            } else {
                PurposeStatisticsText(model: model)
                if model.isFiltered {
                    Text("(filtered from ^[\(model.document.inventory.lots.count) lot](inflect: true))")
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
    }
}

/// All · Changed · Needs Attention · Excluded, with counts; scopes without lots are left out, and the
/// bar is hidden when only All is left. Segmented when it fits, else a menu (iPhone).
private struct ScopeBar: View {
    @Bindable var model: InventoryViewModel

    var body: some View {
        let scopes = model.shownScopes
        if scopes.count > 1 {
            ViewThatFits(in: .horizontal) {
                picker(scopes).pickerStyle(.segmented).fixedSize()
                picker(scopes).pickerStyle(.menu).fixedSize()
            }
            .labelsHidden()
            .padding(.horizontal)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
        }
    }

    private func picker(_ scopes: [BrickLink.LotScope]) -> some View {
        Picker("Show", selection: $model.scope) {
            ForEach(scopes, id: \.self) { scope in
                Text("\(scope.title) (\(model.scopeCounts[scope]))").tag(scope)
            }
        }
        .accessibilityIdentifier("LotScope")
    }
}

/// A scope with no lots left (the scope bar keeps the current one while it's empty).
private struct EmptyScopeView: View {
    let model: InventoryViewModel

    var body: some View {
        ContentUnavailableView {
            switch model.scope {
            case .changed: Label("No Changed Lots", systemImage: "checkmark.circle")
            case .needsAttention: Label("Nothing Needs Attention", systemImage: "checkmark.circle")
            case .excluded, .all: Label("No Excluded Lots", systemImage: "checkmark.circle")
            }
        } description: {
            switch model.scope {
            case .changed: Text("Lots you edit appear here until they’re uploaded.")
            case .needsAttention: Text("Every lot is in the catalog, in stock and priced.")
            case .excluded, .all: Text("Lots you exclude stay in the inventory but are left out of totals and exports.")
            }
        } actions: {
            Button("Show All Lots") { model.scope = .all }
        }
    }
}

/// Filters to add as tokens for the word being typed: colors and items among the matching lots, and
/// condition/status values. After a typed `field:` (power users), that field's values.
struct FilterSuggestions: View {
    let model: InventoryViewModel

    var body: some View {
        let text = model.searchText
        let lastWord = text.hasSuffix(" ") ? "" : String(text.split(separator: " ").last ?? "")
        let head = String(text.dropLast(lastWord.count))
        if let colon = lastWord.firstIndex(of: ":") {
            let name = String(lastWord[..<colon])
            let value = lastWord[lastWord.index(after: colon)...].lowercased()
            if name.lowercased() == "location" {
                ForEach(Self.locations(in: model.document.inventory, matching: String(value)), id: \.self) { location in
                    Label(FilterToken(location: location).label, systemImage: "tray")
                        .searchCompletion(FilterToken(location: location))
                }
            } else if let field = BrickLink.Filter.fieldSuggestions(for: name).first(where: { BrickLink.Filter.shorthandName($0) == name.lowercased() }) {
                ForEach(field.enumValues.filter { value.isEmpty || $0.name.lowercased().hasPrefix(value) }, id: \.value) { entry in
                    Text(verbatim: "\(field.title): \(entry.name)")
                        .searchCompletion(head + "\(name):\(entry.name.lowercased()) ")
                }
            }
        } else if Self.query(for: text) != nil {
            // A chosen token replaces the text. Found with the filter run, off the main actor.
            ForEach(model.suggestions) { token in
                Label(token.label, systemImage: "line.3.horizontal.decrease")
                    .searchCompletion(token)
            }
        }
    }

    /// The text to suggest tokens for: two characters or more, and not a typed `field:value`.
    nonisolated static func query(for text: String) -> String? {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2, !(text.split(separator: " ").last?.contains(":") ?? false) else { return nil }
        return query
    }

    /// "Color is Blue", "Item ID is 3001", "Condition is Used"… for `word`, at most a handful.
    nonisolated static func suggestions(for word: String, in rows: [LotRow], separator: String) -> [FilterToken] {
        var colors: [String] = [], items: [String] = []
        for row in rows where colors.count < 3 || items.count < 3 {
            let color = row.lot.colorName, item = row.lot.itemID
            if colors.count < 3, !color.isEmpty, color.containsWordPrefix(word), !colors.contains(color) {
                colors.append(color)
            }
            if items.count < 3, !item.isEmpty, !items.contains(item),
               item.containsWordPrefix(word) || row.lot.itemName.containsWordPrefix(word) {
                items.append(item)
            }
        }
        var filters = colors.map { BrickLink.Filter(field: .color, comparison: .is, expression: $0) }
        filters += items.map { BrickLink.Filter(field: .itemID, comparison: .is, expression: $0) }
        for field in [LotField.condition, .status, .stockroom] {
            for entry in field.enumValues where entry.name.lowercased().hasPrefix(word.lowercased()) {
                filters.append(BrickLink.Filter(field: field, comparison: .is, expression: entry.name))
            }
        }
        let result = filters.map { FilterToken(filter: $0) }
        var found: [String] = []
        for row in rows where found.count < 3 {
            for location in row.lot.locations(separator: separator)
            where found.count < 3 && !found.contains(location) && location.lowercased().hasPrefix(word.lowercased()) {
                found.append(location)
            }
        }
        return result + found.map { FilterToken(location: $0) }
    }

    /// The inventory's locations starting with `prefix`, in order, at most ten; then "" (No Location) if lots have none.
    private static func locations(in inventory: BrickLink.Inventory, matching prefix: String) -> [String] {
        let separator = UserDefaults.standard.string(forKey: AppSettings.tagSeparator) ?? BrickLink.Lot.defaultTagSeparator
        let prefix = prefix.lowercased()
        let all = Set(inventory.lots.flatMap { $0.locations(separator: separator) })
        let found = all.filter { prefix.isEmpty || $0.lowercased().hasPrefix(prefix) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }.prefix(10).map { $0 }
        // No Location, for lots with empty remarks.
        let hasUnplaced = (prefix.isEmpty || FilterToken.locationName("").lowercased().hasPrefix(prefix))
            && inventory.lots.contains { $0.locations(separator: separator).isEmpty }
        return found + (hasUnplaced ? [""] : [])
    }
}

/// An inventory in its own window (`WindowGroup(for: InventoryID.self)`).
struct InventoryWindow: View {
    let id: InventoryID
    @Environment(Workspace.self) private var workspace
    @Environment(\.openWindow) private var openWindow
    @State private var window = WindowModel()

    var body: some View {
        NavigationStack {
            InventoryDetail(id: id)
        }
        .inventoryScene(window)
        .task { await workspace.start() }
        // Files opened or created from this window get their own windows.
        .onChange(of: window.selection) {
            if case let .inventory(other) = window.selection, other != id { openWindow(value: other) }
            window.selection = nil
        }
    }
}
