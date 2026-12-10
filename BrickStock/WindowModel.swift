import BrickStoreKit
import SwiftUI
import UniformTypeIdentifiers

/// Per-window state that menu commands drive through `focusedSceneValue`: the selection, the
/// open/export panels, imports and errors to show.
@MainActor @Observable
final class WindowModel {
    struct ErrorMessage: Identifiable {
        let id = UUID()
        var title: LocalizedStringResource
        var message: String
    }

    var selection: SidebarItem? {
        didSet {
            guard selection != oldValue else { return }
            selectedSource = nil
            selectedLocation = nil
            // Collapsed (iPhone), a section with a list column opens on the list, anything else on its detail.
            compactColumn = switch selection {
            case nil: .sidebar
            case let selection?: selection.listSection != nil ? .content : .detail
            }
        }
    }
    /// The order, cart or wanted list shown next to its list (those sections are three columns).
    var selectedSource: BrickLink.Source? {
        didSet { if selectedSource != nil, selectedSource != oldValue { compactColumn = .detail } }
    }
    /// The store location shown next to Locations' list; "" is No Location (lots with empty remarks).
    var selectedLocation: String? {
        didSet { if selectedLocation != nil, selectedLocation != oldValue { compactColumn = .detail } }
    }
    var selectedOrder: BrickLink.Order.ID? {
        get { if case let .order(id) = selectedSource { id } else { nil } }
        set { selectedSource = newValue.map { .order($0) } }
    }
    var selectedCart: BrickLink.Cart.ID? {
        get { if case let .cart(id) = selectedSource { id } else { nil } }
        set { selectedSource = newValue.map { .cart(sellerID: $0) } }
    }
    var selectedWantedList: BrickLink.WantedList.ID? {
        get { if case let .wantedList(id) = selectedSource { id } else { nil } }
        set { selectedSource = newValue.map { .wantedList($0) } }
    }
    /// The column a collapsed split view shows.
    var compactColumn = NavigationSplitViewColumn.sidebar
    var isImporting = false
    var export: ExportFile?
    /// CSV/TSV waiting for its column mapping (`ImportTool`).
    var importRequest: ImportRequest?
    /// A library inventory whose name field should start editing (after New Inventory or Duplicate).
    var renaming: InventoryID?
    var error: ErrorMessage?
    /// The BrickLink sign-in sheet.
    var isSigningIn = false

    func newInventory(in workspace: Workspace) {
        Task {
            do {
                let id = try await workspace.newInventory(named: String(localized: "Untitled"),
                                                          currencyCode: AppSettings.newInventoryCurrency)
                selection = .inventory(id)
                renaming = id
            } catch {
                self.error = ErrorMessage(title: "Couldn’t Create Inventory", message: error.localizedDescription)
            }
        }
    }

    /// Opens files from Files/Finder, Open… or a drop: a `.bsx` opens in place (outside the library it's
    /// listed as external); BrickLink XML becomes a new library inventory; CSV/TSV asks for its columns first.
    func open(_ urls: [URL], in workspace: Workspace) {
        for url in urls {
            switch BrickLink.InventoryFileFormat(url: url) {
            case .bsx, nil:
                do {
                    selection = .inventory(try workspace.open(url))
                } catch {
                    self.error = ErrorMessage(title: "Couldn’t Open File", message: error.localizedDescription)
                }
            case .brickLinkXML:
                Task {
                    do {
                        let imported = try BrickLink.importInventory(try url.scopedContents(), format: .brickLinkXML,
                                                                     catalog: await workspace.loadedCatalog())
                        selection = .inventory(try await workspace.saveToLibrary(imported.inventory, named: url.inventoryName))
                    } catch {
                        self.error = ErrorMessage(title: "Couldn’t Open File", message: error.localizedDescription)
                    }
                }
            case .delimitedText:
                do {
                    importRequest = ImportRequest(destination: .newInventory(named: url.inventoryName),
                                                  text: try url.scopedText(), source: url.lastPathComponent)
                } catch {
                    self.error = ErrorMessage(title: "Couldn’t Open File", message: error.localizedDescription)
                }
            }
        }
    }

    /// Copies an inventory into the library and continues with the copy, its name ready to edit.
    func duplicate(_ id: InventoryID, in workspace: Workspace) {
        Task {
            do {
                await workspace.saveAll()
                let copy = try await workspace.duplicate(id)
                selection = .inventory(copy)
                if case .library = id { renaming = copy }
            } catch {
                self.error = ErrorMessage(title: "Couldn’t Duplicate Inventory", message: error.localizedDescription)
            }
        }
    }

