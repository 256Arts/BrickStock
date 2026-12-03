import BrickStoreKit
import SwiftUI

typealias InventoryPurpose = BrickLink.InventoryPurpose

// What an inventory is for decides what shows first: columns, editor fields, toolbar actions and the
// status bar. Nothing is removed — every column can still be shown, every field is under More Fields.

extension InventoryPurpose {
    var systemImage: String {
        switch self {
        case .store: "storefront"
        case .collection: "archivebox"
        case .build: "hammer"
        case .purchase: "shippingbox"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
        case .store: "Lots for sale in your BrickLink store"
        case .collection: "What you own"
        case .build: "Parts you need, and which you have"
        case .purchase: "An order to check as it arrives"
        }
    }
}

extension LotField {
    /// Columns shown until the user customizes the table (each purpose keeps its own layout).
    func isVisibleByDefault(for purpose: InventoryPurpose) -> Bool {
        switch purpose {
        case .store:
            [.status, .picture, .itemID, .description, .condition, .color, .quantity, .price, .sale,
             .comments, .remarks].contains(self)
        case .collection:
            [.status, .picture, .itemID, .description, .condition, .color, .quantity, .price, .comments].contains(self)
        case .build:
            [.status, .picture, .itemID, .description, .condition, .color, .have, .quantity, .remarks].contains(self)
        case .purchase:
            [.status, .picture, .itemID, .description, .condition, .color, .have, .quantity, .price, .total, .comments].contains(self)
        }
    }

    /// The title in an inventory with this purpose: a build needs its quantity, a purchase receives.
    func title(for purpose: InventoryPurpose) -> String {
        switch (self, purpose) {
        case (.quantity, .build): String(localized: "Need")
        case (.have, .purchase): String(localized: "Received")
        default: title
        }
    }
}

/// The title menu's purpose choice (local inventories; BrickLink ones take it from their source).
struct PurposePicker: View {
    let document: InventoryDocument

    var body: some View {
        Picker("Purpose", selection: Binding { document.purpose } set: { document.setPurpose($0) }) {
            ForEach(InventoryPurpose.allCases, id: \.self) { purpose in
                Label {
                    Text(purpose.title)
                    Text(purpose.summary)
                } icon: {
                    Image(systemName: purpose.systemImage)
                }
                .tag(purpose)
            }
        }
        .pickerStyle(.inline)
        .disabled(!document.canChangePurpose || document.state != .ready)
    }
}

extension View {
    /// The purpose choice in the inventory's title menu, where it can be changed.
    @ViewBuilder
    func purposeTitleMenu(_ document: InventoryDocument) -> some View {
        if document.canChangePurpose {
            toolbarTitleMenu {
                Section("Purpose") { PurposePicker(document: document) }
            }
        } else {
            self
        }
    }
}

// MARK: - Toolbar

/// The purpose's own actions: Upload for a store being prepared, Mark Received for a purchase,
/// have/need progress for a build. The BrickLink store has its own Upload Changes.
struct PurposeActions: View {
    let model: InventoryViewModel
    @Environment(Workspace.self) private var workspace
    @Environment(\.openURL) private var openURL
    @State private var confirmsUpload = false

    private var document: InventoryDocument { model.document }

    /// Whether there's anything to show (the toolbar adds a spacer after it).
    static func hasActions(_ document: InventoryDocument) -> Bool {
        guard document.state == .ready, !document.inventory.lots.isEmpty else { return false }
        switch document.purpose {
        case .store: if case .brickLink = document.id { return false } else { return true }
        case .collection: return false
        case .build, .purchase: return true
        }
    }

