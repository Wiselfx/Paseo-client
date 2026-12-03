#if canImport(UIKit)
import SwiftUI

/// The floating magnifier that opens in-file find, shared by the source view and the editor so
/// both carry the same 44 pt touch target around the same 40 pt disc.
struct FileFindButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 40, height: 40)
                .background(Palette.panel, in: .circle)
                .overlay {
                    Circle().strokeBorder(Palette.tertiaryInk.opacity(0.2))
                }
                .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .padding(Space.md)
        .accessibilityLabel("Find in file")
        .accessibilityIdentifier("fileFind.open")
    }
}
#endif
