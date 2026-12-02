#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One web link in a run of prose, for the long-press menu (CH30).
struct MarkdownLinkTarget: Identifiable, Equatable {
    let destination: String
    let label: String

    var id: String { destination }
    var url: URL? { URL(string: destination) }
}

extension MarkdownInline {
    /// A link whose pressed target the text-view menu can serve: an http(s) link or a
    /// `paseo-file:` file link. Presentation links (`claude-markdown://…`) and images do not.
    fileprivate var isMenuLink: Bool {
        switch self {
        case .link(let destination, _):
            guard let url = URL(string: destination) else { return false }
            if url.scheme == FilePathLinks.scheme { return true }
            return url.scheme == "http" || url.scheme == "https"
        case .emphasis(let children), .strong(let children), .strikethrough(let children):
            return children.contains(where: \.isMenuLink)
        default:
            return false
        }
    }
}

extension Array where Element == MarkdownInline {
    /// The run's one web link, but only when the whole run is that link (surrounding whitespace
    /// aside); nil for prose that mixes a link with text or holds several links.
    ///
    /// SwiftUI's `Text` has no per-link gesture, so a part-level `.contextMenu` cannot know which
    /// link was pressed. Attaching it to every link-bearing paragraph would fire on plain prose
    /// and replace the paragraph's text-selection long press (CH49). Restricting it to a run that
    /// is entirely one link keeps both promises: the press is always on the link, and mixed prose
    /// keeps selection.
    var soleLinkTarget: MarkdownLinkTarget? {
        var found: MarkdownLinkTarget?
        for inline in self {
            switch inline {
            case .softBreak, .hardBreak:
                continue
            case .text(let text):
                guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return nil
                }
            case .link(let destination, let children):
                guard found == nil, let url = URL(string: destination),
                    url.scheme == "http" || url.scheme == "https"
                else { return nil }
                found = .init(
                    destination: destination, label: children.map(\.plainText).joined())
            default:
                return nil
            }
        }
        return found
    }

    /// Whether the run holds a link the text-view menu can act on anywhere (nested marks
    /// included), mixed with text or not: a web link or a `paseo-file:` file link (cb5bcb5a60).
    /// The paragraph renderer uses this to pick the `UITextView` path for the runs
    /// `soleLinkTarget` cannot serve (CH30).
    var containsWebLink: Bool {
        contains(where: \.isMenuLink)
    }
}

/// Copies a link's destination the way both link menus do: through the host when there is one,
/// otherwise the pasteboard plus the copy haptic, and always confirmed with the toast.
@MainActor
func copyMarkdownLink(_ destination: String, richActions: RichActions?, toast: ToastCenter?) {
    if let richActions {
        richActions.copyText(destination)
    } else {
        Clipboard.copy(destination)
    }
    toast?.show("Link copied")
}

/// CH30: the long-press menu on a run of prose that is a single web link — Open and Copy Link.
///
/// Upstream opens its link menu from the pressed URL; with a SwiftUI `Text` there is no such
/// callback, so the menu is attached only where the whole text is one link (see
/// `soleLinkTarget`). Images, `paseo-file:` targets and presentation links never get it.
struct MarkdownLinkMenu: ViewModifier {
    let target: MarkdownLinkTarget
    let onOpen: (URL) -> Void

    @Environment(\.richActions) private var richActions
    @Environment(\.toast) private var toast

    func body(content: Content) -> some View {
        content.contextMenu {
            if let url = target.url {
                Button("Open Link", systemImage: "arrow.up.forward.app") { onOpen(url) }
            }
            Button("Copy Link", systemImage: "doc.on.doc") { copy(target.destination) }
        }
    }

    @MainActor private func copy(_ text: String) {
        copyMarkdownLink(text, richActions: richActions, toast: toast)
    }
}

extension View {
    /// Adds the link menu only when the run is a single link and a handler was supplied; a nil
    /// target or handler leaves the paragraph's native selection gesture untouched.
    @ViewBuilder func markdownLinkMenu(
        _ target: MarkdownLinkTarget?, onOpen: ((URL) -> Void)?
    ) -> some View {
        if let target, let onOpen {
            modifier(MarkdownLinkMenu(target: target, onOpen: onOpen))
        } else {
            self
        }
    }
}
#endif
