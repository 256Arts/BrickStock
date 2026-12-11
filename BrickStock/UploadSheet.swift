import BrickStoreKit
import SwiftUI

/// Reviews the store changes, hands them to BrickLink's mass update / mass upload pages (BrickLink has
/// no upload endpoint for BrickStore's token, see `BrickLink.Upload`), and then checks the store itself:
/// coming back to the app re-downloads it and clears every lot BrickLink accepted (`Workspace.syncStore()`).
struct UploadSheet: View {
    struct Request: Identifiable {
        let id = UUID()
        /// Changed lots, as a mass update.
        let update: BrickLink.Upload
        /// Lots added since the download, as a mass upload (empty XML if there are none).
        let added: BrickLink.Upload
        let addedLots: Int
        /// Added lots that can't be uploaded (unknown item, or excluded).
        let skippedLots: Int

        init(inventory: BrickLink.Inventory, catalog: BrickLink.Catalog?) {
            update = inventory.massUpdate(catalog: catalog)
            added = inventory.addedLotsUpload(catalog: catalog)
            let addedLots = inventory.addedLots
            self.addedLots = addedLots.count { $0.reference.isResolved && $0.status != .exclude }
            skippedLots = addedLots.count - self.addedLots
        }

        var hasChanges: Bool { update.changes.lots > 0 }
        var isEmpty: Bool { !hasChanges && addedLots == 0 }
    }

    private enum Step { case review, submit }
    /// One XML document to paste: all of a kind's lots, or one batch of them.
    private struct Part: Hashable {
        enum Kind: Hashable { case update, added }
        let kind: Kind
        let batch: BrickLink.Upload.Batch
        /// Lots of this kind in all its batches.
        let total: Int
    }
    private enum SyncState {
        case idle, syncing
        case done(BrickLink.Inventory.StoreSyncReport)
        case failed(String)
    }

    /// Rebuilt after every check, so "Copy Again" never resends what BrickLink already applied
    /// (mass update quantities are relative).
    @State private var request: Request
    /// Shows only the changed lots behind the sheet.
    let reviewChanges: () -> Void
    /// Re-downloads the store, reconciles the working copy with it and returns what's left to upload.
    let sync: () async throws -> (BrickLink.Inventory.StoreSyncReport, Request)
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var step = Step.review
    @State private var opened: Set<Part> = []
    @State private var syncState = SyncState.idle
    @AppStorage(AppSettings.uploadInBatches) private var inBatches = true

    init(request: Request, reviewChanges: @escaping () -> Void,
         sync: @escaping () async throws -> (BrickLink.Inventory.StoreSyncReport, Request)) {
        _request = State(initialValue: request)
        self.reviewChanges = reviewChanges
        self.sync = sync
    }

    private var changes: BrickLink.Upload.Changes { request.update.changes }
    private var batchSize: Int { BrickLink.Upload.defaultBatchSize }
    /// Whether splitting would make a difference.
    private var canBatch: Bool { max(request.update.items.count, request.added.items.count) > batchSize }
    private var parts: [Part] {
        let kinds: [(Part.Kind, BrickLink.Upload)] = [(.update, request.update), (.added, request.added)]
        return kinds.flatMap { kind, upload in
            upload.batches(of: inBatches ? batchSize : .max).map { Part(kind: kind, batch: $0, total: upload.items.count) }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if request.isEmpty, step == .review {
                    ContentUnavailableView("No Changes to Upload", systemImage: "checkmark.circle",
                                           description: Text("No lots have changed since the download."))
                } else if step == .review {
                    review
                } else {
                    submit
                }
            }
            .formStyle(.grouped)
            .asksForReview(after: isUpToDate)
            .navigationTitle("Upload Changes")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .frame(minWidth: 380, idealWidth: 440, minHeight: 360)
        .presentationSizing(.form)
        .interactiveDismissDisabled(isSyncing)
        .onReceive(NotificationCenter.default.publisher(for: .appDidBecomeActive)) { _ in
            // Back from BrickLink: see what it accepted.
            if step == .submit, !opened.isEmpty, !isSyncing { Task { await check() } }
        }
    }

    // MARK: Review

