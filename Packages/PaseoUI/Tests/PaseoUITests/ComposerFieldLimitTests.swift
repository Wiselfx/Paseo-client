#if canImport(UIKit)
import CoreGraphics
import Testing

@testable import PaseoUI

/// The composer field's height budget: points above the keyboard, converted to the field's
/// actual line height so Dynamic Type cannot multiply the space it was allowed.
@Suite @MainActor
struct ComposerFieldLimitTests {
    @Test func budgetIsFortyPercentOfTheAvailableHeight() {
        #expect(ComposerFieldLimit.maxHeight(availableHeight: 800) == 320)
    }

    @Test func budgetFallsBackBeforeTheScreenIsMeasured() {
        #expect(ComposerFieldLimit.maxHeight(availableHeight: 0) == 200)
        #expect(ComposerFieldLimit.maxHeight(availableHeight: -10) == 200)
    }

    @Test func lineCountConvertsTheBudgetWithTheScaledLineHeight() {
        let available: CGFloat = 800
        let lineHeight = Typography.uiFont(.body).lineHeight
        let lines = CGFloat(ComposerFieldLimit.lines(availableHeight: available))
        // The field caps at `lines * lineHeight`; rounding down keeps it within the budget,
        // and the one-line slack tolerates the 3…10 line clamp.
        #expect(
            lines * lineHeight
                <= ComposerFieldLimit.maxHeight(availableHeight: available) + lineHeight)
    }
}
#endif
