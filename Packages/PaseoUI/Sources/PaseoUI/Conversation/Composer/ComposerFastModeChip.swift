#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The "Fast" chip in the control row, shown while the provider's fast mode is on; a tap turns it
/// off.
struct ComposerFastModeChip: View {
    let onTurnOff: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            Haptics.selection()
            onTurnOff()
        } label: {
            Label {
                Text("Fast")
                    .font(.paseo(ComposerMetrics.chipTextRole))
                    // One line, always: in a cramped row the chip must shrink, not wrap and grow
                    // taller than the 36 pt disc it sits beside.
                    .lineLimit(1)
            } icon: {
                Image(systemName: "bolt.fill")
                    .font(.glyph(ComposerMetrics.chipIconSize, weight: ComposerMetrics.iconWeight))
            }
            .labelStyle(.titleAndIcon)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, ComposerMetrics.chipPadding)
            .composerChip(id: "composer.fast")
        }
        .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
        // Share the model chip's priority: the two chips split the width the fixed-size controls
        // leave, instead of the model name taking all of it and collapsing Fast to a wrapped stack.
        .layoutPriority(1)
        .accessibilityLabel("Fast mode on; turn off")
        .accessibilityIdentifier("composer.fastmode")
    }
}
#endif
