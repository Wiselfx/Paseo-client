#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The theme variant as a UIKit trait, exactly like `PureBlackTrait`: the palette's `UIColor`
/// providers read it from the trait collection, so switching between the dark variants redraws
/// live instead of rebuilding the app. Light and System never consult it (they use the light
/// palette), and Pure black keeps its own trait.
struct ThemeChoiceTrait: UITraitDefinition {
    static let defaultValue = ClaudeAppearance.system
    static let identifier = "com.wiselfx.paseoclient.themeChoice"
}
#endif
