#if canImport(UIKit)
import SwiftUI

/// The overview's place while a listing's README loads (d131b54230). Document-proportioned line
/// bars reserve roughly the height of a typical README, so the Details section below does not
/// jump when the text arrives. The loaded overview keeps the same minimum height, so a short
/// README fills the slot instead of pulling Details up.
struct PluginOverviewSkeleton: View {
    static let minimumHeight: CGFloat = 200

    private let lineHeight: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width - Space.lg * 2, 0)
            VStack(alignment: .leading, spacing: Space.md) {
                bar(width * 0.42, 22)
                lines(width, [1, 1, 0.74])
                bar(width * 0.30, 16)
                lines(width, [1, 0.88, 0.56])
                bar(width * 0.30, 16)
                lines(width, [1, 0.74])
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
        VStack(alignment: .leading, spacing: Space.sm) {
            ForEach(fractions.indices, id: \.self) { index in
                bar(width * fractions[index], lineHeight)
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
