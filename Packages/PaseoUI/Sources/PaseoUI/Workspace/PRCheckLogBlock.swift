#if canImport(UIKit)
import SwiftUI

/// A horizontally scrollable monospaced block; logs keep their lines and can be selected.
struct PRCheckLogBlock: View {
    let text: String

    var body: some View {
        // Both axes, capped at the shared preview height: a long log tail scrolls inside its
        // block instead of pushing the sheet taller.
        ScrollView([.horizontal, .vertical]) {
            Text(text)
                .font(.paseo(.codeSmall))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: false)
                .padding(Space.sm)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: Metrics.sourcePreviewMaxHeight, alignment: .topLeading)
        .background(Palette.codeSurface, in: .rect(cornerRadius: Radius.sm))
    }
}
#endif
