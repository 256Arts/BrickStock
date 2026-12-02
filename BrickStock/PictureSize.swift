import SwiftUI

/// How tall lot rows (and their pictures) are; text stays at body size.
enum PictureSize: Int, CaseIterable, Identifiable {
    case small, medium, large

    static let storageKey = "lotPictureSize"

    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }

    /// Picture height in the table (rows end up ≈20, 32+padding, 56pt).
    var tableHeight: CGFloat {
        switch self {
        case .small: 16
        case .medium: 32
        case .large: 52
        }
    }

    /// Picture size in the compact list.
    var listSize: CGSize {
        switch self {
        case .small: CGSize(width: 28, height: 24)
        case .medium: CGSize(width: 48, height: 40)
        case .large: CGSize(width: 72, height: 60)
        }
    }

    var larger: PictureSize? { PictureSize(rawValue: rawValue + 1) }
    var smaller: PictureSize? { PictureSize(rawValue: rawValue - 1) }
}
