import BrickStoreKit
import SwiftUI

/// The catalog database's load/update state, at the bottom of the sidebar.
struct CatalogStatusView: View {
    let store: DatabaseStore

    var body: some View {
        Group {
            switch store.state {
            case .loading:
                progress("Loading Catalog…")
            case .updating:
                progress("Updating Catalog…")
            case let .error(message):
                VStack(alignment: .leading, spacing: 4) {
                    Label(store.database == nil ? "Catalog Unavailable" : "Catalog Update Failed",
                          systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                    Text(message)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Button("Try Again") { store.checkForUpdates() }
                        .buttonStyle(.borderless)
                }
            case .ready:
                if let date = store.database?.generationDate {
                    Text("Catalog from \(date, format: .dateTime.day().month().year())")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func progress(_ title: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
            Text(title)
                .foregroundStyle(.secondary)
        }
    }
}
