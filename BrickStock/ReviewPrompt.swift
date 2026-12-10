import StoreKit
import SwiftUI

extension View {
    /// Counts a positive moment each time `trigger` becomes true and asks for a review on the third (once; the system
    /// limits how often it actually shows). Never on launch or behind a button; skipped in screenshot runs.
    func asksForReview(after trigger: Bool) -> some View {
        modifier(ReviewPrompt(trigger: trigger))
    }
}

private struct ReviewPrompt: ViewModifier {
    let trigger: Bool
    @Environment(\.requestReview) private var requestReview
    @AppStorage(AppSettings.reviewMoments) private var moments = 0

    func body(content: Content) -> some View {
        content.onChange(of: trigger) { _, happened in
            guard happened, !ScreenshotMode.isActive, moments < 3 else { return }
            moments += 1
            if moments == 3 { requestReview() }
        }
    }
}
