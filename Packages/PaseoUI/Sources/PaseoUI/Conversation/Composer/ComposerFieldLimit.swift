#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Shared composer pieces

/// V5 §3: a long draft must never push the composer's controls under the keyboard. The field grows
/// to a height budget and then scrolls inside itself.
enum ComposerFieldLimit {
    /// The limit before the screen has been measured.
    static let unmeasured = 9

    /// The field may take this share of the space above the keyboard.
    static let availableFraction: CGFloat = 0.4
    /// A conservative point budget while the screen's height is unknown.
    static let fallbackHeight: CGFloat = 200

    /// The field's cap in points. Unlike a line count, points do not change meaning with
    /// Dynamic Type: at accessibility sizes a fixed line budget reached ~1.7x the intended space.
    static func maxHeight(availableHeight: CGFloat) -> CGFloat {
        availableHeight > 0
            ? (availableHeight * availableFraction).rounded(.down) : fallbackHeight
    }

    /// The cap as a line count for `ComposerUITextView.fittedSize`. Divides the point budget by
    /// the field's **actual** scaled line height, so the height it produces stays within
    /// `availableFraction` at every Dynamic Type size.
    static func lines(availableHeight: CGFloat) -> Int {
        guard availableHeight > 0 else { return unmeasured }
        let lineHeight = Typography.uiFont(.body).lineHeight
        guard lineHeight > 0 else { return unmeasured }
        return min(10, max(3, Int(maxHeight(availableHeight: availableHeight) / lineHeight)))
    }
}
#endif