    private var review: some View {
        Form {
            Section {
                if request.hasChanges {
                    LabeledContent("Lots Changed") { lotCount(changes.lots) }
                        .font(.headline)
                    if changes.quantity > 0 { LabeledContent("Quantity") { lotCount(changes.quantity) } }
                    if changes.removals > 0 { LabeledContent("Removed from Store") { lotCount(changes.removals) } }
                    if changes.price > 0 { LabeledContent("Price") { lotCount(changes.price) } }
                    if changes.otherFields > 0 { LabeledContent("Other Fields") { lotCount(changes.otherFields) } }
                }
                if request.addedLots > 0 {
                    LabeledContent("New Lots") { lotCount(request.addedLots) }
                        .font(.headline)
                }
                Button("Review Changed Lots", systemImage: "line.3.horizontal.decrease") {
                    reviewChanges()
                    dismiss()
                }
            }
            if request.skippedLots > 0 || request.update.warnings.contains(.duplicateLotIDs) {
                Section {
                    if request.skippedLots > 0 {
                        warning("^[\(request.skippedLots) new lot](inflect: true) can’t be uploaded: excluded, or the item isn’t in the catalog.",
                                systemImage: "rectangle.stack.badge.minus", color: .orange)
                    }
                    if request.update.warnings.contains(.duplicateLotIDs) {
                        warning("Some lots share a BrickLink lot ID. BrickLink applies only one change per lot.",
                                systemImage: "exclamationmark.triangle.fill", color: .yellow)
                    }
                }
            }
            if canBatch {
                Section {
                    Toggle("Upload in Batches of \(batchSize)", isOn: $inBatches)
                } footer: {
                    Text("BrickLink can take minutes to apply thousands of lots at once. Smaller batches each go through quickly.")
                }
            }
            Section {
                Label("To remove a lot from your store, set its quantity to 0 instead of deleting it.",
                      systemImage: "lightbulb")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Submit and check

    private var submit: some View {
        Form {
            Section {
                ForEach(parts, id: \.self) { part in
                    LabeledContent {
                        Button(opened.contains(part) ? "Copy Again" : "Copy & Open") { copyAndOpen(part) }
                            .disabled(isSyncing)
                    } label: {
                        Label {
                            Text(title(of: part))
                        } icon: {
                            Image(systemName: opened.contains(part) ? "checkmark.circle.fill" : "circle")
                                .accessibilityLabel(opened.contains(part) ? "Opened" : "Not opened")
                                .foregroundStyle(opened.contains(part) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        }
                    }
                }
            } footer: {
                if parts.count > 1 {
                    Text("Each copies BrickLink XML and opens the page to paste it on. Submit it there, then come back: your store is checked automatically and what’s left is shown here.")
                } else {
                    Text("This copies BrickLink XML and opens the page to paste it on. Submit it there, then come back: your store is checked automatically.")
                }
            }
            Section { syncStatus }
        }
    }

    @ViewBuilder
    private var syncStatus: some View {
        switch syncState {
        case .idle:
            Label("Lots stay marked as changed until your store has them.", systemImage: "arrow.triangle.2.circlepath")
                .foregroundStyle(.secondary)
        case .syncing:
            Label { Text("Checking your store…") } icon: { ProgressView().controlSize(.small) }
        case let .done(report) where report.pending == 0:
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your Store Is Up to Date").font(.headline)
                    Text("^[\(report.synced) lot](inflect: true) uploaded.")
                    storeChanges(report)
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case let .done(report):
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("^[\(report.pending) lot](inflect: true) not on BrickLink yet").font(.headline)
                    if report.synced > 0 { Text("^[\(report.synced) lot](inflect: true) uploaded.") }
                    Text("They stay marked as changed. Submit the XML on BrickLink, or review the lots.")
                    storeChanges(report)
                }
            } icon: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            }
            Button("Review Changed Lots", systemImage: "line.3.horizontal.decrease") {
                reviewChanges()
                dismiss()
            }
        case let .failed(message):
            warning("Couldn’t check your store: \(message)", systemImage: "exclamationmark.triangle.fill", color: .yellow)
        }
    }

    /// What changed on BrickLink meanwhile (orders, edits on the website), if anything.
    @ViewBuilder
    private func storeChanges(_ report: BrickLink.Inventory.StoreSyncReport) -> some View {
        let other = report.updatedFromStore + report.addedFromStore + report.removedFromStore
        if other > 0 {
            Text("Updated ^[\(other) other lot](inflect: true) that changed on BrickLink.")
                .foregroundStyle(.secondary)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if (request.isEmpty && step == .review) || isUpToDate {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark", role: .confirm) { dismiss() }
            }
        } else if step == .review {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Upload") {
                    if let first = parts.first { copyAndOpen(first) }
                    withAnimation(reduceMotion ? nil : .default) { step = .submit }
                }
            }
        } else {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
                    .disabled(isSyncing)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Check Store") { Task { await check() } }
                    .disabled(isSyncing)
            }
        }
    }

    // MARK: Helpers

    private var isSyncing: Bool { if case .syncing = syncState { true } else { false } }
    private var isUpToDate: Bool { if case let .done(report) = syncState { report.pending == 0 } else { false } }

    private func title(of part: Part) -> LocalizedStringKey {
        let lots = part.batch.lots
        if lots.count == part.total {
            switch part.kind {
            case .update: return "Update ^[\(lots.count) Changed Lot](inflect: true)"
            case .added: return "Add ^[\(lots.count) New Lot](inflect: true)"
            }
        }
        let first = lots.lowerBound + 1, last = lots.upperBound
        switch part.kind {
        case .update: return "Update Changed Lots \(first)–\(last) of \(part.total)"
        case .added: return "Add New Lots \(first)–\(last) of \(part.total)"
        }
    }

    private func copyAndOpen(_ part: Part) {
        Pasteboard.copy(part.batch.xml)
        openURL(part.kind == .update ? request.update.page : request.added.page)
        opened.insert(part)
    }

    private func check() async {
        withAnimation(reduceMotion ? nil : .default) { syncState = .syncing }
        do {
            let (report, remaining) = try await sync()
            withAnimation(reduceMotion ? nil : .default) {
                request = remaining
                opened = []
                syncState = .done(report)
            }
        } catch {
            withAnimation(reduceMotion ? nil : .default) { syncState = .failed(error.localizedDescription) }
        }
    }

    private func warning(_ text: LocalizedStringKey, systemImage: String, color: Color) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(color)
        }
    }

    private func lotCount(_ count: Int) -> some View {
        Text("^[\(count) lot](inflect: true)").monospacedDigit()
    }
}
