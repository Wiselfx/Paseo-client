#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// A live sample of the chosen syntax theme under the chooser, drawn on the app's own code
/// canvas (the frame follows the app theme, only the tokens come from the syntax theme — the
/// same split upstream makes). The highlight arrives from the shared actor after first paint,
/// so opening Settings never waits on JavaScriptCore.
struct SyntaxThemePreview: View {
    let theme: ClaudeSyntaxTheme

    @Environment(\.colorScheme) private var colorScheme
    @State private var highlighted: AttributedString?

    private static let sample = """
        // Swift
        func greet(_ name: String) -> String {
            let greeting = "Hello, \\(name)!"
            return greeting
        }
        """

    private var engine: ClaudeCodeSyntaxTheme {
        theme.resolved(dark: colorScheme == .dark)
    }

    var body: some View {
        Text(highlighted ?? AttributedString(Self.sample))
            .font(.paseo(.code))
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.md)
            .background(Palette.codeSurface, in: .rect(cornerRadius: Radius.md))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(Palette.cardBorder, lineWidth: 0.5)
            }
            .codeTypeScale()
            .task(id: "\(engine.rawValue)/\(colorScheme == .dark)") {
                let result = await CodeHighlighter.shared.highlight(
                    Self.sample, language: "swift", theme: engine)
                // A fast theme change cancels the older task; the actor may still finish it, so
                // never let a stale highlight replace the current one.
                if !Task.isCancelled, highlighted != result { highlighted = result }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Syntax highlight preview")
    }
}
#endif
