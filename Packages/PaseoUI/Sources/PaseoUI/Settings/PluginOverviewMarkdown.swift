#if canImport(UIKit)
import SwiftUI

/// Author-controlled Markdown that comes from outside the host: a plugin directory README or the
/// changelog. Only absolute `https://` links open and only `https://` images load. Everything
/// else is ignored rather than handed to the system opener, so a README cannot start another app
/// or a non-web scheme, and it never reads a file from the host (f4a6d7841c). Forge shorthand is
/// off because the document is parsed with the default inline context (no references).
struct PluginOverviewMarkdown: View {
    let source: String
    var theme: ClaudeMarkdownTheme = .init()

    @Environment(\.openURL) private var openURL
    @Environment(\.toast) private var toast

    /// An absolute https URL with a host, or nil. Port, path, query and fragment are allowed;
    /// `http`, `mailto`, `tel`, `javascript`, custom app schemes and relative links are not.
    static func httpsURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
            url.scheme?.lowercased() == "https",
            let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }

    var body: some View {
        ClaudeMarkdownView(
            document: .cached(source), theme: theme,
            imageContent: { image in
                if let url = Self.httpsURL(image.source) {
                    AnyView(RichRemoteImage(urlString: url.absoluteString, alt: image.alt))
                } else {
                    // No local or host image is read; its alt text stands in.
                    AnyView(
                        Text(image.alt)
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk))
                }
            },
            onAction: { action in
                switch action {
                case .openLink(let url):
                    guard Self.httpsURL(url.absoluteString) != nil else { return }
                    openURL(url)
                case .copyCode(let content):
                    Clipboard.copy(content, toast: toast)
                default:
                    break
                }
            })
    }
}
#endif
