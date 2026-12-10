import BrickStoreKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// The built-in layouts, replacing the desktop app's QML print scripts.
enum PrintTemplate: String, CaseIterable, Identifiable {
    /// Picture, quantity, item, color, condition, price and total (the "classic" script).
    case classicList
    /// Lots sorted by location with a checkbox, for collecting them (the "picklist" script).
    case pickList

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .classicList: "Classic List"
        case .pickList: "Pick List"
        }
    }

    var rowHeight: CGFloat { self == .classicList ? 46 : 40 }
}

enum PaperSize: String, CaseIterable, Identifiable {
    case letter, a4

    var id: Self { self }
    var title: LocalizedStringKey { self == .letter ? "US Letter" : "A4" }
    /// Points.
    var size: CGSize { self == .letter ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842) }

    static var `default`: PaperSize {
        switch Locale.current.region {
        case .unitedStates, .canada, .mexico: .letter
        default: .a4
        }
    }
}

/// Everything a printed inventory needs, with pictures already loaded (`ImageRenderer` can't wait).
struct PrintJob {
    var title: String
    var date = Date()
    var currencyCode: String
    var template: PrintTemplate
    var paper: PaperSize
    var lots: [BrickLink.Lot]
    var pictures: [BrickLink.Picture.Key: CGImage] = [:]

    static let margin: CGFloat = 40
    private static let firstHeaderHeight: CGFloat = 70
    private static let columnHeaderHeight: CGFloat = 22
    private static let footerHeight: CGFloat = 28
    private static let summaryHeight: CGFloat = 56

    /// The lots in print order.
    var orderedLots: [BrickLink.Lot] { template == .pickList ? lots.sortedForPicking() : lots }

    /// Lots per page, as the pages are laid out.
    var pages: [[BrickLink.Lot]] {
        let lots = orderedLots
        let usable = paper.size.height - 2 * Self.margin - Self.footerHeight - Self.columnHeaderHeight
        let rowHeight = template.rowHeight
        let first = max(1, Int((usable - Self.firstHeaderHeight) / rowHeight))
        let other = max(1, Int(usable / rowHeight))
        var pages: [[BrickLink.Lot]] = []
        var index = 0
        while index < lots.count || pages.isEmpty {
            let count = pages.isEmpty ? first : other
            pages.append(Array(lots[index ..< min(lots.count, index + count)]))
            index += count
        }
        // The totals go under the last row; if they don't fit, they get a page of their own.
        if template == .classicList, let last = pages.last {
            let used = CGFloat(last.count) * rowHeight + (pages.count == 1 ? Self.firstHeaderHeight : 0)
            if used + Self.summaryHeight > usable { pages.append([]) }
        }
        return pages
    }

    func image(for lot: BrickLink.Lot) -> CGImage? {
        lot.item.flatMap { BrickLink.Picture.Key(item: $0, color: lot.color) }.flatMap { pictures[$0] }
    }

    /// Loads the cached pictures of the lots (downloading ones that are missing would stall printing).
    @MainActor
    mutating func loadPictures(from cache: BrickLink.PictureCache) async {
        pictures = await LotPictures.cached(for: lots, from: cache)
    }

    // MARK: Output

    @MainActor
    func pageImage(_ index: Int, scale: CGFloat = 2) -> CGImage? {
        let pages = self.pages
        guard pages.indices.contains(index) else { return nil }
        let renderer = ImageRenderer(content: PrintPage(job: self, index: index, lots: pages[index], pageCount: pages.count))
        renderer.scale = scale
        return renderer.cgImage
    }

