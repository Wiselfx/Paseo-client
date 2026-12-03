import SwiftUI
import Testing

@testable import PaseoUI

#if canImport(UIKit)
/// The type ramp: every role keeps its authored size, and the content-size category maps onto the
/// same ladder SwiftUI's `DynamicTypeSize` uses so the baked roles (`callout`, `largeTitle`, prose
/// headings, glyphs) track an OS or in-app Content size change.
@Suite struct TypographyScaleTests {
    @Test func roleSizesAreUnchanged() {
        #expect(TextRole.largeTitle.size == 28)
        #expect(TextRole.title.size == 20)
        #expect(TextRole.processTitle.size == 14)
        #expect(TextRole.process.size == 13)
        #expect(TextRole.headline.size == 17)
        #expect(TextRole.body.size == 17)
        #expect(TextRole.callout.size == 15)
        #expect(TextRole.footnote.size == 13)
        #expect(TextRole.caption.size == 12)
        #expect(TextRole.caption2.size == 11)
        #expect(TextRole.code.size == 13)
        #expect(TextRole.codeSmall.size == 12)
        #expect(TextRole.codeCaption.size == 11)
        #expect(TextRole.hero.size == 34)
    }

    @Test func categoryLadderMirrorsDynamicType() {
        #expect(UIContentSizeCategory.extraSmall.dynamicTypeSize == .xSmall)
        #expect(UIContentSizeCategory.small.dynamicTypeSize == .small)
        #expect(UIContentSizeCategory.medium.dynamicTypeSize == .medium)
        #expect(UIContentSizeCategory.large.dynamicTypeSize == .large)
        #expect(UIContentSizeCategory.extraLarge.dynamicTypeSize == .xLarge)
        #expect(UIContentSizeCategory.extraExtraLarge.dynamicTypeSize == .xxLarge)
        #expect(UIContentSizeCategory.extraExtraExtraLarge.dynamicTypeSize == .xxxLarge)
        #expect(UIContentSizeCategory.accessibilityMedium.dynamicTypeSize == .accessibility1)
        #expect(UIContentSizeCategory.accessibilityLarge.dynamicTypeSize == .accessibility2)
        #expect(UIContentSizeCategory.accessibilityExtraLarge.dynamicTypeSize == .accessibility3)
        #expect(UIContentSizeCategory.accessibilityExtraExtraLarge.dynamicTypeSize == .accessibility4)
        #expect(
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.dynamicTypeSize == .accessibility5)
        // Anything outside the ladder reads as the reference size.
        #expect(UIContentSizeCategory(rawValue: "com.example.unknown").dynamicTypeSize == .large)
    }

    @Test func categoriesRoundTripThroughDynamicType() {
        for size in DynamicTypeSize.allCases {
            #expect(UIContentSizeCategory(dynamicTypeSize: size).dynamicTypeSize == size)
        }
    }

    @Test func shiftingClampsAtBothEnds() {
        #expect(UIContentSizeCategory.large.shifted(by: 1) == .extraLarge)
        #expect(UIContentSizeCategory.extraSmall.shifted(by: -2) == .extraSmall)
        #expect(
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.shifted(by: 2)
                == .accessibilityExtraExtraExtraLarge)
    }

    @Test func fixedGlyphIsAvailableForFixedControls() {
        // Icons inside a fixed box use an absolute face; this only proves the API exists.
        _ = Font.fixedGlyph(20, weight: .semibold)
    }
}
#endif
