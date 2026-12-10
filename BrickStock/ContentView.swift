import AppIntents
import BrickStoreKit
import SwiftUI

/// The main window: BrickLink sources and the library in the sidebar, the selection in the detail.
struct ContentView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.undoManager) private var sceneUndoManager
    @State private var window = WindowModel()
    @SceneStorage("selection") private var storedSelection: SidebarItem?

    var body: some View {
        splitView
            .inventoryScene(window)
            .focusedSceneValue(\.sceneUndoManager, sceneUndoManager)
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .task {
                await workspace.start()
                // A screenshot run's demo library stays out of Spotlight and Shortcuts.
                if !ScreenshotMode.isActive { await BrickStockShortcuts.update(for: workspace) }
            }
            // Inventories opened from Siri, Shortcuts or Spotlight (the first window to see it shows it).
            .onChange(of: workspace.requestedInventory, initial: true) {
                guard let id = workspace.requestedInventory else { return }
                workspace.requestedInventory = nil
                window.selection = .inventory(id)
            }
            .onChange(of: workspace.library.items) {
                guard !ScreenshotMode.isActive else { return }
                Task { await BrickStockShortcuts.update(for: workspace) }
            }
            // The app icon's badge follows the orders to pick, ship or invoice.
            .onChange(of: workspace.actionableOrderCount, initial: true) {
                OrderAlerts.updateBadge(count: workspace.actionableOrderCount)
            }
            // A tapped new-order notification.
            .onChange(of: NotificationRouter.shared.showsOrders, initial: true) {
                guard NotificationRouter.shared.showsOrders else { return }
                NotificationRouter.shared.showsOrders = false
                window.selection = .brickLink(.orders)
            }
            .onAppear { if window.selection == nil { window.selection = storedSelection } }
            .onChange(of: window.selection) { storedSelection = window.selection }
            .onChange(of: scenePhase) {
                if scenePhase == .active { workspace.library.refresh() }
            }
            .screenshotModeStatus()
    }

    /// Order, cart, wanted list and location sections are three columns — sidebar, list, selection — everything else two.
    @ViewBuilder
    private var splitView: some View {
        if workspace.account.hasAccessToken, let section = window.selection?.listSection {
            NavigationSplitView(preferredCompactColumn: $window.compactColumn) {
                SidebarView(window: window)
                    .navigationSplitViewColumnWidth(min: 240, ideal: 260, max: 400)
            } content: {
                Group {
                    switch section {
                    case .orders: OrdersView(kind: .received, window: window)
                    case .placedOrders: OrdersView(kind: .placed, window: window)
                    case .carts: CartsView(window: window)
                    case .locations: LocationsView(window: window)
                    case .wantedLists, .storeInventory: WantedListsView(window: window)
                    }
                }
                .id(section)
                .navigationSplitViewColumnWidth(min: 280, ideal: 340, max: 480)
            } detail: {
                if section == .locations {
                    LocationDetail(location: window.selectedLocation)
                        .id(window.selectedLocation)
                } else {
                    SourceDetail(section: section, source: window.selectedSource)
                        .id(window.selectedSource)
                }
            }
        } else {
            NavigationSplitView(preferredCompactColumn: Binding {
                window.compactColumn == .content ? .detail : window.compactColumn
            } set: {
                window.compactColumn = $0
            }) {
                SidebarView(window: window)
                    .navigationSplitViewColumnWidth(min: 240, ideal: 260, max: 400)
            } detail: {
                DetailView(selection: window.selection)
            }
        }
    }
}

/// What's selected in a list column: an order's page (from which Open as Inventory pushes its lots),
/// or a cart's or wanted list's lots.
private struct SourceDetail: View {
    let section: BrickLinkSection
    let source: BrickLink.Source?
    @State private var path = NavigationPath()

    var body: some View {
        switch source {
        case let .order(orderID):
            NavigationStack(path: $path) {
                OrderView(orderID: orderID) { picking in
                    path.append(OrderInventoryDestination(orderID: orderID, startsPicking: picking))
                }
                .navigationDestination(for: OrderInventoryDestination.self) { destination in
                    InventoryDetail(id: .brickLink(.order(destination.orderID)), startsPicking: destination.startsPicking)
                }
            }
        case let source?:
            InventoryDetail(id: .brickLink(source))
        case nil:
            switch section {
            case .carts: ContentUnavailableView("No Cart Selected", systemImage: section.systemImage)
            case .wantedLists: ContentUnavailableView("No Wanted List Selected", systemImage: section.systemImage)
            default: ContentUnavailableView("No Order Selected", systemImage: section.systemImage)
            }
        }
    }
}

/// A store location's lots: the store inventory's lot table, narrowed to that location.
private struct LocationDetail: View {
    let location: String?

    var body: some View {
        if let location {
            InventoryDetail(id: .brickLink(.store), location: location)
        } else {
            ContentUnavailableView("No Location Selected", systemImage: BrickLinkSection.locations.systemImage)
        }
    }
}

private struct DetailView: View {
    let selection: SidebarItem?
    @Environment(Workspace.self) private var workspace

    var body: some View {
        switch selection {
        case nil:
            ContentUnavailableView("No Inventory Selected", systemImage: "square.stack.3d.up",
                                   description: Text("Choose an inventory in the sidebar, or open a BrickStock file."))
        case let .brickLink(section):
            BrickLinkSectionView(section: section)
                .id(section)
        case let .inventory(id):
            InventoryDetail(id: id)
                .id(id)
        }
    }
}

/// Shows an inventory by id (the main window's detail and inventory windows).
struct InventoryDetail: View {
    let id: InventoryID
    /// Opens in pick mode (an order's Pick button).
    var startsPicking = false
    /// Shows only the lots in this storage location ("" = No Location); Locations' detail.
    var location: String?
    @Environment(Workspace.self) private var workspace

    var body: some View {
        // Opening is idempotent; the workspace keeps one document per inventory.
        if case let .brickLink(source) = id, workspace.brickLinkCopies[source] == nil {
            BrickLinkDownloadView(source: source)
        } else if let document = workspace.document(for: id) {
            InventoryView(document: document, startsPicking: startsPicking, location: location)
                // "This inventory" for Siri and Apple Intelligence.
                .appEntityIdentifier(EntityIdentifier(for: InventoryEntity.self, identifier: id.description))
        } else {
            ContentUnavailableView("Inventory Not Found", systemImage: "questionmark.folder",
                                   description: Text("The file may have been moved or deleted."))
        }
    }
}

/// A BrickLink section in the two-column window: the store inventory, or the sign-in prompt.
/// Signed in, the other sections list in their own column (`ContentView.splitView`).
private struct BrickLinkSectionView: View {
    let section: BrickLinkSection
    @Environment(Workspace.self) private var workspace
    @Environment(WindowModel.self) private var window

    var body: some View {
        if workspace.account.hasAccessToken {
            InventoryDetail(id: .brickLink(.store))
        } else {
            SignInPrompt(section: section, window: window)
        }
    }
}

extension FocusedValues {
    /// The window's own undo manager, for Undo/Redo when no inventory is shown.
    @Entry var sceneUndoManager: UndoManager?
}

#Preview {
    ContentView()
        .environment(Workspace())
}
