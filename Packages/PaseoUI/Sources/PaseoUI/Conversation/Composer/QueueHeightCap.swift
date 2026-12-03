#if canImport(UIKit)
import SwiftUI

/// The composer queue's height cap. The queue gives up height before the message input does:
/// a long list scrolls once it reaches this frame. Upstream 6fffbb8c18
/// `packages/app/src/composer/queue/track.tsx` (`QUEUE_MAX_HEIGHT` / `..._COMPACT`).
enum QueueHeightCap {
    /// A few rows and the top of the next make a longer queue read as scrollable.
    static let regular: CGFloat = 240
    /// On a phone, keep about two rows usable beside the input and its attachments.
    static let compact: CGFloat = 140

    static func value(for horizontalSizeClass: UserInterfaceSizeClass?) -> CGFloat {
        horizontalSizeClass == .compact ? compact : regular
    }
}
#endif
