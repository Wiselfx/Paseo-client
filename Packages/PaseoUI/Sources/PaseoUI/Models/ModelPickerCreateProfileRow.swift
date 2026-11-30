#if canImport(UIKit)
import SwiftUI

/// Shown when the host supports profiles but has none: the picker's way into the profile roster.
/// Mirrors upstream's `CreateAgentProfileRow`.
struct ModelPickerCreateProfileRow: View {
    let onCreate: () -> Void

    var body: some View {
        Button(action: onCreate) {
            HStack(spacing: Space.md) {
                Image(systemName: "plus")
                    .font(.glyph(.regular, weight: .light))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 30, height: 30)
                    .background(Palette.chip, in: .rect(cornerRadius: Radius.sm, style: .continuous))
                Text("Create profile")
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.secondaryInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.paseoRow)
        .accessibilityIdentifier("model.profiles.create")
    }
}
#endif
