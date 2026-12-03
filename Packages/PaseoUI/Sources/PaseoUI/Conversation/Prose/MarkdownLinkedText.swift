#if canImport(UIKit)
import SwiftUI
import UIKit

/// One paragraph or heading whose prose mixes a web link with other text: a `UITextView` so the
/// link under a long press can be found (CH30). A SwiftUI `Text` has no per-link gesture, so a
/// part-level menu cannot know which link was pressed; this view lets the system's text-item
/// menu answer that question, and every press that misses a link keeps native selection.
///
/// A run that is one whole link keeps the lighter `Text` + `.contextMenu` path
/// (`MarkdownLinkMenu`); this view is only for the shape that path cannot serve.
struct MarkdownLinkedText: UIViewRepresentable, Equatable {
    let content: [MarkdownInline]
    let theme: ClaudeMarkdownTheme
    /// The run's base face; the theme's body face when nil.
    var font: Font?
    var alignment: MarkdownColumnAlignment = .left
    /// Appearance inputs the text view bakes into its attributed string: resolved `UIFont`s and
    /// static `UIColor`s. They are part of equality so an appearance change rebuilds the string,
    /// while a plain re-render (a streamed token elsewhere) does not.
    var isDark = false
    var typeSize: DynamicTypeSize = .large
    var legibilityWeight: LegibilityWeight?
    let onAction: (MarkdownAction) -> Void
    let onCopy: @MainActor (String) -> Void

