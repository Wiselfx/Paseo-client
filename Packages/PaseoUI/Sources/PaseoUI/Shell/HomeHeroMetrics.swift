#if canImport(UIKit)
import SwiftUI

/// Metrics shared by the one home geometry (E2 §3).
enum HomeHeroMetrics {
    /// The home header's resting height: `ShellHeader`'s 48 pt row (its own `minHeight`). A page
    /// that draws no header — the launch frame — reserves exactly this, so the hero sits where
    /// the draft draws it and the hand-off moves nothing (H4 §1). It is the exact height, not an
    /// estimate: the draft's header title is bar chrome and is capped so its line box never makes
    /// the row taller (`DraftChatView.header`), and `EmptyMain`'s title is empty.
    static let headerHeight: CGFloat = 48
    /// The draft's resting chrome under the hero: its workspace line (28 pt + 4 pt), the Import
    /// session pill (44 pt + 4 pt + 8 pt) and its one-line composer (48 pt + 8 pt). Screens with
    /// no footer of their own reserve exactly this strip, so the greeting sits where the draft
    /// draws it and the hand-off moves nothing. The pill is reserved even on hosts that cannot
    /// import: its capability arrives with `server_info`, after the launch frame is drawn.
    static let draftChrome: CGFloat = 144
}
#endif
