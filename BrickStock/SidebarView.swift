import BrickStoreKit
import SwiftUI

struct SidebarView: View {
    @Bindable var window: WindowModel
    @Environment(Workspace.self) private var workspace
    @State private var pendingDelete: InventoryID?
    @State private var showsAccount = false

    var body: some View {
        List(selection: $window.selection) {
            if workspace.account.hasAccessToken {
                Section("My BrickLink Store") { rows(BrickLinkSection.store) }
                Section("Buying") {
                    rows(BrickLinkSection.buying)
                    if workspace.account.authenticationError != nil {
                        SignInRow(message: "BrickLink no longer accepts your access token.", button: "Sign In Again…",
                                  window: window)
                    }
                }
            } else {
                Section("BrickLink") {
                    SignInRow(message: "Sign in to work with your store inventory, orders, wanted lists and carts.",
                              button: "Sign In…", window: window)
                }
            }

            Section {
                if workspace.library.items.isEmpty && workspace.recents.entries.isEmpty {
                    EmptyLibraryRow(window: window)
                }
                ForEach(libraryEntries) { entry in
                    switch entry {
                    case let .file(item):
                        LibraryRow(item: item, window: window)
                            .tag(SidebarItem.inventory(item.id))
                            .contextMenu { menu(for: item.id) }
                            .renameAction { window.renaming = item.id }
                            .swipeActions { deleteButton(item.id) }
                    case let .external(file):
                        ExternalFileRow(file: file)
                            .tag(SidebarItem.inventory(.recent(file.id)))
                            .contextMenu { menu(for: .recent(file.id)) }
                            .swipeActions { removeButton(file.id) }
                    }
                }
            } header: {
                Text("Parts Lists")
            }
        }
        .navigationTitle("BrickStock")
        .toolbar {
            #if os(iOS)
            // The Mac has a Settings window (⌘,) instead.
            ToolbarItem(placement: .topBarLeading) {
                Button("Settings", systemImage: "gearshape") { showsAccount = true }
            }
            #endif
        }
        .sheet(isPresented: $showsAccount) {
            NavigationStack {
                SettingsView()
                    .navigationTitle("Settings")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "checkmark", role: .confirm) { showsAccount = false }
                        }
                    }
            }
        }
        .safeAreaInset(edge: .bottom) {
            CatalogStatusView(store: workspace.catalog)
        }
        .confirmationDialog("Delete Inventory?", item: $pendingDelete) { id in
            Button("Move to Trash", role: .destructive) { window.delete(id, in: workspace) }
        } message: { id in
            Text("“\(workspace.title(for: id) ?? "")” will be moved to the Trash on all your devices.")
        }
    }

    @ViewBuilder
    private func rows(_ sections: [BrickLinkSection]) -> some View {
        ForEach(sections) { section in
            Label { Text(section.title) } icon: { Image(systemName: section.systemImage) }
                .badge(badge(for: section))
                .tag(SidebarItem.brickLink(section))
        }
    }

    /// What needs attention: changed lots in the downloaded store inventory, received orders to pick, ship or invoice.
    private func badge(for section: BrickLinkSection) -> Int {
        switch section {
        case .storeInventory:
            workspace.brickLinkCopies[.store] == nil
                ? 0 : workspace.document(for: .brickLink(.store))?.lotChanges.changed ?? 0
        case .orders:
            workspace.actionableOrderCount
        case .locations, .wantedLists, .carts, .placedOrders:
            0
        }
    }

    /// Library files and files opened from elsewhere (the sidebar is the recents), by name.
    private var libraryEntries: [LibraryEntry] {
        (workspace.library.items.map(LibraryEntry.file) + workspace.recents.entries.map(LibraryEntry.external))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @ViewBuilder
    private func menu(for id: InventoryID) -> some View {
        OpenInNewWindowButton(id: id)
        Button("Duplicate", systemImage: "plus.square.on.square") { window.duplicate(id, in: workspace) }
        if case let .recent(uuid) = id {
            Divider()
            removeButton(uuid)
        } else {
            RenameButton()
            Divider()
            deleteButton(id)
        }
    }

    private func deleteButton(_ id: InventoryID) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = id }
    }

    /// Forgets an external file; the file itself stays where it is.
    private func removeButton(_ uuid: UUID) -> some View {
        Button("Remove from Parts Lists", systemImage: "minus.circle") { window.delete(.recent(uuid), in: workspace) }
    }
}

private struct OpenInNewWindowButton: View {
    let id: InventoryID
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if supportsMultipleWindows {
            Button("Open in New Window", systemImage: "macwindow.badge.plus") { openWindow(value: id) }
        }
    }
}

private enum LibraryEntry: Identifiable {
    case file(Library.Item)
    case external(RecentFiles.Entry)

    var id: InventoryID {
        switch self {
        case let .file(item): item.id
        case let .external(file): .recent(file.id)
        }
    }

    var name: String {
        switch self {
        case let .file(item): item.name
        case let .external(file): file.name
        }
    }
}

/// A file opened from outside the library, edited in place where it is.
private struct ExternalFileRow: View {
    let file: RecentFiles.Entry

    var body: some View {
        Label {
            HStack {
                Text(file.name)
                Spacer()
                Image(systemName: "arrow.up.forward")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("External File")
            }
        } icon: {
            Image(systemName: "doc")
                .accessibilityHidden(true)
        }
        .help(file.path)
    }
}

/// A library file; its name turns into a text field while renaming.
private struct LibraryRow: View {
    let item: Library.Item
    let window: WindowModel
    @Environment(Workspace.self) private var workspace
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private var isRenaming: Bool { window.renaming == item.id }

    var body: some View {
        Label {
            if isRenaming {
                TextField("Name", text: $draft)
                    .focused($isFocused)
                    .onSubmit(commit)
                    .onAppear {
                        draft = item.name
                        isFocused = true
                    }
                    .onChange(of: isFocused) { if !isFocused { commit() } }
            } else {
                Text(item.name)
            }
        } icon: {
            Image(systemName: item.isDownloaded ? "doc" : "icloud.and.arrow.down")
        }
    }

    private func commit() {
        guard isRenaming else { return }
        window.renaming = nil
        if draft != item.name, !draft.trimmingCharacters(in: .whitespaces).isEmpty {
            window.rename(item.id, to: draft, in: workspace)
        }
    }
}

/// The sidebar's prompt to sign in to BrickLink.
private struct SignInRow: View {
    let message: LocalizedStringResource
    let button: LocalizedStringResource
    let window: WindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
            Button { window.isSigningIn = true } label: { Text(button) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.vertical, 4)
        .selectionDisabled()
    }
}

/// Shown in place of the Library's files until there is one.
private struct EmptyLibraryRow: View {
    let window: WindowModel
    @Environment(Workspace.self) private var workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No inventories yet")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("New Inventory") { window.newInventory(in: workspace) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.vertical, 4)
        .selectionDisabled()
    }
}