    /// Equal inputs skip `updateUIView` (a streamed paragraph rebuilds this every token). The
    /// closures are stable host methods, not part of equality, like `ClaudeMarkdownView` (R-2).
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.content == rhs.content && lhs.theme == rhs.theme && lhs.font == rhs.font
            && lhs.alignment == rhs.alignment && lhs.isDark == rhs.isDark
            && lhs.typeSize == rhs.typeSize && lhs.legibilityWeight == rhs.legibilityWeight
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onAction: onAction, onCopy: onCopy)
    }

    func makeUIView(context: Context) -> UITextView {
        let storage = NSTextStorage()
        let layout = InlineCodeLayoutManager()
        let container = NSTextContainer(size: .zero)
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        let view = UITextView(frame: .zero, textContainer: container)
        view.backgroundColor = .clear
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "markdown.linkedText"
        view.linkTextAttributes = [
            .foregroundColor: UIColor(theme.link),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.onAction = onAction
        context.coordinator.onCopy = onCopy
        context.coordinator.richActions = context.environment.richActions
        context.coordinator.toast = context.environment.toast
        let value = attributed(content, context: context)
        // Avoid replacing the storage during a selection or an unrelated parent rerender.
        if !view.attributedText.isEqual(to: value) { view.attributedText = value }
        view.linkTextAttributes = [
            .foregroundColor: UIColor(theme.link),
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else {
            let rect = uiView.attributedText.boundingRect(
                with: CGSize(width: 100_000, height: 100_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            return CGSize(width: ceil(rect.width), height: ceil(rect.height))
        }
        return CGSize(
            width: width,
            height: ceil(
                uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
    }

    private var textAlignment: NSTextAlignment {
        switch alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
    }

    private func attributed(
        _ children: [MarkdownInline], context: Context, bold: Bool = false, italic: Bool = false,
        strike: Bool = false
    ) -> NSAttributedString {
        let result = NSMutableAttributedString(string: "")
        for child in children {
            let run: NSMutableAttributedString
            switch child {
            case .strong(let nested):
                run = NSMutableAttributedString(
                    attributedString: attributed(
                        nested, context: context, bold: true, italic: italic, strike: strike))
            case .emphasis(let nested):
                run = NSMutableAttributedString(
                    attributedString: attributed(
                        nested, context: context, bold: bold, italic: true, strike: strike))
            case .strikethrough(let nested):
                run = NSMutableAttributedString(
                    attributedString: attributed(
                        nested, context: context, bold: bold, italic: italic, strike: true))
            case .link(let destination, let nested):
                run = NSMutableAttributedString(
                    attributedString: attributed(
                        nested, context: context, bold: bold, italic: italic, strike: strike))
                if let url = URL(string: destination) {
                    run.addAttribute(.link, value: url, range: NSRange(location: 0, length: run.length))
                }
            default:
                let runFont = proseFace(
                    for: child, font: font ?? theme.bodyFont, bold: bold, italic: italic)
                var attributes: [NSAttributedString.Key: Any] = [
                    .foregroundColor: UIColor(theme.foreground)
                ]
                if case .code = child {
                    attributes[.foregroundColor] = UIColor(theme.inlineCodeForeground)
                    attributes[.inlineCodeFill] = UIColor(theme.inlineCodeBackground)
                }
                attributes[.font] = runFont.resolve(in: context.environment.fontResolutionContext)
                    .ctFont as UIFont
                if strike { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                var text = child.plainText
                if case .image(let image) = child {
                    text = "▧ " + (image.alt.isEmpty ? "Image" : image.alt)
                    attributes[.link] = MarkdownAction.image(image).presentationURL
                    attributes[.foregroundColor] = UIColor(theme.link)
                }
                if case .unsupported(let kind, let source) = child {
                    attributes[.link] = MarkdownAction.unsupported(kind: kind, source: source)
                        .presentationURL
                }
                run = NSMutableAttributedString(string: text, attributes: attributes)
            }
            result.append(run)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = theme.lineSpacing
        paragraph.alignment = textAlignment
        result.addAttribute(
            .paragraphStyle, value: paragraph, range: NSRange(location: 0, length: result.length))
        return result
    }

    /// The same face `MarkdownInlineText` draws: the run's base for plain text, the code face for
    /// a code span, and a real strong/emphasis face when the mark asks for one (J1 §1).
    private func proseFace(
        for child: MarkdownInline, font: Font, bold: Bool, italic: Bool
    ) -> Font {
        if case .code = child { return theme.codeFont }
        if bold || italic { return theme.face(for: font, strong: bold, emphasis: italic) }
        return font
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var onAction: (MarkdownAction) -> Void
        var onCopy: @MainActor (String) -> Void
        var richActions: RichActions?
        var toast: ToastCenter?

        init(
            onAction: @escaping (MarkdownAction) -> Void,
            onCopy: @escaping @MainActor (String) -> Void
        ) {
            self.onAction = onAction
            self.onCopy = onCopy
        }

        /// A tap on a link goes through the host's action, exactly like the SwiftUI `Text` path.
        func textView(
            _ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction
        ) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            return UIAction { [weak self] _ in
                self?.onAction(MarkdownAction.decodePresentationURL(url) ?? .openLink(url))
            }
        }

        /// CH30: the long-press menu on the link the press landed on. The system hands us the
        /// text item under the press, so mixed prose gets the menu the whole-run case already
        /// had. A press that misses a link returns the default menu, keeping text selection.
        func textView(
            _ textView: UITextView, menuConfigurationFor textItem: UITextItem,
            defaultMenu: UIMenu
        ) -> UITextItem.MenuConfiguration? {
            guard case .link(let url) = textItem.content else {
                return UITextItem.MenuConfiguration(menu: defaultMenu)
            }
            // A `paseo-file:` link offers the Files actions instead of Open/Copy Link
            // (cb5bcb5a60); the link's own path comes from the URL, its display path from the
            // conversation (absolute workspace paths become relative, `@` is dropped).
            if let target = FilePathLinks.target(from: url) {
                let displayPath = richActions?.fileLinkDisplayPath(target.path) ?? target.path
                return UITextItem.MenuConfiguration(
                    menu: FileLinkMenuModel(target: target, displayPath: displayPath)
                        .menu(richActions: richActions, toast: toast))
            }
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                return nil
            }
            let open = UIAction(
                title: String(localized: "Open Link", bundle: #bundle),
                image: UIImage(systemName: "arrow.up.forward.app")
            ) { [weak self] _ in
                self?.onAction(.openLink(url))
            }
            let copy = UIAction(
                title: String(localized: "Copy Link", bundle: #bundle),
                image: UIImage(systemName: "doc.on.doc")
            ) { [weak self] _ in
                self?.onCopy(url.absoluteString)
            }
            return UITextItem.MenuConfiguration(menu: UIMenu(children: [open, copy]))
        }
    }
}

extension NSAttributedString.Key {
    fileprivate static let inlineCodeFill = Self("ClaudeUI.InlineCodeFill")
}

/// Draws the inline-code pill behind the glyphs while `UITextView` keeps native selection. No
/// padding characters are inserted, so copying preserves the parsed source text.
private final class InlineCodeLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        guard let storage = textStorage else {
            return super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.inlineCodeFill, in: characters) { value, range, _ in
            guard let color = value as? UIColor else { return }
            let glyphs = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            self.enumerateLineFragments(forGlyphRange: glyphs) { _, _, container, lineRange, _ in
                let visible = NSIntersectionRange(glyphs, lineRange)
                guard visible.length > 0 else { return }
                var rect = self.boundingRect(forGlyphRange: visible, in: container).offsetBy(
                    dx: origin.x, dy: origin.y)
                rect = rect.insetBy(dx: -1, dy: -1)
                // Keep rounded corners visible when code starts or ends at a wrapped line edge.
                let left = max(origin.x, rect.minX)
                let right = min(origin.x + container.size.width, rect.maxX)
                rect.origin.x = left
                rect.size.width = max(0, right - left)
                color.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: Radius.xs).fill()
            }
        }
        // UIKit's own backgrounds and selection remain above the decorative code pill.
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
    }
}
#endif
