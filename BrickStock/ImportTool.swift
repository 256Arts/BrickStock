import BrickStoreKit
import SwiftUI
import UniformTypeIdentifiers

/// CSV/TSV rows to map to lot fields, and where the lots go.
struct ImportRequest: Identifiable {
    enum Destination {
        /// Lots dropped or pasted onto an inventory's table.
        case inventory(InventoryViewModel)
        /// A spreadsheet opened with Open… or dropped on the window: a new library inventory.
        case newInventory(named: String)
    }

    let id = UUID()
    var destination: Destination
    var text: String?
    var source: String?
}

/// Adds lots from a CSV/TSV file or pasted text, with a column mapping (`CsvImportDialog`).
struct ImportTool: View {
    let request: ImportRequest
    @Environment(Workspace.self) private var workspace
    @Environment(WindowModel.self) private var window
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var source: LocalizedStringKey?
    @State private var delimiter = Character(",")
    @State private var firstRowIsHeader = true
    @State private var decimalComma = false
    @State private var itemType = Character("P")
    @State private var mapping: [BrickLink.CSVImport.Field] = []
    @State private var choosesFile = false
    @State private var isImporting = false

    /// A preview of the first records, re-split when the separator changes.
    @State private var previewRows: [[String]] = []
    private var columnCount: Int { previewRows.map(\.count).max() ?? 0 }
    private var hasItemColumn: Bool { mapping.contains { $0 == .itemID || $0 == .pcc } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Choose File…", systemImage: "doc") { choosesFile = true }
                    PasteButton(payloadType: String.self) { strings in
                        if let pasted = strings.first { load(pasted, from: "Pasted Text") }
                    }
                } footer: {
                    if let source { Text(source) } else { Text("Choose a CSV or tab-separated file, or paste rows copied from a spreadsheet.") }
                }

                if !text.isEmpty {
                    Section("Format") {
                        Picker("Separator", selection: $delimiter) {
                            Text("Comma").tag(Character(","))
                            Text("Semicolon").tag(Character(";"))
                            Text("Tab").tag(Character("\t"))
                        }
                        Toggle("First Row Is a Header", isOn: $firstRowIsHeader)
                        Picker("Decimal Separator", selection: $decimalComma) {
                            Text("Period (1.5)").tag(false)
                            Text("Comma (1,5)").tag(true)
                        }
                    }
                    Section {
                        if !mapping.contains(.itemType), let types = workspace.catalog.catalog?.itemTypes {
                            Picker("Item Type", selection: $itemType) {
                                ForEach(types) { Text($0.name).tag($0.id) }
                            }
                        }
                        ForEach(0 ..< columnCount, id: \.self) { column in
                            Picker(selection: fieldBinding(column)) {
                                ForEach(BrickLink.CSVImport.Field.allCases, id: \.self) { Text($0.title) }
                            } label: {
                                Text(columnTitle(column))
                                Text(sample(column)).lineLimit(1)
                            }
                        }
                    } header: {
                        Text("Columns")
                    } footer: {
                        if !hasItemColumn { Text("Map a column to Item ID or LEGO Element ID to import rows.") }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(navigationTitle)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isImporting {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(isNewInventory ? "Create" : "Import") { runImport() }.disabled(!hasItemColumn)
                    }
                }
            }
            .fileImporter(isPresented: $choosesFile, allowedContentTypes: BrickLink.InventoryFileFormat.contentTypes) { result in
                switch result {
                case let .success(url): read(url)
                case let .failure(error): report(error.localizedDescription)
                }
            }
            .onChange(of: delimiter) { remap() }
            .onChange(of: firstRowIsHeader) { remap() }
            .onAppear {
                if let text = request.text, self.text.isEmpty { load(text, from: "\(request.source ?? "")") }
            }
        }
        .interactiveDismissDisabled(isImporting)
    }

    private var isNewInventory: Bool {
        if case .newInventory = request.destination { true } else { false }
    }

    private var navigationTitle: LocalizedStringKey {
        if case let .newInventory(name) = request.destination { "Open “\(name)”" } else { "Import Lots" }
    }

    private func report(_ message: String) {
        switch request.destination {
        case let .inventory(model): model.editError = message
        case .newInventory: window.error = .init(title: "Couldn’t Open File", message: message)
        }
    }

    private func fieldBinding(_ column: Int) -> Binding<BrickLink.CSVImport.Field> {
        Binding { column < mapping.count ? mapping[column] : .ignore } set: { if column < mapping.count { mapping[column] = $0 } }
    }

    private func columnTitle(_ column: Int) -> String {
        if firstRowIsHeader, let header = previewRows.first, column < header.count, !header[column].isEmpty { return header[column] }
        return String(localized: "Column \(column + 1)")
    }

    private func sample(_ column: Int) -> String {
        previewRows.dropFirst(firstRowIsHeader ? 1 : 0).prefix(3).compactMap { column < $0.count ? $0[column] : nil }
            .joined(separator: ", ")
    }

    private func load(_ string: String, from description: LocalizedStringKey) {
        text = string
        source = description
        // Spreadsheets paste tab-separated; otherwise pick whichever separator splits the first line best.
        let line = string.prefix { !$0.isNewline }
        delimiter = [Character("\t"), Character(";"), Character(",")].max { a, b in
            line.filter { $0 == a }.count < line.filter { $0 == b }.count
        } ?? ","
        remap()
    }

    private func remap() {
        previewRows = BrickLink.CSVImport.tokenize(text, delimiter: delimiter, maxRecords: 200).rows
        let header = firstRowIsHeader ? previewRows.first ?? [] : []
        var guessed = BrickLink.CSVImport.guessMapping(header: header)
        guessed += Array(repeating: .ignore, count: max(0, columnCount - guessed.count))
        mapping = guessed
    }

    /// A spreadsheet loads for mapping; a `.bsx` or BrickLink XML file needs none and is added right away.
    private func read(_ url: URL) {
        if case let .inventory(model) = request.destination, BrickLink.InventoryFileFormat(url: url) != .delimitedText {
            Task { await model.importFiles([url], workspace: workspace, window: window) }
            dismiss()
            return
        }
        do {
            load(try url.scopedText(), from: "\(url.lastPathComponent)")
        } catch {
            report(error.localizedDescription)
        }
    }

    private func runImport() {
        isImporting = true
        Task {
            defer { isImporting = false }
            let catalog = await workspace.loadedCatalog()
            var options = BrickLink.CSVImport.Options(firstRowIsHeader: firstRowIsHeader, defaultItemType: itemType)
            if decimalComma { options.locale = Locale(identifier: "de_DE") }
            let rows = BrickLink.CSVImport.tokenize(text, delimiter: delimiter).rows
            let (lots, report) = BrickLink.CSVImport.lots(from: rows, mapping: mapping, options: options, catalog: catalog)
            guard !lots.isEmpty else {
                self.report(String(localized: "No rows could be imported. Check which columns hold item ids."))
                dismiss()
                return
            }
            switch request.destination {
            case let .inventory(model):
                if let result = model.apply(.add(lots)) { model.selection = Set(result.insertedLots) }
            case let .newInventory(name):
                do {
                    let inventory = BrickLink.Inventory(lots: lots, currencyCode: AppSettings.newInventoryCurrency
                        ?? Locale.current.currency?.identifier ?? "USD")
                    window.selection = .inventory(try await workspace.saveToLibrary(inventory, named: name))
                } catch {
                    self.report(error.localizedDescription)
                }
            }
            if report.invalidLotCount > 0 {
                self.report(String(localized: "^[\(report.invalidLotCount) lot](inflect: true) couldn’t be matched to catalog items and were imported incomplete."))
            }
            dismiss()
        }
    }
}

