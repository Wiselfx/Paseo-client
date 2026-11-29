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
    /// The web links in reading order, one per destination. Images, `paseo-file:` targets and
    /// the renderer's own presentation links are left out: this is the open/copy-link menu.
    var linkMenuTargets: [MarkdownLinkTarget] {
        var targets: [MarkdownLinkTarget] = []
        var seen: Set<String> = []
        func visit(_ inlines: [MarkdownInline]) {
            for inline in inlines {
                switch inline {
                case .link(let destination, let children):
                    guard let url = URL(string: destination),
                        url.scheme == "http" || url.scheme == "https",
                        seen.insert(destination).inserted
                    else { continue }
                    targets.append(
                        .init(
                            destination: destination,
                            label: children.map(\.plainText).joined()))
                case .emphasis(let children), .strong(let children), .strikethrough(let children):
                    visit(children)
                default:
                    break
                }
            }
        }
        visit(self)
        return targets
    }
}

/// CH30: the long-press menu on a run of prose that carries links — Open and Copy Link.
///
/// Upstream opens one menu per rendered part, anchored at the pressed link; SwiftUI's `Text`
/// has no per-link gesture, so the same part-level menu lists the run's links (a single link
/// gets the two items directly, several get one submenu each).
struct MarkdownLinkMenu: ViewModifier {
    let targets: [MarkdownLinkTarget]
    let onOpen: (URL) -> Void

    @Environment(\.richActions) private var richActions
    @Environment(\.toast) private var toast

    func body(content: Content) -> some View {
        Group {
            if targets.isEmpty {
                content
            } else {
                content.contextMenu { menu }
            }
        }
    }

    @ViewBuilder private var menu: some View {
        if targets.count == 1, let target = targets.first {
            items(for: target)
        } else {
            ForEach(targets) { target in
                Menu(target.label.isEmpty ? target.destination : target.label) {
                    items(for: target)
                }
            }
        }
    }

    @ViewBuilder private func items(for target: MarkdownLinkTarget) -> some View {
        if let url = target.url {
            Button("Open Link", systemImage: "arrow.up.forward.app") { onOpen(url) }
        }
        Button("Copy Link", systemImage: "doc.on.doc") { copy(target.destination) }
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
    func markdownLinkMenu(_ targets: [MarkdownLinkTarget], onOpen: @escaping (URL) -> Void)
        -> some View
    {
        modifier(MarkdownLinkMenu(targets: targets, onOpen: onOpen))
    }
}
#endif
