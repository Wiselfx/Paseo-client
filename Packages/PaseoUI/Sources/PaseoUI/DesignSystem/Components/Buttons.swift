#if canImport(UIKit)
import SwiftUI

extension ButtonStyle where Self == PrimaryButtonStyle {
    static func paseoPrimary(isWorking: Bool = false) -> PrimaryButtonStyle {
        PrimaryButtonStyle(isWorking: isWorking)
    }
    /// The same capsule for an irreversible action: red fill, white ink ("Replace host identity").
    static func paseoDestructive(isWorking: Bool = false) -> PrimaryButtonStyle {
        PrimaryButtonStyle(isWorking: isWorking, isDestructive: true)
    }
}
extension ButtonStyle where Self == SecondaryButtonStyle {
    static var paseoSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}
/// Published by `PressableRowStyle` so a row's leading seat can follow the finger. Defaults to
/// false everywhere else.
extension EnvironmentValues {
    @Entry var claudeRowPressed = false
}
extension ButtonStyle where Self == PressableRowStyle {
    static var paseoRow: PressableRowStyle { PressableRowStyle() }

    /// The whole-row wash at a custom corner radius (compact sidebar rows use `.sm`).
    static func paseoRow(radius: CGFloat) -> PressableRowStyle {
        PressableRowStyle(radius: radius)
    }
}
extension ButtonStyle where Self == PaseoCardButtonStyle {
    /// Cards, tiles and chips: settle to `Metrics.cardPressScale` while held.
    static var paseoCardPress: PaseoCardButtonStyle { PaseoCardButtonStyle() }

    /// The same card press with Reduce Motion resolved by the host, which reads the environment
    /// once and passes it in so the style observance stays in the host.
    static func paseoCardPress(reduceMotion: Bool) -> PaseoCardButtonStyle {
        PaseoCardButtonStyle(reduceMotion: reduceMotion)
    }
}
#Preview("Light") {
    VStack(spacing: Space.lg) {
        Button("Primary") {}.buttonStyle(.paseoPrimary())
        Button("Primary disabled") {}.buttonStyle(.paseoPrimary()).disabled(true)
        Button("Primary working") {}.buttonStyle(.paseoPrimary(isWorking: true))
        Button("Secondary") {}.buttonStyle(.paseoSecondary)
    }
    .padding()
    .background(Palette.background)
    .preferredColorScheme(.light)
}
#Preview("Dark") {
    VStack(spacing: Space.lg) {
        Button("Primary") {}.buttonStyle(.paseoPrimary())
        Button("Primary disabled") {}.buttonStyle(.paseoPrimary()).disabled(true)
        Button("Primary working") {}.buttonStyle(.paseoPrimary(isWorking: true))
        Button("Secondary") {}.buttonStyle(.paseoSecondary)
    }
    .padding()
    .background(Palette.background)
    .preferredColorScheme(.dark)
}
#endif
