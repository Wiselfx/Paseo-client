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
            // The pipeline rows and stages draw only this glyph, so it is their one outcome
            // signal; the row that also speaks the status hides it instead.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        if PRCheckStatus.isPassing(status) { return "Passed" }
        if PRCheckStatus.isFailing(status) {
            return failingWhenAllowed ? "Failed" : "Failed, allowed to fail"
        }
        guard let status, !status.isEmpty else { return "Status unknown" }
        return "Running"
    }
}
#endif
