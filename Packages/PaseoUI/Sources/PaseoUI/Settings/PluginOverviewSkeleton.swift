#if canImport(UIKit)
import SwiftUI

/// The overview's place while a listing's README loads (d131b54230). The overview is the page's
/// last section, below Details, because a README can be many screens tall and no fixed placeholder
/// can match it; nothing below it can move when it arrives. The document-proportioned bars make
/// the wait legible, and `minimumHeight` keeps a short README from shrinking the page's bottom
/// (which would move a reader who is already scrolled to the end).
struct PluginOverviewSkeleton: View {
    static let minimumHeight: CGFloat = 200

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width - Space.lg * 2, 0)
            // Heading, two paragraphs and two subheadings: a README's usual shape, sized to
            // fit the reserved slot without drawing past it.
            VStack(alignment: .leading, spacing: Space.sm) {
                bar(width * 0.42, Space.xl)
                lines(width, [1, 0.74])
                bar(width * 0.30, Space.lg)
                lines(width, [1, 0.88])
                bar(width * 0.30, Space.lg)
                lines(width, [1, 0.56])
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(height: Self.minimumHeight)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private func lines(_ width: CGFloat, _ fractions: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            ForEach(fractions.indices, id: \.self) { index in
                bar(width * fractions[index], Space.md)
            }
        }
    }

    private func bar(_ width: CGFloat, _ height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: Radius.xs)
            .fill(Palette.chip)
            .frame(width: max(width, 0), height: height)
    }
}
#endif
