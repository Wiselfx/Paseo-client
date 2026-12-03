#if canImport(UIKit)
import Foundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PaseoStore

/// The "x" on an attachment pill's corner: always a separate action from the pill itself.
struct AttachmentRemoveButton: View {
    /// What the button removes, said by VoiceOver ("Remove report.pdf").
    let label: String
    let onRemove: () -> Void

    var body: some View {
        Button {
            onRemove()
        } label: {
            Image(systemName: "xmark")
                // The 20 pt badge cannot grow with Dynamic Type, so its glyph must not either.
                .font(.composerFixedGlyph(.small, weight: .bold))
                .foregroundStyle(.white)
                // A badge, not a row control: its painted disc is 20 pt, but its touch target is
                // still the composer's 44 pt.
                .frame(width: 20, height: 20)
                .composerControlProbe("composer.attachment.remove.visual")
                .background(Palette.mediaControl, in: .circle)
                .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
                .contentShape(.rect)
                .composerControlProbe("composer.attachment.remove.hit")
        }
        .buttonStyle(.paseoPress)
        .offset(x: 6, y: -6)
        .accessibilityLabel(label)
    }
}
#endif