    /// One PDF page per laid-out page, vector text.
    @MainActor
    func pdfData() -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: paper.size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        let pages = self.pages
        for (index, lots) in pages.enumerated() {
            let renderer = ImageRenderer(content: PrintPage(job: self, index: index, lots: lots, pageCount: pages.count))
            renderer.proposedSize = .init(paper.size)
            renderer.render { _, draw in
                context.beginPDFPage(nil)
                draw(context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        return data as Data
    }
}

/// Lot pictures for `ImageRenderer`, which can't wait for them to load.
enum LotPictures {
    static func keys(for lots: [BrickLink.Lot]) -> Set<BrickLink.Picture.Key> {
        Set(lots.compactMap { lot in lot.item.flatMap { BrickLink.Picture.Key(item: $0, color: lot.color) } })
    }

    static func cached(for lots: [BrickLink.Lot], from cache: BrickLink.PictureCache) async -> [BrickLink.Picture.Key: CGImage] {
        var pictures: [BrickLink.Picture.Key: CGImage] = [:]
        for key in keys(for: lots) {
            if let image = await cache.cachedPicture(for: key)?.makeImage() { pictures[key] = image }
        }
        return pictures
    }

    /// Reports the cached pictures at once, then each missing one as it downloads (six at a time).
    @MainActor
    static func load(for lots: [BrickLink.Lot], from cache: BrickLink.PictureCache,
                     update: @MainActor (BrickLink.Picture.Key, CGImage) -> Void) async {
        let cached = await cached(for: lots, from: cache)
        for (key, image) in cached { update(key, image) }
        var pending = Array(keys(for: lots).subtracting(cached.keys))
        guard !pending.isEmpty else { return }
        await withTaskGroup(of: (BrickLink.Picture.Key, CGImage?).self) { group in
            func next() {
                guard let key = pending.popLast() else { return }
                group.addTask { (key, try? await cache.picture(for: key).makeImage()) }
            }
            for _ in 0 ..< 6 { next() }
            for await (key, image) in group {
                if let image { update(key, image) }
                next()
            }
        }
    }
}

extension [BrickLink.Lot] {
    /// By location (remarks), lots without one last; the order for collecting an order's lots.
    func sortedForPicking() -> [BrickLink.Lot] {
        sorted { a, b in
            switch (a.remarks.isEmpty, b.remarks.isEmpty) {
            case (false, true): return true
            case (true, false): return false
            default:
                let order = a.remarks.localizedStandardCompare(b.remarks)
                return order == .orderedSame ? a.itemID.localizedStandardCompare(b.itemID) == .orderedAscending
                    : order == .orderedAscending
            }
        }
    }
}

// MARK: Pages

private struct PrintPage: View {
    let job: PrintJob
    let index: Int
    let lots: [BrickLink.Lot]
    let pageCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if index == 0 { header }
            columnHeader
            ForEach(lots) { lot in
                Group {
                    switch job.template {
                    case .classicList: ClassicRow(lot: lot, image: job.image(for: lot), currencyCode: job.currencyCode)
                    case .pickList: PickRow(lot: lot, image: job.image(for: lot))
                    }
                }
                .frame(height: job.template.rowHeight)
                Divider()
            }
            if job.template == .classicList, index == pageCount - 1 { summary }
            Spacer(minLength: 0)
            footer
        }
        .padding(PrintJob.margin)
        .frame(width: job.paper.size.width, height: job.paper.size.height, alignment: .topLeading)
        .background(.white)
        .environment(\.colorScheme, .light)
        .font(.system(size: 9))
        .foregroundStyle(.black)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(job.title).font(.system(size: 20, weight: .bold))
            Text(job.date, format: .dateTime.day().month(.wide).year())
                .foregroundStyle(.secondary)
        }
        .frame(height: 70, alignment: .topLeading)
    }

    @ViewBuilder
    private var columnHeader: some View {
        Group {
            switch job.template {
            case .classicList:
                HStack(spacing: 8) {
                    Color.clear.frame(width: 48)
                    Text("Qty").frame(width: 36, alignment: .trailing)
                    Text("Item").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Color").frame(width: 110, alignment: .leading)
                    Text("Cond.").frame(width: 34, alignment: .leading)
                    Text("Price").frame(width: 52, alignment: .trailing)
                    Text("Total").frame(width: 58, alignment: .trailing)
                }
            case .pickList:
                HStack(spacing: 8) {
                    Color.clear.frame(width: 16)
                    Text("Location").frame(width: 90, alignment: .leading)
                    Text("Qty").frame(width: 36, alignment: .trailing)
                    Color.clear.frame(width: 48)
                    Text("Item").frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.system(size: 8, weight: .semibold))
        .textCase(.uppercase)
        .foregroundStyle(.secondary)
        .frame(height: 22, alignment: .bottom)
        .padding(.bottom, 2)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var summary: some View {
        let all = job.lots
        let items = all.reduce(0) { $0 + $1.quantity }
        let total = all.reduce(0) { $0 + $1.total }
        return HStack {
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(all.count) lots · \(items) items")
                Text(total, format: .currency(code: job.currencyCode))
                    .font(.system(size: 13, weight: .bold))
            }
        }
        .frame(height: 56, alignment: .topTrailing)
        .padding(.top, 10)
    }

    private var footer: some View {
        HStack {
            Text(job.title)
            Spacer()
            Text("Page \(index + 1) of \(pageCount)")
        }
        .font(.system(size: 8))
        .foregroundStyle(.secondary)
        .frame(height: 28, alignment: .bottom)
    }
}

private struct PrintPicture: View {
    let image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: 48, height: 38)
    }
}

private struct ItemText: View {
    let lot: BrickLink.Lot

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(lot.itemName.isEmpty ? lot.itemID : lot.itemName).lineLimit(2)
            Text(lot.itemID).font(.system(size: 7.5)).foregroundStyle(.secondary)
        }
    }
}

private struct ClassicRow: View {
    let lot: BrickLink.Lot
    let image: CGImage?
    let currencyCode: String

