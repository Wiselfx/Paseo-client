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
        if let richActions {
            richActions.copyText(text)
        } else {
            Clipboard.copy(text)
        }
        toast?.show("Link copied")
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
