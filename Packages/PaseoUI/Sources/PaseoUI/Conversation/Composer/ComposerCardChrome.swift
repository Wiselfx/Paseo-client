#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The composer's card: a one-line pill at rest, a lifted card once open (UX-SPEC §4.1). Shared
/// by the live conversation and the draft so both grow the same way. The live conversation always
/// passes `expanded: true` (V5 §4.4); only the draft still collapses to the pill.
struct ComposerCardChrome: ViewModifier {
    let expanded: Bool
    /// The card's focused step. Callers pass false for a disabled or read-only card.
    var focused: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private var radius: CGFloat { expanded ? Radius.composer : Radius.composerPill }
    private var border: Color {
        focused ? Palette.composerBorderFocused : Palette.composerBorder
    }

    /// The soft lift Claude's card has in light (E1 §4); nothing in dark.
    private var shadow: Color { colorScheme == .dark ? .clear : Palette.composerShadow }

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, ComposerMetrics.sideInset)
            .padding(.vertical, expanded ? ComposerMetrics.verticalInset : 0)
            .frame(minHeight: ComposerMetrics.pillHeight)
            .background {
                RoundedRectangle(cornerRadius: radius)
                    .fill(Palette.composer)
                    .stroke(border, lineWidth: ComposerMetrics.hairline)
                    .shadow(color: shadow, radius: ComposerMetrics.shadowRadius,
                            y: ComposerMetrics.shadowY)
            }
            .composerControlProbe("composer.card")
    }
}

extension View {
    /// The focused variant (upstream 0d215ecf29): a neutral border step while the field edits, never
    /// the accent, and the same stroke width so the card never shifts. The resting overload stays
    /// in `LazyDictation.swift` for callers with no focus state.
    func composerCardChrome(expanded: Bool, focused: Bool) -> some View {
        modifier(ComposerCardChrome(expanded: expanded, focused: focused))
    }
}
#endif
