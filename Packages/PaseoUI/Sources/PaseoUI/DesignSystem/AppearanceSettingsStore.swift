#if canImport(UIKit)
import CoreGraphics
import Foundation
import Observation

/// The two font settings the type builders need while a view evaluates: Interface size and Code
/// font family.
///
/// `@AppStorage` re-runs only the view that declares it, and fonts are resolved deep inside
/// `.equatable()` transcript rows, so a stored choice alone reached only the settings row. Reading
/// these values from `Typography`/`ProseFonts` during body evaluation makes every mounted view that
/// asks for a `.paseo` font observe the change and redraw in place, without changing identity (no
/// lost scroll or expanded state).
///
/// Main-actor confined: the Settings rows are its only writers, view bodies (and the UIKit views
/// SwiftUI updates on the main actor) its readers. The font builders are nonisolated because
/// Markdown keeps them in value types, so they read through `MainActor.assumeIsolated`; a `Font` is
/// only built while SwiftUI evaluates a view.
@MainActor
@Observable
final class AppearanceSettingsStore {
    static let shared = AppearanceSettingsStore()

    /// The interface type ramp's multiplier (`ClaudeInterfaceSize.scale()`); 1 at the default.
    private(set) var interfaceScale: CGFloat
    /// The code family; empty is the system mono face.
    private(set) var codeFontFamily: String

    private init() {
        interfaceScale = ClaudeInterfaceSize.scale()
        codeFontFamily = ClaudeCodeFont.current()
    }

    /// Re-reads Interface size from storage after the Settings row committed it. Equal values do
    /// not publish, so an unchanged commit re-runs no view.
    func refreshInterfaceScale() {
        let scale = ClaudeInterfaceSize.scale()
        if interfaceScale != scale { interfaceScale = scale }
    }

    /// Re-reads Code font from storage after the Settings row committed it.
    func refreshCodeFontFamily() {
        let family = ClaudeCodeFont.current()
        if codeFontFamily != family { codeFontFamily = family }
    }

    // MARK: Nonisolated access for value types and the settings helpers

    /// The interface scale, for a `.paseo` font built during body evaluation.
    nonisolated static func currentInterfaceScale() -> CGFloat {
        MainActor.assumeIsolated { shared.interfaceScale }
    }

    /// The code family, for a mono font built during body evaluation.
    nonisolated static func currentCodeFontFamily() -> String {
        MainActor.assumeIsolated { shared.codeFontFamily }
    }

    /// Called by the Settings rows, whose methods are not actor-isolated. Always on the main actor.
    nonisolated static func refreshInterfaceScaleFromDefaults() {
        MainActor.assumeIsolated { shared.refreshInterfaceScale() }
    }

    nonisolated static func refreshCodeFontFamilyFromDefaults() {
        MainActor.assumeIsolated { shared.refreshCodeFontFamily() }
    }
}
#endif
