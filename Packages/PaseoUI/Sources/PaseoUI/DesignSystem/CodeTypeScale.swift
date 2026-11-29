#if canImport(UIKit)
import SwiftUI
import Synchronization
import UIKit

struct CodeTypeScale: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.codeSizeStep) private var codeSizeStep

    func body(content: Content) -> some View {
        // The code family is not rewritten as an `.id` here: changing a view's id does not re-run
        // the parent body that resolved the font, and it resets expanded/copied code state. Views
        // that draw code read the family through `ProseFonts`, so `AppearanceSettingsStore`
        // invalidates them directly; the parse-cache consumers key on the family instead.
        content.dynamicTypeSize(dynamicTypeSize.shifted(by: codeSizeStep))
    }
}
#endif
