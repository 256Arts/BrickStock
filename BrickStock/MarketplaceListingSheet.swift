import BrickStoreKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Create Listing: the lots to make listings from (`ids` empty = the shown lots).
struct ListingRequest: Identifiable {
    let id = UUID()
    var ids: Set<BrickLink.Lot.ID> = []
}

// MARK: Images

/// One square listing image: a set's picture with its price, or a grid of sets or minifigures with each price underneath.
/// Drawn at 600 points, rendered at 2× (1200 px).
struct ListingImage: View {
    let listing: MarketplaceListing
    let page: Int
    let pageCount: Int
    let pictures: [BrickLink.Picture.Key: CGImage]

    static let side: CGFloat = 600

    var body: some View {
        Group {
            if listing.isCombined { gridLayout } else { setLayout }
        }
        .frame(width: Self.side, height: Self.side)
        .background(.white)
        .environment(\.colorScheme, .light)
        .foregroundStyle(.black)
    }

    private func picture(for lot: BrickLink.Lot) -> some View {
        Group {
            if let key = lot.item.flatMap({ BrickLink.Picture.Key(item: $0, color: lot.color) }), let image = pictures[key] {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").font(.system(size: 28)).foregroundStyle(.gray.opacity(0.35))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Set

    @ViewBuilder
    private var setLayout: some View {
        if let entry = listing.entries.first {
            VStack(spacing: 14) {
                picture(for: entry.lot)
                VStack(spacing: 4) {
                    Text(listing.title)
                        .font(.system(size: 22, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    Text(MarketplaceListing.conditionText(entry.lot))
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                    Text(listing.priceText(entry.price))
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .padding(.top, 4)
                }
            }
            .padding(36)
        }
    }

    // MARK: Combined

    private var gridLayout: some View {
        let entries = listing.imagePages[page]
        let grid = MarketplaceListing.grid(for: entries.count)
        let priceSize = min(34, max(15, 118 / CGFloat(max(grid.columns, grid.rows))))
        return VStack(spacing: 0) {
            VStack(spacing: 10) {
                ForEach(0 ..< grid.rows, id: \.self) { row in
                    HStack(spacing: 10) {
                        ForEach(0 ..< grid.columns, id: \.self) { column in
                            let index = row * grid.columns + column
                            if index < entries.count {
                                cell(entries[index], priceSize: priceSize)
                            } else {
                                Color.clear
                            }
                        }
                    }
                }
            }
            .padding(20)
            if !listing.tiersText.isEmpty || pageCount > 1 { footer }
        }
    }

    private func cell(_ entry: MarketplaceListing.Entry, priceSize: CGFloat) -> some View {
        VStack(spacing: 2) {
            picture(for: entry.lot)
                .overlay(alignment: .topTrailing) {
                    if entry.lot.quantity > 1 {
                        Text("×\(entry.lot.quantity)")
                            .font(.system(size: priceSize * 0.45, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 5)
                            .background(.white.opacity(0.85), in: .capsule)
                            .foregroundStyle(.secondary)
                    }
                }
                .overlay(alignment: .topLeading) {
                    Text(entry.number, format: .number)
                        .font(.system(size: priceSize * 0.45, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            Text(listing.priceText(entry.price))
                .font(.system(size: priceSize, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            Text(listing.tiersText)
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer(minLength: 12)
            if pageCount > 1 {
                Text("\(page + 1) of \(pageCount)")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 50)
        .background(Color(white: 0.93))
    }
}

/// A rendered listing image, for sharing and saving.
nonisolated struct ListingImageFile: Transferable, FileDocument {
    static let readableContentTypes: [UTType] = [.png]
    var name: String
    var data: Data

    init(name: String, data: Data) {
        self.name = name
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
        name = configuration.file.filename ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let wrapper = FileWrapper(regularFileWithContents: data)
        wrapper.preferredFilename = name + ".png"
        return wrapper
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.data }
            .suggestedFileName { $0.name + ".png" }
    }

    static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

// MARK: Sheet

/// Makes marketplace listings from the lots. The options come first (which lots, how they group, pricing, bundle
/// discounts), then the chosen listing's images, title and description. The lots themselves don't change.
struct MarketplaceListingSheet: View {
    let model: InventoryViewModel
    let request: ListingRequest
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppSettings.pricingStrategy) private var strategy = BrickLink.PricingStrategy()
    @AppStorage(AppSettings.priceGuideVAT) private var vat = BrickLink.VatType.excluded
    @AppStorage(AppSettings.listingAdjustment) private var adjustment = 0.0
    @AppStorage(AppSettings.listingMinimumPrice) private var minimumPrice = 0.0
    @AppStorage(AppSettings.listingCombinesSets) private var combinesSets = false
    @AppStorage(AppSettings.listingSplitsByTheme) private var splitsByTheme = false
    @AppStorage(AppSettings.listingMinimumSetsPerTheme) private var minimumSetsPerTheme = 3
    @AppStorage(AppSettings.listingMinimumMinifiguresPerTheme) private var minimumMinifiguresPerTheme = 5
    @AppStorage(AppSettings.listingTiers) private var tiers = DiscountTiers.default
    @AppStorage(AppSettings.listingFirmPrices) private var firmPrices = false
    @State private var enlarged: PreviewIndex?
    @State private var selectedOnly = true
    @State private var selectedID: String?
    @State private var guides: [BrickLink.PriceGuide.Key: BrickLink.PriceGuide] = [:]
    @State private var isLoadingPrices = false
    @State private var pictures: [BrickLink.Picture.Key: CGImage] = [:]
    @State private var images: [ListingImageFile] = []
    @State private var previews: [CGImage] = []
    @State private var isSaving = false

    private var sourceIDs: Set<BrickLink.Lot.ID> {
        request.ids.isEmpty ? model.selection : request.ids
    }

    private var hasSelection: Bool {
        model.rows.contains { sourceIDs.contains($0.lot.id) && MarketplaceListing.isListable($0.lot) }
    }

    /// The listable lots the listings are made from.
    private var lots: [BrickLink.Lot] {
        let lots = model.rows.map(\.lot).filter(MarketplaceListing.isListable)
        return selectedOnly && hasSelection ? lots.filter { sourceIDs.contains($0.id) } : lots
    }

    /// The system currency listings are priced in, if there's an exchange rate for it (else US dollars).
    private var currencyCode: String {
        let code = Locale.current.currency?.identifier ?? "USD"
        return workspace.exchangeRates.rate(from: "USD", to: code) == nil ? "USD" : code
    }

    private var pricing: ListingPricing {
        let rates = workspace.exchangeRates
        return ListingPricing(strategy: strategy, adjustment: adjustment, minimumPrice: minimumPrice, vatType: vat,
                              guides: guides, guideRate: rates.rate(from: "USD", to: currencyCode) ?? 1,
                              lotRate: rates.rate(from: model.document.inventory.currencyCode, to: currencyCode) ?? 1)
    }

    private var options: MarketplaceListing.Options {
        MarketplaceListing.Options(combinesSets: combinesSets, splitsByTheme: splitsByTheme,
                                   minimumSetsPerTheme: minimumSetsPerTheme,
                                   minimumMinifiguresPerTheme: minimumMinifiguresPerTheme, tiers: tiers.tiers,
                                   currencyCode: currencyCode, firmPrices: firmPrices)
    }

    var body: some View {
        let lots = lots
        let pricing = pricing
        let listings = MarketplaceListing.listings(for: lots, options: options, price: pricing.price(for:))
        let listing = listings.first { $0.id == selectedID } ?? listings.first
        NavigationStack {
            Group {
                if lots.isEmpty {
                    ContentUnavailableView("No Sets or Minifigures", systemImage: "tag",
                                           description: Text("Listings are made from sets and minifigures in stock."))
                } else {
                    form(lots: lots, listing: listing, listings: listings)
                }
            }
            .navigationTitle("Create Listing")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done", systemImage: "xmark", role: .close) { dismiss() } }
                if let listing, !images.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Save Images…", systemImage: "square.and.arrow.down") { isSaving = true }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        ShareLink(items: images, subject: Text(listing.title), message: Text(listing.description)) { image in
                            SharePreview(image.name, image: Image(systemName: "photo"))
                        }
                    }
                }
            }
            .fileExporter(isPresented: $isSaving, documents: images, contentType: .png) { _ in }
            .sheet(item: $enlarged) { index in
                if previews.indices.contains(index.value) {
                    NavigationStack {
                        Image(decorative: previews[index.value], scale: 2)
                            .resizable()
                            .scaledToFit()
                            .padding()
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Done", systemImage: "xmark", role: .close) { enlarged = nil }
                                }
                            }
                    }
                    .frame(minWidth: 520, minHeight: 560)
                }
            }
        }
        .frame(minWidth: 480, idealWidth: 560, minHeight: 680)
        .onAppear { selectedOnly = hasSelection }
        .task(id: lots.map(\.id)) {
            await LotPictures.load(for: lots, from: workspace.pictures) { pictures[$0] = $1 }
        }
        .task(id: PriceInput(lots: lots.map(\.id), vat: vat)) { await loadPriceGuides(for: lots) }
        .task(id: RenderInput(listing: listing, pictures: pictures.count)) {
            // Debounced: pictures arriving one by one, or typing a percentage, would re-render each time.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            render(listing)
        }
    }

    private struct PreviewIndex: Identifiable {
        var value: Int
        var id: Int { value }
    }

    private struct RenderInput: Hashable {
        var listing: MarketplaceListing?
        var pictures: Int
    }

    private struct PriceInput: Hashable {
        var lots: [BrickLink.Lot.ID]
        var vat: BrickLink.VatType
    }

    /// Cached price guides at once, then current ones (lots without data use their own price meanwhile).
    private func loadPriceGuides(for lots: [BrickLink.Lot]) async {
        guard let cache = await workspace.priceGuides() else { return }
        let keys = Set(lots.compactMap { $0.priceGuideKey(vatType: vat) })
        guides = await cache.cachedPriceGuides(for: keys)
        isLoadingPrices = true
        defer { isLoadingPrices = false }
        let fresh = await cache.priceGuides(for: keys)
        guard !Task.isCancelled else { return }
        guides.merge(fresh) { $1 }
    }

    private func render(_ listing: MarketplaceListing?) {
        guard let listing else { images = []; previews = []; return }
        let pages = listing.imagePages
        var rendered: [CGImage] = []
        for page in pages.indices {
            let renderer = ImageRenderer(content: ListingImage(listing: listing, page: page, pageCount: pages.count, pictures: pictures))
            renderer.scale = 2
            if let image = renderer.cgImage { rendered.append(image) }
        }
        previews = rendered
        let baseName = listing.title
        images = rendered.enumerated().compactMap { index, image in
            ListingImageFile.png(image).map { ListingImageFile(name: rendered.count > 1 ? "\(baseName) \(index + 1)" : baseName, data: $0) }
        }
    }

    // MARK: Form

    private func form(lots: [BrickLink.Lot], listing: MarketplaceListing?, listings: [MarketplaceListing]) -> some View {
        let hasSets = lots.contains { $0.itemTypeID == "S" }
        let hasMinifigures = lots.contains { $0.itemTypeID == "M" }
        let canSplit = hasMinifigures || (hasSets && combinesSets)
        return Form {
            Section {
                if hasSelection {
                    Toggle("Selected Lots Only", isOn: $selectedOnly)
                }
                if hasSets {
                    Toggle("Combine Sets", isOn: $combinesSets)
                }
                Toggle("Firm Prices", isOn: $firmPrices)
                if canSplit {
                    Toggle("Split by Theme", isOn: $splitsByTheme)
                    if splitsByTheme {
                        if hasSets, combinesSets {
                            Stepper("Sets per Theme: \(minimumSetsPerTheme)", value: $minimumSetsPerTheme, in: 1 ... 100)
                        }
                        if hasMinifigures {
                            Stepper("Minifigures per Theme: \(minimumMinifiguresPerTheme)", value: $minimumMinifiguresPerTheme, in: 1 ... 100)
                        }
                    }
                }
            } header: {
                Text("Listings")
            } footer: {
                if canSplit, splitsByTheme {
                    Text("A theme with at least this many gets its own listing; smaller themes share one.")
                } else if hasSets, !combinesSets {
                    Text("Each set is its own listing; minifigures share one.")
                }
            }

            pricingSection

            if listings.contains(where: \.isCombined) {
                tiersSection
            }

            if let listing {
                output(listing, listings: listings)
            } else {
                Section {
                    Text("No lots have a price.").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var pricingSection: some View {
        Section {
            LabeledContent("Adjust By") {
                HStack {
                    TextField("Adjust By", value: $adjustment, format: .number.precision(.fractionLength(0 ... 1)))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .numberEntry()
                    Text(verbatim: "%").foregroundStyle(.secondary)
                    Stepper("Adjust By", value: $adjustment, in: -90 ... 900, step: 1)
                        .labelsHidden()
                }
            }
            LabeledContent("Minimum Price") {
                TextField("Minimum Price", value: Binding { minimumPrice > 0 ? minimumPrice : nil } set: { minimumPrice = max(0, $0 ?? 0) },
                          format: .number.precision(.fractionLength(0)), prompt: Text("None"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .numberEntry()
            }
        } header: {
            HStack {
                Text("Pricing")
                if isLoadingPrices { ProgressView().controlSize(.small) }
            }
        } footer: {
            Text(pricingFooter)
        }
        .onChange(of: adjustment) { if !adjustment.isFinite { adjustment = 0 } else { adjustment = min(max(adjustment, -90), 900) } }
    }

    private var pricingFooter: String {
        var text = String(localized: "From the price guide (\(strategy.time.title), \(strategy.price.title)), in \(Locale.current.localizedString(forCurrencyCode: currencyCode) ?? currencyCode), rounded to round numbers.")
        if strategy.excludesCommentedLots {
            text += " " + String(localized: "Lots with comments, and lots without price guide data, use their own price.")
        } else {
            text += " " + String(localized: "Lots without price guide data use their own price.")
        }
        text += " " + String(localized: "Change the price guide values in Settings > Pricing.")
        return text
    }

    private func output(_ listing: MarketplaceListing, listings: [MarketplaceListing]) -> some View {
        Group {
            Section {
                if listings.count > 1 {
                    Picker("Listing", selection: Binding { listing.id } set: { selectedID = $0 }) {
                        ForEach(listings) { Text($0.shortTitle).tag($0.id) }
                    }
                }
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(previews.indices, id: \.self) { index in
                            Image(decorative: previews[index], scale: 2)
                                .resizable()
                                .scaledToFit()
                                .frame(width: previews.count > 1 ? 240 : 320)
                                .clipShape(.rect(cornerRadius: 6))
                                .shadow(radius: 2)
                                .onTapGesture { enlarged = PreviewIndex(value: index) }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityLabel("Enlarge image \(index + 1)")
                        }
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                }
                .frame(minHeight: 252)
                .overlay { if previews.isEmpty { ProgressView() } }
                .accessibilityLabel("Listing images")
            } header: {
                Text(listings.count > 1 ? "\(listings.count) Listings" : "Listing")
            } footer: {
                if listing.isCombined {
                    Text("Up to \(MarketplaceListing.maxPerImage) per image, numbered as in the description.")
                }
            }
            Section("Price") {
                LabeledContent("Lowest Item") { priceCopy(listing.minimumPrice, listing: listing) }
                LabeledContent("Total") { priceCopy(listing.totalPrice, listing: listing) }
            }
            Section("Title") { copyRow(listing.title) }
            Section("Description") { copyRow(listing.description) }
        }
    }

    private func priceCopy(_ price: Int, listing: MarketplaceListing) -> some View {
        let text = listing.priceText(price)
        return HStack {
            Text(text).textSelection(.enabled).monospacedDigit()
            Button("Copy", systemImage: "doc.on.doc") { Pasteboard.copy(text) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
    }

    private func copyRow(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Copy", systemImage: "doc.on.doc") { Pasteboard.copy(text) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
    }

    private var tiersSection: some View {
        Section {
            ForEach($tiers.tiers) { $tier in
                HStack {
                    Text("Buy")
                    TextField("Quantity", value: $tier.quantity, format: .number)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 56)
                        .numberEntry()
                    Text("get")
                    TextField("Percent", value: $tier.percent, format: .number)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 48)
                        .numberEntry()
                    Text("% off")
                    Spacer()
                    Button("Remove", systemImage: "minus.circle.fill", role: .destructive) {
                        withAnimation { tiers.tiers.removeAll { $0.id == tier.id } }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                }
                .monospacedDigit()
            }
            Button("Add Tier", systemImage: "plus") {
                let last = tiers.tiers.max { $0.quantity < $1.quantity }
                withAnimation {
                    tiers.tiers.append(.init(quantity: (last?.quantity ?? 0) + 5, percent: min((last?.percent ?? 0) + 10, 50)))
                }
            }
        } header: {
            Text("Bundle Discounts")
        } footer: {
            Text("Shown under the images of combined listings and listed in their descriptions.")
        }
    }
}
