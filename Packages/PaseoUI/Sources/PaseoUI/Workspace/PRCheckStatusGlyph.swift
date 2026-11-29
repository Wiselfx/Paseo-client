#if canImport(UIKit)
import SwiftUI

/// A check's outcome glyph: passed, failed or still running, in the row's colour.
struct PRCheckStatusGlyph: View {
    let status: String?
    /// A GitLab job marked `allow_failure` that failed is not a failing pipeline.
    var failingWhenAllowed = true

    var body: some View {
        let failing = PRCheckStatus.isFailing(status)
        let passing = PRCheckStatus.isPassing(status)
        Image(systemName: passing ? "checkmark.circle.fill" : failing ? "xmark.circle.fill" : "circle.dashed")
            .font(.glyph(.small, weight: .medium))
            .foregroundStyle(
                passing
                    ? Palette.successInk
                    : failing && failingWhenAllowed ? Palette.failureInk : Palette.warning
            )
            .accessibilityHidden(true)
    }
}
#endif
