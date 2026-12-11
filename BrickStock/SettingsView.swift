import BrickStoreKit
import SwiftUI

/// Preferences: the Mac's Settings window (tabs), and a sheet from the sidebar on iOS (one form).
struct SettingsView: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        #if os(macOS)
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings().frame(height: 500) }
            Tab("Pricing", systemImage: "tag") { PricingSettings().frame(height: 600) }
            Tab("BrickLink", systemImage: "person.crop.circle") { AccountSettingsView().frame(height: 260) }
            Tab("Catalog", systemImage: "books.vertical") { CatalogSettings().frame(height: 520) }
            Tab("Assistants", systemImage: "point.3.connected.trianglepath.dotted") { MCPSettingsView().frame(height: 460) }
        }
        .frame(width: 520)
        #else
        Form {
            NavigationLink {
                AccountSettingsView()
            } label: {
                LabeledContent("BrickLink Account") {
                    Text(workspace.account.hasAccessToken ? "Signed In" : "Signed Out")
                }
            }
            GeneralSettings.sections
            PricingSettings.sections
            CatalogSettings.sections
        }
        #endif
    }
}

// MARK: General

private struct GeneralSettings: View {
    var body: some View {
        Form { Self.sections }
            .formStyle(.grouped)
    }

    @ViewBuilder static var sections: some View {
        DefaultsSection()
        LotsSection()
        NotificationsSection()
    }
}

/// How several remarks or comments share one field: consolidating joins them, picking splits a lot's remarks
/// into the locations it's stored in.
private struct LotsSection: View {
    private static let presets: [(separator: String, title: LocalizedStringKey)] = [
        (", ", "Comma"), ("; ", "Semicolon"), (" / ", "Slash"), (" | ", "Vertical Bar"), (" ", "Space"),
    ]

    @AppStorage(AppSettings.tagSeparator) private var separator = BrickLink.Lot.tagSeparator

    var body: some View {
        Section {
            Picker("Separator", selection: $separator) {
                ForEach(Self.presets, id: \.separator) { preset in
                    Text("\(Text(preset.title)) (A01\(preset.separator)B02)").tag(preset.separator)
                }
                if !Self.presets.contains(where: { $0.separator == separator }) {
                    Text(verbatim: "A01\(separator)B02").tag(separator)
                }
            }
        } header: {
            Text("Remarks and Comments")
        } footer: {
            Text("Consolidating lots combines their remarks and comments with this separator. When picking, a lot whose remarks list several locations is picked from one already on the way. Location names can’t contain it.")
        }
    }
}

private struct DefaultsSection: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.defaultCurrency) private var currency = ""
    @AppStorage(AppSettings.defaultCondition) private var condition = BrickLink.Condition.new

    var body: some View {
        Section {
            Picker("Currency", selection: $currency) {
                Text("System (\(Locale.current.currency?.identifier ?? "USD"))").tag("")
                ForEach(Set(workspace.exchangeRates.currencyCodes).union(currency.isEmpty ? [] : [currency]).sorted(), id: \.self) { code in
                    Text(code).tag(code)
                }
            }
            Picker("Condition", selection: $condition) {
                ForEach(BrickLink.Condition.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        } header: {
            Text("New Inventories and Lots")
        } footer: {
            Text("New inventories use this currency. Lots you add start with this condition.")
        }

        Section("Exchange Rates") {
            LabeledContent("Last Updated") {
                if let date = workspace.exchangeRates.lastRefresh {
                    Text(date, format: .relative(presentation: .named))
                } else {
                    Text("Never").foregroundStyle(.secondary)
                }
                Button("Reload") { Task { try? await workspace.exchangeRates.refreshNow() } }
            }
        }
    }
}

private struct NotificationsSection: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.newOrderNotifications) private var isOn = false
    @State private var isDenied = false

    var body: some View {
        Section {
            Toggle("New Orders", isOn: $isOn)
        } header: {
            Text("Notifications")
        } footer: {
            if isDenied {
                Text("Notifications are turned off for BrickStock in System Settings.")
            } else {
                Text("BrickStock checks BrickLink for new orders while it’s open, and on iPhone and iPad in the background too. Its icon shows how many orders there are to pick, ship or invoice.")
            }
        }
        .onChange(of: isOn) {
            Task {
                if isOn, !(await OrderAlerts.requestAuthorization()) {
                    isOn = false
                    isDenied = true
                }
                OrderAlerts.settingsChanged(workspace)
            }
        }
    }
}

// MARK: Pricing

private struct PricingSettings: View {
    var body: some View {
        Form { Self.sections }
            .formStyle(.grouped)
    }

