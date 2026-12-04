import BrickStoreKit
import SwiftUI

extension View {
    /// Toolbar, refresh (merging the store, never discarding) and upload for an inventory downloaded from BrickLink.
    func brickLinkInventory(_ source: BrickLink.Source, model: InventoryViewModel,
                            showsInspector: Binding<Bool>, isCompact: Bool) -> some View {
        modifier(BrickLinkInventoryModifier(source: source, model: model, showsInspector: showsInspector, isCompact: isCompact))
    }
}

private struct BrickLinkInventoryModifier: ViewModifier {
    let source: BrickLink.Source
    @Bindable var model: InventoryViewModel
    @Binding var showsInspector: Bool
    let isCompact: Bool
    @Environment(Workspace.self) private var workspace
    @Environment(WindowModel.self) private var window
    @Environment(\.openURL) private var openURL
    @State private var upload: UploadSheet.Request?
    @State private var isPicking = false
    @State private var confirmsDiscard = false

    private var document: InventoryDocument { model.document }

    func body(content: Content) -> some View {
        content
            .toolbar { toolbar }
            .refreshable { await refresh() }
            .focusedSceneValue(\.refreshAction, RefreshAction(perform: refresh))
            // Like the order list: fresh on open and when coming back, unless updated in the last 15 minutes.
            .task(id: document.state) { await refreshIfStale() }
            .onReceive(NotificationCenter.default.publisher(for: .appDidBecomeActive)) { _ in
                Task { await refreshIfStale() }
            }
            .sheet(isPresented: $isPicking) {
                switch source {
                case let .wantedList(id):
                    PickingView(pickID: "wanted-\(id)", heading: document.title, countsHave: true, lots: document.inventory.lots)
                case .allWantedLists:
                    PickingView(pickID: "wanted-all", heading: document.title, countsHave: true, lots: document.inventory.lots)
                default:
                    EmptyView()
                }
            }
            .sheet(item: $upload) { request in
                UploadSheet(request: request) {
                    model.scope = .changed
                } sync: {
                    let report = try await workspace.syncStore()
                    return (report, UploadSheet.Request(inventory: document.inventory, database: workspace.database.database))
                }
            }
    }

    private var toolbar: some ToolbarContent {
        InventoryToolbar(model: model, showsInspector: $showsInspector, isCompact: isCompact) {
            switch source {
            case .store:
                let changed = document.lotChanges.total
                let icon = model.refreshStatus.error != nil ? "bolt.horizontal.icloud"
                    : changed == 0 ? "checkmark.icloud" : "icloud.and.arrow.up"
                Menu {
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh() } }
                        .disabled(model.refreshStatus.isRefreshing)
                    Divider()
                    Button("Discard Changes", systemImage: "arrow.uturn.backward", role: .destructive) {
                        confirmsDiscard = true
                    }
                    .disabled(changed == 0)
                } label: {
                    Label("Upload Changes", systemImage: icon)
                } primaryAction: {
                    guard changed > 0 else { return }
                    upload = .init(inventory: document.inventory, database: workspace.database.database)
                }
                .badge(changed)
                .help(model.refreshStatus.error != nil ? "Couldn’t reach BrickLink"
                      : changed == 0 ? "Your store inventory is up to date" : "Upload the changed lots to your BrickLink store")
                .disabled(document.state != .ready)
                .confirmationDialog("Discard Changes?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                    Button("Discard Changes", role: .destructive) {
                        Task {
                            do { try await workspace.download(.store) } catch {
                                model.refreshStatus.error = error.localizedDescription
                            }
                        }
                    }
                } message: {
                    Text("This replaces your ^[\(changed) changed lot](inflect: true) with what’s on BrickLink. You can’t undo this.")
                }
            case .wantedList, .allWantedLists:
                Button { isPicking = true } label: { Text("Pick") }
                    .help("Check lots off as you pick them")
                    .disabled(document.state != .ready || document.inventory.lots.isEmpty)
            case .order, .cart:
                EmptyView()
            }
        } moreItems: {
            if source != .store {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await refresh() } }
                    .disabled(model.refreshStatus.isRefreshing)
            }
            if !model.isReadOnly {
                if source != .store { Divider() }
                Button("Duplicate to Parts Lists", systemImage: "plus.square.on.square") { window.duplicate(.brickLink(source), in: workspace) }
            }
            Button("Open on BrickLink", systemImage: "safari") { openURL(source.webPage) }
        }
    }

    private func refreshIfStale() async {
        guard document.state == .ready, !model.refreshStatus.isRefreshing,
              workspace.brickLinkCopies[source]?.downloaded.timeIntervalSinceNow ?? 0 < -15 * 60,
              // Unasked, a read-only copy with edits isn't replaced (refreshing saves them to the library first).
              source == .store || !document.inventory.hasChanges else { return }
        await refresh()
    }

    /// Brings the copy up to date without losing edits: the store merges, other sources are replaced
    /// (an edited copy is saved to the library first). The outcome shows in the status bar.
    private func refresh() async {
        guard !model.refreshStatus.isRefreshing else { return }
        model.refreshStatus.isRefreshing = true
        defer { model.refreshStatus.isRefreshing = false }
        do {
            let result = try await workspace.refresh(source)
            var status = InventoryViewModel.RefreshStatus()
            switch result {
            case let .merged(report): status.report = report
            case .replaced: break
            case let .replacedAfterSaving(id): status.savedEdits = id
            }
            model.refreshStatus = status
            model.subset = nil
        } catch is CancellationError {
        } catch {
            model.refreshStatus.error = error.localizedDescription
        }
    }
}