    func export(_ document: InventoryDocument, catalog: BrickLink.Catalog?) {
        export = ExportFile(inventory: document.inventory, bsx: document.bsxData(), catalog: catalog, name: document.title)
    }

    func rename(_ id: InventoryID, to name: String, in workspace: Workspace) {
        Task {
            do {
                let renamed = try await workspace.rename(id, to: name)
                if selection == .inventory(id) { selection = .inventory(renamed) }
            } catch {
                self.error = ErrorMessage(title: "Couldn’t Rename Inventory", message: error.localizedDescription)
            }
        }
    }

    func delete(_ id: InventoryID, in workspace: Workspace) {
        Task {
            do {
                try await workspace.delete(id)
                if selection == .inventory(id) { selection = nil }
            } catch {
                self.error = ErrorMessage(title: "Couldn’t Delete Inventory", message: error.localizedDescription)
            }
        }
    }
}

/// An inventory for `fileExporter` (Export…): `.bsx`, BrickLink XML or CSV, whichever the panel picks.
nonisolated struct ExportFile: FileDocument {
    static let readableContentTypes: [UTType] = []
    static let writableContentTypes: [UTType] = [.bsx, .xml, .commaSeparatedText]
    let bsx: Data
    let xml: String
    let csv: String
    let name: String

    @MainActor
    init(inventory: BrickLink.Inventory, bsx: Data, catalog: BrickLink.Catalog?, name: String) {
        self.bsx = bsx
        xml = inventory.lots.brickLinkXML(catalog: catalog)
        csv = inventory.csv()
        self.name = name
    }

    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = switch configuration.contentType {
        case .xml: Data(xml.utf8)
        case .commaSeparatedText: Data(csv.utf8)
        default: bsx
        }
        return FileWrapper(regularFileWithContents: data)
    }
}

extension URL {
    /// The file's name without its extension, as an inventory name.
    var inventoryName: String { deletingPathExtension().lastPathComponent.replacing(/[\/:]/, with: "-") }

    /// Reads a file from outside the sandbox (a file importer or drop).
    func scopedContents() throws -> Data {
        let scoped = startAccessingSecurityScopedResource()
        defer { if scoped { stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: self)
    }

    func scopedText() throws -> String {
        let data = try scopedContents()
        guard let string = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return string
    }
}

extension View {
    /// What every window shares: opening files (Files/Finder, Open…, drops), Export, CSV imports,
    /// errors, and the window model for menu commands.
    func inventoryScene(_ window: WindowModel) -> some View {
        modifier(InventorySceneModifier(window: window))
    }
}

private struct InventorySceneModifier: ViewModifier {
    @Bindable var window: WindowModel
    @Environment(Workspace.self) private var workspace

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(window)
            .environment(window)
            .onOpenURL { url in
                guard url.isFileURL else { return }
                window.open([url], in: workspace)
            }
            // The lot table takes drops onto it itself (into that inventory); anywhere else opens.
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter { $0.isFileURL && BrickLink.InventoryFileFormat(url: $0) != nil }
                window.open(files, in: workspace)
                return !files.isEmpty
            }
            .fileImporter(isPresented: $window.isImporting, allowedContentTypes: BrickLink.InventoryFileFormat.contentTypes,
                          allowsMultipleSelection: true) { result in
                switch result {
                case let .success(urls): window.open(urls, in: workspace)
                case let .failure(error): window.error = .init(title: "Couldn’t Open File", message: error.localizedDescription)
                }
            }
            .fileExporter(isPresented: Binding { window.export != nil } set: { if !$0 { window.export = nil } },
                          document: window.export, contentTypes: ExportFile.writableContentTypes,
                          defaultFilename: window.export?.name) { result in
                if case let .failure(error) = result {
                    window.error = .init(title: "Couldn’t Export", message: error.localizedDescription)
                }
            }
            .sheet(item: $window.importRequest) { ImportTool(request: $0) }
            .sheet(isPresented: $window.isSigningIn) { SignInView() }
            .alert(window.error.map { String(localized: $0.title) } ?? "", item: $window.error) { _ in
                Button("OK", role: .cancel) {}
            } message: { error in
                Text(error.message)
            }
    }
}