    var body: some View {
        switch document.purpose {
        case .store:
            Button("Upload to Store", systemImage: "arrow.up") { confirmsUpload = true }
                .help("Add these lots to your BrickLink store")
                .confirmationDialog("Upload to Your Store?", isPresented: $confirmsUpload) {
                    Button("Copy & Open BrickLink") {
                        let upload = document.inventory.massUpload(database: workspace.database.database)
                        Pasteboard.copy(upload.xml)
                        openURL(upload.page)
                    }
                } message: {
                    Text("This copies ^[\(uploadableLots) lot](inflect: true) as BrickLink XML and opens BrickLink’s Mass Upload page to paste it on.")
                }
        case .purchase:
            let progress = document.inventory.haveProgress
            Button("Mark Received", systemImage: "checkmark.circle") { model.markHaveComplete(model.actionTargets) }
                .help(model.selection.isEmpty ? "Mark every lot as received" : "Mark the selected lots as received")
                .disabled(progress.isComplete)
        case .build:
            BuildProgressMenu(model: model)
        case .collection:
            EmptyView()
        }
    }

    private var uploadableLots: Int {
        document.inventory.lots.count { $0.incomplete == nil && $0.status != .exclude }
    }
}

/// "75%" with a gauge; the menu shows what's missing and marks lots as complete.
private struct BuildProgressMenu: View {
    @Bindable var model: InventoryViewModel

    var body: some View {
        let progress = model.document.inventory.haveProgress
        Menu {
            Section("^[\(progress.have) of \(progress.need) part](inflect: true)") {
                Toggle("Show Missing Parts Only", systemImage: "line.3.horizontal.decrease", isOn: missingOnly)
            }
        } label: {
            Label {
                Text(progress.fraction, format: .percent.precision(.fractionLength(0)))
            } icon: {
                Image(systemName: progress.isComplete ? "checkmark.circle.fill" : "circle.dashed")
            }
            .labelStyle(.titleAndIcon)
            .monospacedDigit()
        }
        .help("Have/Need")
        .accessibilityLabel(Text("Build Progress"))
    }

    private var missingOnly: Binding<Bool> {
        Binding { model.subset == .missing } set: { model.subset = $0 ? .missing : nil }
    }
}

// MARK: - Status bar

/// Totals for the purpose: a store's value, a collection's count and value, a build's progress.
struct PurposeStatisticsText: View {
    let model: InventoryViewModel

    var body: some View {
        let statistics = model.statistics
        let code = model.document.inventory.currencyCode
        let digits = model.priceFractionDigits
        switch model.document.purpose {
        case .store:
            StatisticsText(statistics: statistics, currencyCode: code, priceDigits: digits)
        case .collection:
            Text("\(Text("^[\(statistics.lots) lot](inflect: true)")) · \(Text("^[\(statistics.items) item](inflect: true)")) · \(value(statistics.value, code, digits))")
                .monospacedDigit()
        case .build:
            let progress = model.haveProgress
            Text("\(Text("\(progress.fraction, format: .percent.precision(.fractionLength(0))) complete")) · \(Text("^[\(progress.have) of \(progress.need) part](inflect: true)"))")
                .monospacedDigit()
        case .purchase:
            let progress = model.haveProgress
            Text("\(Text("^[\(statistics.items) item](inflect: true)")) · \(value(statistics.value, code, digits)) · \(Text("\(progress.have) of \(progress.need) received"))")
                .monospacedDigit()
        }
    }

    private func value(_ amount: Double, _ code: String, _ digits: Int) -> Text {
        Text(amount, format: .currency(code: code).precision(.fractionLength(digits)))
    }
}

// MARK: - Cells

/// The have quantity, with a checkmark once it covers the quantity.
struct HaveCell: View {
    let model: InventoryViewModel
    let row: LotRow
    var applyToSelection = true

    var body: some View {
        HStack(spacing: 4) {
            NumberCell(model: model, row: row, field: .have, applyToSelection: applyToSelection)
            if row.lot.have > row.lot.quantity {
                Image(systemName: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .help("You have more than you need")
                    .accessibilityLabel(Text("More than needed"))
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .opacity(row.lot.isMissingItems ? 0 : 1)
                    .accessibilityHidden(row.lot.isMissingItems)
                    .accessibilityLabel(Text("Complete"))
            }
        }
    }
}
