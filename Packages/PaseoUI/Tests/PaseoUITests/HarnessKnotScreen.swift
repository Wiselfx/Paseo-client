#if canImport(UIKit)
import PaseoStore
import SwiftUI

@testable import PaseoUI

/// The production `ComposerKnot` in a composer-like card, at a given slot width. Used by both
/// the fixed-clock renders and the live pacing run.
struct HarnessKnotScreen: View {
    let session: ComposerKnotSession
    let level: LiveWaveformBuffer
    let assistant: LiveWaveformBuffer?
    let slotWidth: Double
    let dark: Bool
    var reduceMotion: Bool = false
    var timeOverride: TimeInterval?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Color.clear.frame(width: 44, height: 44)
                ComposerKnot(
                    session: session,
                    level: level,
                    assistantLevel: assistant,
                    accessibilityValue: "Listening",
                    timeOverride: timeOverride,
                    overridesActive: true)
                    .frame(width: slotWidth, height: 44)
                Color.clear.frame(width: 44, height: 44)
            }
            .frame(width: slotWidth + 104, height: 44)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            dark
                ? Color(red: 32 / 255, green: 32 / 255, blue: 31 / 255)
                : Color(red: 252 / 255, green: 252 / 255, blue: 251 / 255))
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.accessibilityReduceMotion, reduceMotion)
    }
}
#endif
