#if canImport(UIKit)
import SwiftUI

/// One tile of the appearance ladder: a sketch of the app (a sidebar, a title and two lines of
/// text, an accent bubble) drawn from the theme's own colours, as upstream's `ThemePreview`
/// does. The picker clips and sizes it; System is drawn as a light half beside a dark half.
struct AppearanceSwatch: View {
    let choice: ClaudeAppearance

    var body: some View {
        switch choice {
        case .system:
            HStack(spacing: 0) {
                miniature(AppearanceSwatchSpec.light)
                miniature(AppearanceSwatchSpec.dark)
            }
        default:
            miniature(AppearanceSwatchSpec.spec(for: choice))
        }
    }

    private func miniature(_ spec: AppearanceSwatchSpec) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    line(spec.muted, width: width * 0.16)
                    line(spec.muted, width: width * 0.11)
                    line(spec.muted, width: width * 0.14)
                    Spacer(minLength: 0)
                }
                .padding(5)
                .frame(width: width * 0.34)
                .background(spec.sidebar)

                VStack(alignment: .leading, spacing: 4) {
                    Capsule()
                        .fill(spec.ink)
                        .frame(width: width * 0.24, height: 4)
                    line(spec.muted, width: width * 0.30)
                    line(spec.muted, width: width * 0.20)
                    Spacer(minLength: 0)
                    Capsule()
                        .fill(spec.accent)
                        .frame(width: width * 0.20, height: 7)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(5)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(spec.background)
            }
        }
    }

    private func line(_ colour: Color, width: CGFloat) -> some View {
        Capsule().fill(colour.opacity(0.6)).frame(width: max(width, 2), height: 3)
    }
}
#endif
