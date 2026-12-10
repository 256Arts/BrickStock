import BrickStoreKit
import SwiftUI

/// The emoji flag for an ISO country code ("DE" → 🇩🇪); empty if there's none.
func flagEmoji(_ countryCode: String) -> String {
    let letters = countryCode.uppercased().unicodeScalars
    guard letters.count == 2, letters.allSatisfy({ ("A" ... "Z").contains($0) }) else { return "" }
    return String(String.UnicodeScalarView(letters.compactMap { Unicode.Scalar(0x1F1A5 + $0.value) }))
}

extension BrickLink.Day {
    /// For display: midnight of the day in the user's time zone.
    var localDate: Date { date(in: .current) }
}

/// Refresh (⌘R) for whatever the focused window shows.
struct RefreshAction {
    let perform: @MainActor () async -> Void
    @MainActor func callAsFunction() async { await perform() }
}

extension FocusedValues {
    @Entry var refreshAction: RefreshAction?
}

enum Pasteboard {
    static func copy(_ string: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #else
        UIPasteboard.general.string = string
        #endif
    }
}

extension Notification.Name {
    /// The app became frontmost again (e.g. back from the browser). `scenePhase` doesn't change on macOS
    /// when switching apps, so this listens to the application itself.
    static var appDidBecomeActive: Notification.Name {
        #if os(macOS)
        NSApplication.didBecomeActiveNotification
        #else
        UIApplication.didBecomeActiveNotification
        #endif
    }
}

/// "Updated 5 minutes ago", "Updating…" or the last error, under a BrickLink list.
struct RemoteStatusBar: View {
    let status: BrickLinkAccount.UpdateStatus
    let lastUpdated: Date?

    var body: some View {
        Group {
            switch status {
            case .updating:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Updating…")
                }
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
            case .idle:
                if let lastUpdated {
                    Text("Updated \(lastUpdated, format: .relative(presentation: .named))")
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
    }
}

/// Empty and failed states of a BrickLink list.
struct RemoteEmptyView: View {
    let title: LocalizedStringResource
    let systemImage: String
    let status: BrickLinkAccount.UpdateStatus
    let hasValue: Bool
    let retry: () async -> Void

    var body: some View {
        switch status {
        case .updating where !hasValue:
            ProgressView("Downloading…")
        case let .failed(message) where !hasValue:
            ContentUnavailableView {
                Label("Couldn’t Download", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await retry() } }
            }
        default:
            ContentUnavailableView { Label { Text(title) } icon: { Image(systemName: systemImage) } }
        }
    }
}

/// Context menu items shared by orders, carts and wanted lists.
struct SourceMenuItems: View {
    let source: BrickLink.Source
    let window: WindowModel
    @Environment(Workspace.self) private var workspace
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    var body: some View {
        if supportsMultipleWindows {
            Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                openWindow(value: InventoryID.brickLink(source))
            }
        }
        Button("Duplicate to Parts Lists", systemImage: "plus.square.on.square") { window.duplicate(.brickLink(source), in: workspace) }
        Button("Open on BrickLink", systemImage: "safari") { openURL(source.webPage) }
    }
}
