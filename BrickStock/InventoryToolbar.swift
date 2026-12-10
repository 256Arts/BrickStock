import BrickStoreKit
import SwiftUI

/// The toolbar of an open inventory, grouped [Add Items] [purpose actions] [source actions] [View, More] [Inspector].
/// One builder for local and BrickLink inventories so the groups keep their order.
struct InventoryToolbar<SourceActions: View, MoreItems: View>: ToolbarContent {
    let model: InventoryViewModel
    @Binding var showsInspector: Bool
    let isCompact: Bool
    let sourceActions: SourceActions
    let moreItems: MoreItems

    init(model: InventoryViewModel, showsInspector: Binding<Bool>, isCompact: Bool,
         @ViewBuilder sourceActions: () -> SourceActions,
         @ViewBuilder moreItems: () -> MoreItems) {
        self.model = model
        _showsInspector = showsInspector
        self.isCompact = isCompact
        self.sourceActions = sourceActions()
        self.moreItems = moreItems()
    }

    private var document: InventoryDocument { model.document }
    private var isReady: Bool { document.state == .ready }
    private var hasLots: Bool { isReady && !document.inventory.lots.isEmpty }

    var body: some ToolbarContent {
        if isCompact {
            // No menu bar here, and shake-to-undo targets the window, not the inventory.
            // SwiftUI has no standard undo/redo toolbar items; these use UIKit's system item symbols.
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Undo", systemImage: "arrow.uturn.backward") { document.undo() }
                    .disabled(!hasLots || !document.canUndo)
                Button("Redo", systemImage: "arrow.uturn.forward") { document.redo() }
                    .disabled(!hasLots || !document.canRedo)
            }
            .visibilityPriority(.high)
            ToolbarSpacer(.fixed, placement: .primaryAction)
            #if os(iOS)
            ToolbarItem(placement: .secondaryAction) { EditButton() }
            #endif
        }
        if !model.isReadOnly {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Add Items", systemImage: "plus") { model.catalogTask = .addItems }
                    .help("Add items from the catalog")
                    .disabled(!isReady)
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        if PurposeActions.hasActions(document) {
            ToolbarItemGroup(placement: .primaryAction) { PurposeActions(model: model) }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        if SourceActions.self != EmptyView.self {
            ToolbarItemGroup(placement: .primaryAction) { sourceActions }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        ToolbarItem(placement: .primaryAction) {
            LotViewMenu(model: model, isCompact: isCompact)
                .disabled(!hasLots)
        }
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                moreItems
                if hasLots {
                    // Apply to the selection, or every lot when nothing is selected.
                    if !model.availableTools.isEmpty {
                        Section { EditToolButtons(model: model) }
                    }
                    Divider()
                    Button("Create Listing…", systemImage: "tag") { model.listingRequest = ListingRequest() }
                    Button("Print…", systemImage: "printer") { model.isPrinting = true }
                }
                #if !os(macOS)
                // Mac has these in the Help menu.
                Divider()
                Menu("About App", systemImage: "info.circle") { BrickStockApp.links() }
                #endif
            }
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Button("Inspector", systemImage: "sidebar.right") { showsInspector.toggle() }
                .disabled(!hasLots)
        }
    }
}

extension InventoryToolbar where SourceActions == EmptyView {
    init(model: InventoryViewModel, showsInspector: Binding<Bool>, isCompact: Bool,
         @ViewBuilder moreItems: () -> MoreItems) {
        self.init(model: model, showsInspector: showsInspector, isCompact: isCompact,
                  sourceActions: { EmptyView() }, moreItems: moreItems)
    }
}
