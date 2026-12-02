#if canImport(UIKit)
import SwiftUI

/// One small glyph action on a script's tunnel line. The glyph stays compact; the hit area is
/// 30 pt and the label is always explicit for VoiceOver.
struct ScriptTunnelIconButton: View {
    let systemName: String
    let label: String
    var tint: Color = Palette.secondaryInk
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Image(systemName: systemName)
                .font(.glyph(.small, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
#endif
