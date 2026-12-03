#if canImport(UIKit)
    import PaseoStore
    import SwiftUI
    /// A markdown document. Each block is a named view (`MarkdownBlockView`); the code blocks and
    /// tables own their state (expand sheets, measured widths), so a change inside one never
    /// re-renders the whole document.
    public struct ClaudeMarkdownView: View, Equatable {
        /// R-2 (W1): equal inputs skip `body`. A streamed message is many of these in one stack, and
        /// every token re-ran every one of them (closures in the initialiser are never equal, so
        /// SwiftUI could not skip them): the settled pieces now draw once. The closures are not
        /// part of equality on purpose; they are stable objects' methods (`ChatActions`).
        nonisolated public static func == (lhs: ClaudeMarkdownView, rhs: ClaudeMarkdownView) -> Bool {
            // Statements, not one `&&` chain: `theme` is main-actor isolated and an autoclosure is not.
            guard lhs.isStreaming == rhs.isStreaming else { return false }
            guard lhs.theme == rhs.theme else { return false }
            guard lhs.document.source == rhs.document.source else { return false }
            return lhs.document.blocks == rhs.document.blocks
        }

        public let document: MarkdownDocumentModel
        public let theme: ClaudeMarkdownTheme
        private let codeContent: ((String?, String) -> AttributedString)?
        private let onAction: (MarkdownAction) -> Void
        /// True while the producing turn runs: code blocks wait for their fence to close before
        /// they ask the highlighter (R9 §1).
        private let isStreaming: Bool
        private let imageContent: ((MarkdownImage) -> AnyView)?
        private let unsupportedContent: ((MarkdownUnsupportedKind, String) -> AnyView)?
        public init(
            document: MarkdownDocumentModel, theme: ClaudeMarkdownTheme = .init(),
            imageContent: ((MarkdownImage) -> AnyView)? = nil,
            codeContent: ((String?, String) -> AttributedString)? = nil,
            unsupportedContent: ((MarkdownUnsupportedKind, String) -> AnyView)? = nil,
            isStreaming: Bool = false,
            onAction: @escaping (MarkdownAction) -> Void = { _ in }
        ) {
            self.document = document
            self.theme = theme
            self.imageContent = imageContent
            self.codeContent = codeContent
            self.unsupportedContent = unsupportedContent
            self.isStreaming = isStreaming
            self.onAction = onAction
        }
        public init(
            _ source: String, theme: ClaudeMarkdownTheme = .init(), isStreaming: Bool = false,
            onAction: @escaping (MarkdownAction) -> Void = { _ in }
        ) {
            self.init(
                document: .init(source: source), theme: theme, isStreaming: isStreaming,
                onAction: onAction)
        }
        /// Whether a rendered interaction reaches the host. A link whose destination is still
        /// streaming is styled but inert until its destination closes.
        nonisolated static func forwards(_ action: MarkdownAction) -> Bool {
            if case .openLink(let url) = action,
                url.scheme?.lowercased() == StreamingMarkdownStabilizer.pendingLinkScheme
            {
                return false
            }
            return true
        }

        public var body: some View {
            let _ = PaseoPerf.body("Markdown")
            // A link whose destination is still streaming is styled by the stabilizer but must
            // not open anything until its destination closes (upstream `PENDING_MARKDOWN_LINK`).
            let forward: (MarkdownAction) -> Void = { action in
                guard Self.forwards(action) else { return }
                onAction(action)
            }
            MarkdownBlockList(
                blocks: document.blocks, path: "",
                context: MarkdownRenderContext(
                    theme: theme, isStreaming: isStreaming, onAction: forward,
                    imageContent: imageContent, codeContent: codeContent,
                    unsupportedContent: unsupportedContent, tableVersions: document.tableVersions)
            )
            .foregroundStyle(theme.foreground)
            .environment(
                \.openURL,
                OpenURLAction { url in
                    if let local = MarkdownAction.decodePresentationURL(url) {
                        forward(local)
                    } else {
                        forward(.openLink(url))
                    }
                    return .handled
                })
        }
    }
#endif
