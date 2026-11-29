#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The SwiftUI side of the trait: `RootView` sets `\.themeChoice`, the shell re-applies it to its
/// hosting roots, and SwiftUI bridges it into the UIKit trait collections their views see.
struct ThemeChoiceKey: EnvironmentKey {
    static let defaultValue = ClaudeAppearance.system
}
extension ThemeChoiceKey: UITraitBridgedEnvironmentKey {
    static func read(from traitCollection: UITraitCollection) -> ClaudeAppearance {
        traitCollection.themeChoice
    }

    static func write(to mutableTraits: inout any UIMutableTraits, value: ClaudeAppearance) {
        mutableTraits[ThemeChoiceTrait.self] = value
    }
}
#endif
