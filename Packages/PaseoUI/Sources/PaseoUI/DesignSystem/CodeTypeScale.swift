#if canImport(UIKit)
import SwiftUI
import Synchronization
import UIKit

struct CodeTypeScale: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.codeSizeStep) private var codeSizeStep
    /// Code font is a static face chosen at build time, not an environment value: rebuild code
    /// containers when the family changes so they ask `ProseFonts` for the new face. Equal-value
    /// writes do not change the id.
    @AppStorage(ClaudeCodeFont.storageKey) private var codeFontFamily = ""

    func body(content: Content) -> some View {
        content
            .dynamicTypeSize(dynamicTypeSize.shifted(by: codeSizeStep))
            .id(codeFontFamily)
    }
}
#endif
