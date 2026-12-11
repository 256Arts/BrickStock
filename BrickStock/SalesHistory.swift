import BrickLinkWeb
import BrickStoreKit
import Foundation
import PriceHistoryKit

/// Monthly sales feed PriceHistoryKit's chart and forecast (in USD, like price guides).
extension MonthlySales: @retroactive PriceLogEntry {
    public var date: Date? { month }
    public var price: Double? { quantityAverage }
    public var currency: String? { nil }
    public var shopID: Int? { nil }
}

/// The sales history of the inspected lot, loaded per item and color.
@MainActor @Observable
final class SalesHistoryLoader {
    private(set) var history: SalesHistory?
    private(set) var key: BrickLink.PriceGuide.Key?
    private(set) var isLoading = false
    private(set) var failure: String?

    func load(_ key: BrickLink.PriceGuide.Key?, rates: ExchangeRateStore) async {
        self.key = key
        failure = nil
        guard let key else { history = nil; return }
        let store = SalesHistoryStore.shared
        // Show an outdated history right away while the current one loads.
        history = store.cached(for: key)
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await store.history(for: key, rates: rates)
            guard !Task.isCancelled else { return }
            history = fresh
        } catch is CancellationError {
        } catch {
            if history == nil { failure = error.localizedDescription }
        }
    }
}