    @ViewBuilder static var sections: some View { PricingSections() }
}

private struct PricingSections: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.pricingStrategy) private var strategy = BrickLink.PricingStrategy()
    @AppStorage(AppSettings.priceGuideVAT) private var vat = BrickLink.VatType.excluded
    @AppStorage(AppSettings.priceGuideMaxAge) private var maxAge = AppSettings.defaultPriceGuideMaxAge

    var body: some View {
        Section {
            PricingStrategyFields(strategy: $strategy, currencyCode: Locale.current.currency?.identifier ?? "USD")
        } header: {
            Text("Suggested Prices")
        } footer: {
            Text("Add Items fills in this price, and Apply Suggested Prices sets it on lots. It comes from the price guide for the lot’s condition, converted from US dollars; without data for the chosen period, the other one is used.")
        }

        SaleRulesSections()

        Section {
            Picker("VAT", selection: $vat) {
                Text("Excluded").tag(BrickLink.VatType.excluded)
                Text("EU").tag(BrickLink.VatType.eu)
                Text("Norway").tag(BrickLink.VatType.norway)
                Text("UK").tag(BrickLink.VatType.uk)
            }
        } header: {
            Text("Price Guide")
        } footer: {
            Text("Used for suggested prices, and for the price guide shown in the inspector and Add Items.")
        }

        Section {
            CacheAgePicker("Price Guides", days: $maxAge)
            Button("Clear Price Guide Cache", role: .destructive) {
                Task { await workspace.priceGuides()?.removeAll() }
            }
        } header: {
            Text("Refresh Cached Data When Older Than")
        }
        .onChange(of: maxAge) { Task { await AppSettings.applyCacheSettings(to: workspace) } }
    }
}

// MARK: Catalog

private struct CatalogSettings: View {
    var body: some View {
        Form { Self.sections }
            .formStyle(.grouped)
    }

    @ViewBuilder static var sections: some View { CatalogSection() }
}

private struct CatalogSection: View {
    @Environment(Workspace.self) private var workspace
    @AppStorage(AppSettings.pictureMaxAge) private var pictureAge = AppSettings.defaultPictureMaxAge
    @State private var pictureBytes = 0

    private var store: CatalogStore { workspace.catalog }
    private var isBusy: Bool { store.state == .loading || store.state == .updating }

    var body: some View {
        Section {
            LabeledContent("Status") {
                switch store.state {
                case .loading: Text("Loading…")
                case .updating: Text("Updating…")
                case .ready: Text("Up to Date").foregroundStyle(.secondary)
                case let .error(message): Text(message).foregroundStyle(.orange)
                }
            }
            if let date = store.catalog?.generationDate {
                LabeledContent("Catalog From", value: date.formatted(.dateTime.day().month().year()))
            }
            LabeledContent("Last Checked") {
                if let checked = store.lastChecked {
                    Text(checked, format: .relative(presentation: .named))
                } else {
                    Text("Never").foregroundStyle(.secondary)
                }
                Button("Check for Update Now") { store.checkForUpdates(force: true) }
                    .disabled(isBusy)
            }
        } header: {
            Text("BrickLink Catalog")
        } footer: {
            Text("The catalog is checked for updates every time BrickStock starts.")
        }

        Section {
            CacheAgePicker("Pictures", days: $pictureAge)
            LabeledContent("Picture Cache", value: Int64(pictureBytes).formatted(.byteCount(style: .file)))
            Button("Clear Picture Cache", role: .destructive) {
                Task {
                    await workspace.pictures.removeAll()
                    pictureBytes = await workspace.pictures.diskCacheSize
                }
            }
        } header: {
            Text("Refresh Cached Data When Older Than")
        }
        .task { pictureBytes = await workspace.pictures.diskCacheSize }
        .onChange(of: pictureAge) { Task { await AppSettings.applyCacheSettings(to: workspace) } }
    }
}

/// Cache lifetime as one of a few presets (in days); an older custom value stays selectable.
private struct CacheAgePicker: View {
    private static let presets: [(days: Int, title: LocalizedStringKey)] = [
        (1, "1 Day"), (7, "1 Week"), (30, "1 Month"), (90, "3 Months"), (180, "6 Months"), (365, "1 Year"),
    ]

    let title: LocalizedStringKey
    @Binding var days: Int

    init(_ title: LocalizedStringKey, days: Binding<Int>) {
        self.title = title
        _days = days
    }

    var body: some View {
        Picker(title, selection: $days) {
            if !Self.presets.contains(where: { $0.days == days }) {
                Text("\(days) Days").tag(days)
            }
            ForEach(Self.presets, id: \.days) { Text($0.title).tag($0.days) }
        }
    }
}