/// The status bar's account of the last refresh: "Updating…", "3 lots changed on BrickLink · Show",
/// conflicts to review, or where a read-only copy's edits were saved. Empty when there's nothing to say.
struct RefreshStatusView: View {
    @Bindable var model: InventoryViewModel
    @Environment(WindowModel.self) private var window

    var body: some View {
        let status = model.refreshStatus
        let conflicts = model.document.inventory.conflictedLots.count
        HStack(spacing: 6) {
            if status.isRefreshing {
                ProgressView().controlSize(.mini)
                Text("Updating…")
            } else if let report = status.report, report.storeChanges > 0 {
                Text("^[\(report.storeChanges) lot](inflect: true) changed on BrickLink")
                if !report.changedOnBrickLink.isEmpty {
                    showButton(.changedOnBrickLink(report.changedOnBrickLink))
                }
            } else if let saved = status.savedEdits {
                Text("Your edits were saved to Parts Lists")
                Button("Open") { window.selection = .inventory(saved) }
                    .buttonStyle(.borderless)
            }
            if conflicts > 0, !status.isRefreshing {
                if status.report?.storeChanges ?? 0 > 0 { Text(verbatim: "·") }
                Label("^[\(conflicts) conflict](inflect: true)", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    .foregroundStyle(.red)
                showButton(.conflicts)
            }
        }
    }

    private func showButton(_ subset: InventoryViewModel.LotSubset) -> some View {
        Button(model.subset == subset ? "Show All" : "Show") {
            model.subset = model.subset == subset ? nil : subset
        }
        .buttonStyle(.borderless)
    }

    /// Whether there's anything to show (the status bar adds a separator after it).
    static func isShown(for model: InventoryViewModel) -> Bool {
        let status = model.refreshStatus
        return status.isRefreshing || status.savedEdits != nil
            || status.report?.storeChanges ?? 0 > 0 || !model.document.inventory.conflictedLots.isEmpty
    }
}

/// Local vs BrickLink for a lot a store update couldn't merge, with the ways out.
struct ConflictSection: View {
    let model: InventoryViewModel
    let row: LotRow
    let conflict: BrickLink.Inventory.MergeConflict

    var body: some View {
        Section {
            if conflict.isRemovedFromStore {
                Text("This lot is no longer in your store on BrickLink, but you changed it here.")
                Button("Keep as New Lot") {
                    model.document.modify(String(localized: "Keep as New Lot")) { $0.keepAsNewLots([row.id]) }
                }
                Button("Delete Lot", role: .destructive) { model.delete([row.id]) }
            } else if let base = row.baseRow {
                ForEach(fields, id: \.self) { field in
                    LabeledContent(field.title) {
                        VStack(alignment: .trailing) {
                            Text("Here: \(displayText(field, row))")
                            Text("BrickLink: \(displayText(field, base))").foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Use BrickLink’s") {
                    model.document.modify(String(localized: "Use BrickLink’s Values")) { $0.useStoreValues(for: [row.id]) }
                }
            }
        } header: {
            Label("Changed on BrickLink Too", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                .foregroundStyle(.red)
        } footer: {
            if !conflict.isRemovedFromStore {
                Text("Your values are kept and upload with your next changes.")
            }
        }
    }

    private var fields: [LotField] { LotField.allCases.filter(conflict.fields.contains) }

    private func displayText(_ field: LotField, _ row: LotRow) -> String {
        let text = field.displayText(row)
        return text.isEmpty ? String(localized: "None") : text
    }
}

/// Downloads a BrickLink inventory that has no working copy yet.
struct BrickLinkDownloadView: View {
    let source: BrickLink.Source
    @Environment(Workspace.self) private var workspace
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if let error {
                ContentUnavailableView {
                    Label("Couldn’t Download", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") {
                        self.error = nil
                        attempt += 1
                    }
                }
            } else {
                ProgressView("Downloading…")
            }
        }
        .navigationTitle(workspace.title(for: source))
        .task(id: attempt) {
            do {
                _ = try await workspace.open(source)
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
