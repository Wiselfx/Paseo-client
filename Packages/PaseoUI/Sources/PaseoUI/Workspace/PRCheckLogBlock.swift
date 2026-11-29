#if canImport(UIKit)
import SwiftUI

/// A horizontally scrollable monospaced block; logs keep their lines and can be selected.
struct PRCheckLogBlock: View {
    let text: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(text)
                .font(.paseo(.codeSmall))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: false)
                .padding(Space.sm)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.codeSurface, in: .rect(cornerRadius: Radius.sm))
    }
}
#endif
