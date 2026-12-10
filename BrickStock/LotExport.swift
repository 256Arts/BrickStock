import BrickStoreKit
import SwiftUI
import UniformTypeIdentifiers

/// Lots leaving the app by drag or Copy: a `.bsx` file, BrickLink XML or CSV (also as plain text, so pasting into
/// Numbers or back into an inventory works). Encoders are `ExportFile`'s and run only when a drop or paste asks.
/// A drag inside the store also carries the `LotReference` the Locations list drops on.
nonisolated struct LotExport: Transferable, Sendable {
    /// Copy-on-write snapshot; the selected lots are picked out when encoding.
    let inventory: BrickLink.Inventory
    let ids: Set<BrickLink.Lot.ID>
    let changelogID: UInt32
    let catalog: BrickLink.Catalog?
    let reference: LotReference?

    fileprivate var subset: BrickLink.Inventory {
        var subset = inventory
        subset.lots = inventory.lots.filter { ids.contains($0.id) }
        return subset
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .lotReference) { export in
            guard let reference = export.reference else { throw CocoaError(.fileNoSuchFile) }
            return try JSONEncoder().encode(reference)
        }
        DataRepresentation(exportedContentType: .bsx) { $0.subset.bsxData(changelogID: $0.changelogID) }
            .suggestedFileName("Lots.bsx")
        DataRepresentation(exportedContentType: .xml) { Data($0.subset.lots.brickLinkXML(catalog: $0.catalog).utf8) }
            .suggestedFileName("Lots.xml")
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.subset.csv().utf8) }
            .suggestedFileName("Lots.csv")
        ProxyRepresentation(exporting: { $0.subset.csv() })
    }
}

extension InventoryViewModel {
    /// What a drag or Copy from `id` carries: the selection if it's part of it (like edits, `targets(for:)`),
    /// or the selection itself without a row (Copy).
    @MainActor
    func lotExport(for id: BrickLink.Lot.ID?, catalog: BrickLink.Catalog?) -> LotExport {
        let ids = id.map { targets(for: $0) } ?? selection
        let reference = dragsToLocations ? LotReference(lots: Array(ids), from: location) : nil
        return LotExport(inventory: document.inventory, ids: ids, changelogID: document.currentChangelogID, catalog: catalog, reference: reference)
    }
}

extension View {
    /// A lot row is draggable out of the app (`row`), or the selection is what Copy (⌘C) puts on the pasteboard.
    func lotTransferable(_ row: LotRow? = nil, model: InventoryViewModel) -> some View {
        modifier(LotTransferable(row: row, model: model))
    }
}

private struct LotTransferable: ViewModifier {
    let row: LotRow?
    let model: InventoryViewModel
    @Environment(Workspace.self) private var workspace

    func body(content: Content) -> some View {
        if let row, !model.isPicking {
            content.draggable(model.lotExport(for: row.id, catalog: workspace.catalog.catalog))
        } else if !model.isPicking {
            content.copyable(model.selection.isEmpty ? [] : [model.lotExport(for: nil, catalog: workspace.catalog.catalog)])
        } else {
            content
        }
    }
}

extension LotExport {
    /// The encoded representation for a content type (tests, and anything that needs the bytes directly).
    func exported(as type: UTType) async throws -> Data {
        switch type {
        case .bsx: subset.bsxData(changelogID: changelogID)
        case .xml: Data(subset.lots.brickLinkXML(catalog: catalog).utf8)
        default: Data(subset.csv().utf8)
        }
    }
}