    var body: some View {
        HStack(spacing: 8) {
            PrintPicture(image: image)
            Text(lot.quantity, format: .number).frame(width: 36, alignment: .trailing)
            ItemText(lot: lot).frame(maxWidth: .infinity, alignment: .leading)
            Text(lot.colorName).lineLimit(2).frame(width: 110, alignment: .leading)
            Text(lot.condition.title).frame(width: 34, alignment: .leading)
            Text(lot.price, format: .currency(code: currencyCode)).frame(width: 52, alignment: .trailing)
            Text(lot.total, format: .currency(code: currencyCode)).frame(width: 58, alignment: .trailing)
        }
        .monospacedDigit()
    }
}

private struct PickRow: View {
    let lot: BrickLink.Lot
    let image: CGImage?

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).stroke(lineWidth: 0.8).frame(width: 12, height: 12).frame(width: 16)
            Text(lot.remarks).font(.system(size: 10, weight: .semibold)).lineLimit(2).frame(width: 90, alignment: .leading)
            Text(lot.quantity, format: .number).font(.system(size: 13, weight: .bold)).monospacedDigit()
                .frame(width: 36, alignment: .trailing)
            PrintPicture(image: image)
            VStack(alignment: .leading, spacing: 1) {
                Text(lot.itemName.isEmpty ? lot.itemID : lot.itemName).lineLimit(1)
                Text("\(lot.itemID) · \(lot.colorName) · \(Text(lot.condition.title))")
                    .font(.system(size: 7.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: Sending to a printer

@MainActor
enum PDFPrinter {
    static func print(_ data: Data, jobName: String) {
        #if os(macOS)
        guard let document = PDFDocument(data: data) else { return }
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        let operation = document.printOperation(for: info, scalingMode: .pageScaleToFit, autoRotate: true)
        operation?.jobTitle = jobName
        operation?.run()
        #else
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = jobName
        info.outputType = .general
        controller.printInfo = info
        controller.printingItem = data
        controller.present(animated: true)
        #endif
    }
}

/// A PDF for `fileExporter`.
nonisolated struct PDFFile: FileDocument {
    static let readableContentTypes: [UTType] = [.pdf]
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: Sheet

/// Chooses the paper, previews the first page, then prints or exports a PDF.
struct PrintSheet: View {
    let model: InventoryViewModel
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    private let template = PrintTemplate.classicList
    @State private var paper = PaperSize.default
    @State private var selectedOnly = false
    @State private var job: PrintJob?
    @State private var preview: CGImage?
    @State private var pictures: [BrickLink.Picture.Key: CGImage] = [:]
    @State private var exportFile: PDFFile?
    @State private var isLoadingPictures = false

    private var hasSelection: Bool { !model.selection.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Paper", selection: $paper) {
                        ForEach(PaperSize.allCases) { Text($0.title).tag($0) }
                    }
                    if hasSelection {
                        Toggle("Selected Lots Only", isOn: $selectedOnly)
                    }
                }
                Section {
                    ZStack {
                        if let preview {
                            Image(decorative: preview, scale: 2)
                                .resizable()
                                .scaledToFit()
                                .shadow(radius: 2)
                        } else {
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                    .accessibilityLabel("Preview of the first page")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Print")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Export PDF…", systemImage: "square.and.arrow.up") { exportFile = PDFFile(data: makeJob().pdfData()) }
                        .disabled(isLoadingPictures)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Print…", systemImage: "printer") {
                        let job = makeJob()
                        PDFPrinter.print(job.pdfData(), jobName: job.title)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isLoadingPictures)
                }
            }
            .fileExporter(isPresented: Binding { exportFile != nil } set: { if !$0 { exportFile = nil } },
                          document: exportFile, contentType: .pdf, defaultFilename: model.document.title) { result in
                if case .success = result { dismiss() }
            }
        }
        .frame(minWidth: 420, idealWidth: 480, minHeight: 560)
        .task { await loadPictures() }
        .task(id: PreviewInput(template: template, paper: paper, selectedOnly: selectedOnly, pictures: pictures.count)) {
            // Debounced: pictures arriving one by one would otherwise re-render the page each time.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            preview = makeJob().pageImage(0)
        }
    }

    private struct PreviewInput: Hashable {
        var template: PrintTemplate
        var paper: PaperSize
        var selectedOnly: Bool
        var pictures: Int
    }

    private func makeJob() -> PrintJob {
        var lots = model.rows.map(\.lot)
        if selectedOnly, hasSelection { lots = lots.filter { model.selection.contains($0.id) } }
        var job = PrintJob(title: model.document.title, currencyCode: model.document.inventory.currencyCode,
                           template: template, paper: paper, lots: lots)
        job.pictures = pictures
        return job
    }

    /// Shows cached pictures at once, then downloads the missing ones so every lot gets its picture.
    private func loadPictures() async {
        isLoadingPictures = true
        defer { isLoadingPictures = false }
        await LotPictures.load(for: makeJob().lots, from: workspace.pictures) { pictures[$0] = $1 }
    }
}
