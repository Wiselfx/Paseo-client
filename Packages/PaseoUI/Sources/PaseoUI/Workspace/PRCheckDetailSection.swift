#if canImport(UIKit)
import SwiftUI

/// A titled block inside the check-details sheet: the muted caption, then its content.
struct PRCheckDetailSection<Content: View>: View {
    private let title: String
    private let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text(title)
                .font(.paseo(.caption, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
            content
        }
    }
}
#endif