extension InventoryViewModel {
    /// Files dropped onto the table: `.bsx` and BrickLink XML lots are added as one undo step each;
    /// a spreadsheet asks for its columns first.
    func importFiles(_ urls: [URL], workspace: Workspace, window: WindowModel) async {
        for url in urls {
            guard let format = BrickLink.InventoryFileFormat(url: url) else { continue }
            do {
                if format == .delimitedText {
                    window.importRequest = ImportRequest(destination: .inventory(self), text: try url.scopedText(),
                                                         source: url.lastPathComponent)
                } else {
                    let data = try url.scopedContents()
                    add(try BrickLink.importInventory(data, format: format, catalog: await workspace.loadedCatalog()))
                }
            } catch {
                editError = error.localizedDescription
            }
        }
    }

    /// Text pasted onto the table: BrickLink XML (or a `.bsx`) is added; spreadsheet rows ask for their columns.
    func importText(_ text: String, workspace: Workspace, window: WindowModel) async {
        let format = BrickLink.InventoryFileFormat(text: text)
        guard format != .delimitedText else {
            window.importRequest = ImportRequest(destination: .inventory(self), text: text, source: String(localized: "Pasted Text"))
            return
        }
        do {
            add(try BrickLink.importInventory(Data(text.utf8), format: format, catalog: await workspace.loadedCatalog()))
        } catch {
            editError = error.localizedDescription
        }
    }

    private func add(_ imported: BrickLink.XMLImport) {
        guard !imported.lots.isEmpty else { return }
        if let result = apply(.add(imported.lots)) { selection = Set(result.insertedLots) }
        if imported.report.invalidLotCount > 0 {
            editError = String(localized: "^[\(imported.report.invalidLotCount) lot](inflect: true) couldn’t be matched to catalog items and were imported incomplete.")
        }
    }
}
