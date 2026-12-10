import BrickStoreKit
import SwiftUI

/// File and Edit menu commands, routed to the focused window and inventory through focused values.
struct AppCommands: Commands {
    let workspace: Workspace
    @FocusedValue(WindowModel.self) private var window
    @FocusedValue(InventoryDocument.self) private var document
    @FocusedValue(InventoryViewModel.self) private var inventory
    @FocusedValue(\.sceneUndoManager) private var sceneUndoManager
    @FocusedValue(\.refreshAction) private var refresh
    @Environment(\.openWindow) private var openWindow
    @AppStorage(PictureSize.storageKey) private var pictureSize = PictureSize.medium.rawValue
    @AppStorage(AppSettings.lotViewMode) private var viewMode = LotViewMode.table

    var body: some Commands {
        SidebarCommands()
        InspectorCommands()

        CommandGroup(replacing: .newItem) {
            Button("New Inventory") { newInventory() }
                .keyboardShortcut("n")
            Button("New Window") { openWindow(id: BrickStockApp.mainWindowID) }
                .keyboardShortcut("n", modifiers: [.option, .command])
            Divider()
            // One Open for everything: .bsx opens in place, BrickLink XML and CSV/TSV become library inventories.
            // Importing into the current inventory is a drop or paste onto its table. The sidebar's library
            // lists external files, so there's no Open Recent.
            Button("Open…") { window?.isImporting = true }
                .keyboardShortcut("o")
                .disabled(window == nil)
        }

        // Inventories autosave: no Save / Save As. Duplicate and Export, like Pages and Numbers.
        CommandGroup(replacing: .saveItem) {}

        CommandGroup(replacing: .importExport) {
            Button("Duplicate") { if let document { window?.duplicate(document.id, in: workspace) } }
                .keyboardShortcut("s", modifiers: [.shift, .command])
                .disabled(document?.state != .ready || window == nil)
            Button("Export…") { if let document { window?.export(document, catalog: workspace.catalog.catalog) } }
                .disabled(document?.state != .ready || window == nil)
        }

        CommandGroup(replacing: .printItem) {
            Button("Create Listing…") { inventory?.listingRequest = ListingRequest() }
                .disabled(inventory == nil || document?.state != .ready)
            Button("Print…") { inventory?.isPrinting = true }
                .keyboardShortcut("p")
                .disabled(inventory == nil || document?.state != .ready)
        }

        // Each inventory has its own undo history, so Undo/Redo target the inventory shown in the
        // key window, falling back to the window's own undo manager.
        CommandGroup(replacing: .undoRedo) {
            if let document {
                Button(document.undoMenuItemTitle) { document.undo() }
                    .keyboardShortcut("z")
                    .disabled(!document.canUndo)
                Button(document.redoMenuItemTitle) { document.redo() }
                    .keyboardShortcut("z", modifiers: [.shift, .command])
                    .disabled(!document.canRedo)
            } else {
                Button("Undo") { sceneUndoManager?.undo() }
                    .keyboardShortcut("z")
                    .disabled(sceneUndoManager == nil)
                Button("Redo") { sceneUndoManager?.redo() }
                    .keyboardShortcut("z", modifiers: [.shift, .command])
                    .disabled(sceneUndoManager == nil)
            }
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Add Items…") { inventory?.catalogTask = .addItems }
                .keyboardShortcut("n", modifiers: [.shift, .command])
                .disabled(inventory == nil || document?.state != .ready)
            Button("Change Item…") { if let inventory { inventory.catalogTask = .changeItem(inventory.selection) } }
                .keyboardShortcut("i", modifiers: [.shift, .command])
                .disabled(inventory?.selection.isEmpty ?? true)
            Button("Change Color…") { if let inventory { inventory.catalogTask = .changeColor(inventory.selection) } }
                .disabled(inventory.map { !$0.canChangeColor(of: $0.selection) } ?? true)
            Button("Part Out…") { if let inventory { inventory.catalogTask = .partOut(inventory.selection) } }
                .disabled(inventory.map { !$0.canPartOut($0.selection) } ?? true)
            Toggle("Exclude", isOn: inventory.map { $0.statusToggle(.exclude, for: $0.selection) } ?? .constant(false))
                .disabled(inventory.map { !$0.canToggleExclude($0.selection) } ?? true)
            Divider()
            // Bulk edits with options; plain field changes are edited in the cells and the inspector.
            EditToolButtons(model: inventory)
                .disabled(inventory?.canEditLots != true || inventory?.document.inventory.lots.isEmpty != false)
        }

        CommandGroup(before: .toolbar) {
            ForEach(Array(LotViewMode.allCases.enumerated()), id: \.element) { index, mode in
                Toggle(isOn: Binding { viewMode == mode } set: { if $0 { viewMode = mode } }) {
                    switch mode {
                    case .table: Text("as Table")
                    case .rows: Text("as Cards")
                    case .cards: Text("as Grid")
                    }
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
            Divider()
            Toggle("Pick Mode", isOn: Binding { inventory?.isPicking ?? false } set: { inventory?.isPicking = $0 })
                .disabled(inventory == nil || document?.inventory.lots.isEmpty != false)
            Divider()
        }

        CommandGroup(after: .toolbar) {
            Picker("Picture Size", selection: $pictureSize) {
                ForEach(PictureSize.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Button("Zoom In") { pictureSize = (PictureSize(rawValue: pictureSize)?.larger ?? .large).rawValue }
                .keyboardShortcut("+")
                .disabled(pictureSize >= PictureSize.large.rawValue)
            Button("Zoom Out") { pictureSize = (PictureSize(rawValue: pictureSize)?.smaller ?? .small).rawValue }
                .keyboardShortcut("-")
                .disabled(pictureSize <= PictureSize.small.rawValue)
            Divider()
        }

        CommandGroup(before: .sidebar) {
            Button("Refresh") { Task { await refresh?() } }
                .keyboardShortcut("r")
                .disabled(refresh == nil)
            Divider()
        }

        CommandGroup(after: .help) {
            BrickStockApp.links()
        }

        CommandGroup(after: .appInfo) {
            Button("Check for Catalog Update") { workspace.catalog.checkForUpdates(force: true) }
                .disabled(workspace.catalog.state == .loading || workspace.catalog.state == .updating)
        }
    }

    private func newInventory() {
        if let window {
            window.newInventory(in: workspace)
        } else {
            Task {
                if let id = try? await workspace.newInventory(named: String(localized: "Untitled"),
                                                          currencyCode: AppSettings.newInventoryCurrency) { openWindow(value: id) }
            }
        }
    }
}

extension InventoryDocument {
    /// "Undo Delete Lots", localized by Foundation; reading the mirrored name keeps menus current.
    var undoMenuItemTitle: String {
        undoManager.undoMenuTitle(forUndoActionName: undoActionName)
    }

    var redoMenuItemTitle: String {
        undoManager.redoMenuTitle(forUndoActionName: redoActionName)
    }
}
