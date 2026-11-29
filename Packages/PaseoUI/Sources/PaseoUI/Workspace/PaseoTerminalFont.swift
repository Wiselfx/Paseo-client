#if canImport(UIKit)
import PaseoStore
import QuartzCore
import SwiftTerm
import SwiftUI
import UIKit

/// The terminal's mono font. The base is 13 pt, scaled by the Settings → General → Code size
/// step (`ClaudeTextScale.codeMultiplier()`, the same multiplier `Typography`
/// applies to code text elsewhere), so the terminal follows the user's code-size choice.
enum PaseoTerminalFont {
    static let baseSize: CGFloat = 13

    static func size() -> CGFloat {
        baseSize * ClaudeTextScale.codeMultiplier()
    }

    static func current() -> UIFont {
        let size = size()
        // Settings → General → Fonts → Code font applies to terminal output too. `UIFont(name:)`
        // takes a PostScript or family name; a name the system cannot resolve falls back to the
        // system mono face.
        let family = ClaudeCodeFont.current()
        if !family.isEmpty, let font = UIFont(name: family, size: size) {
            return font
        }
        return UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }
}
#endif
