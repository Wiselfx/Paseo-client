#if canImport(UIKit)
import LinkPresentation
import MapKit
import PaseoStore
import SwiftUI
import UIKit
import WebKit

/// A closed ` ```mermaid ` fence (C9): the diagram rendered once, offscreen, into a cached
/// image; the transcript shows only the image, never a live web view per diagram (§1.6.1).
/// A streaming fence never reaches this card — the detector keeps it a code block.
///
/// Box: the cached true ratio, else 4:3 until the render lands (one animated settle, then
/// never again for that source). Failures keep the box and show the source as code plus
/// the renderer's error. A source the policy refuses (RC11) is shown as code from the
/// start, with no render attempt. Tap opens the live vector diagram on the artifact page.
struct MermaidCard: View {
    let code: String
    /// RC11: the source policy refuses diagrams that could fetch a resource while
    /// rendering. The card shows the source as code and never starts a render.
    private let unsafeSource: Bool
    /// Content identity: a stable digest, so the persisted aspect table matches after a relaunch.
    private let shapeKey: String
    /// The artifact page's id, computed once so both sides of the zoom transition agree.
    private let viewerSourceID: String

    init(code: String) {
        self.code = code
        unsafeSource = MermaidSourcePolicy.isUnsafe(code)
        shapeKey = "mermaid:\(RichDigest.hexadecimal(code))"
        viewerSourceID = "mermaid:\(code.hashValue)"
    }

    /// The render this card made. A reused cell reads the shared cache through `image` before
    /// its render task runs, so a diagram seen before draws at its true size in the first pass.
    @State private var renderedImage: UIImage?
    @State private var renderedAspect: CGFloat?
    @State private var svg: String?
    /// The renderer's message for a refused source. `.unavailable` is not a message: the card's
    /// title already says it (J1 §2 — never print the same sentence twice).
    @State private var errorMessage: String?
    @State private var showSource = false
    /// The card's measured width. Until its first layout the card reads the prose column's width
    /// (it spans the column), so a reused cell sizes it right in its first pass instead of
    /// settling a frame later, which moved the text below while the transcript scrolled.
    @State private var measuredWidth: CGFloat = 0
    @Environment(\.richProseWidth) private var proseWidth
    private var width: CGFloat { measuredWidth > 1 ? measuredWidth : proseWidth }
    @Environment(\.artifactZoomNamespace) private var artifactZoom
    @Environment(\.richActions) private var richActions
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.richViewportHeight) private var viewportHeight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var dark: Bool { colorScheme == .dark }

    /// The vector for the live view, keyed independently of layout width: one vector
    /// per source and scheme, whatever the card width.
    private var svgKey: String { shapeKey + "|" + (dark ? "d" : "l") }

    private var renderKey: String? {
        guard width > 1 else { return nil }
        return "\(shapeKey)|\(Int(width.rounded()))|\(dark ? "d" : "l")"
    }

    private var image: UIImage? {
        renderedImage ?? renderKey.flatMap { RichSnapshotCache.image(for: $0) }
    }

    private var aspectRatio: CGFloat? {
        renderedAspect ?? MediaMetadataCache.aspectRatio(for: shapeKey)
    }

    /// The ratio the box reserves: the diagram's own when known, else the 4:3 guess. The
    /// render's arrival fades the picture in and snaps the ratio, like the image cards.
    private var reservedAspect: CGFloat { aspectRatio ?? 4.0 / 3.0 }

    private var heightCap: CGFloat { viewportHeight * 0.6 }

    /// The failure title, and the sentinel a `.unavailable` render stores in `errorMessage`: the
    /// renderer has no message of its own there, and printing this one twice is the J1 §2 bug.
    static let unavailable = "Couldn't render diagram"

    private var viewerDocument: ArtifactDocument {
        ArtifactDocument(
            kind: .mermaid(source: code, svg: svg, snapshot: image),
            shareImage: image)
    }

    var body: some View {
        PaseoCard(content:
            VStack(alignment: .leading, spacing: 10) {
                if unsafeSource {
                    RichSourcePanel(code: code, role: .codeSmall)
                } else {
                    RichCardSourceHeader(title: "Diagram", showSource: $showSource, hideLabel: "View diagram")
                    if showSource {
                        RichSourcePanel(code: code, role: .codeSmall)
                    } else if let errorMessage, errorMessage == Self.unavailable {
                        unavailableStage
                    } else if let errorMessage {
                        errorStage(message: errorMessage)
                    } else {
                        diagram
                    }
                }
            })
        .background { widthReader }
        // The disclosure is the person's toggle, never the render landing: an async arrival
        // animated here would run on a second clock behind a row already placed.
        .animation(Motion.disclosure.resolved(reduceMotion: reduceMotion), value: showSource)
        .task(id: renderKey) { await render() }
    }

    @ViewBuilder private var diagram: some View {
        if let image {
            Button(action: openViewer) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: heightCap)
                    .contentShape(.rect)
            }
            .buttonStyle(PaseoCardButtonStyle(reduceMotion: reduceMotion))
            .modifier(ArtifactZoomSource(id: viewerSourceID, namespace: artifactZoom))
            .accessibilityLabel("Diagram")
            .accessibilityHint("Opens the diagram full screen")
            .transition(.opacity)
            .paseoCardMenu(
                copyTitle: "Copy source",
                copyText: code,
                viewSourceTitle: "View source",
                onViewSource: { showSource.toggle() })
        } else {
            Rectangle()
                .fill(Palette.codeSurface)
                .frame(maxWidth: .infinity)
                .frame(height: placeholderHeight)
                .overlay { ProgressView().controlSize(.small).tint(Palette.secondaryInk) }
                .accessibilityLabel("Loading diagram")
        }
    }

    /// The size the drawing will take, from its own ratio, so the card does not jump when
    /// the snapshot arrives. Before the first layout the width is unknown and the render
    /// has not started: the placeholder stays tiny for that one frame.
    private var placeholderHeight: CGFloat {
        guard width > 1 else { return min(Metrics.placeholderCompactHeight, heightCap) }
        return min(width / reservedAspect, heightCap)
    }

    /// The card's inner width, for rendering at the real size instead of a guess.
    private var widthReader: some View {
        // `onGeometryChange` on the clear background instead of a `GeometryReader` per card (W1): same
        // size, delivered at once and on change, written only when it differs.
        Color.clear
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
                if measuredWidth != newWidth { measuredWidth = newWidth }
            }
    }

    /// A refused source shows the source as code, plus the renderer's message as a footer. An
    /// unavailable renderer has no message to add: the title is the whole failure (J1 §2).
    private func errorStage(message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Couldn't render diagram")
                .font(.paseo(.caption, weight: .medium))
                .foregroundStyle(Palette.failureInk)
            RichSourcePanel(code: code, role: .codeSmall)
            // V2.4 — the renderer's own message, already reduced to one line: never a bare
            // "A JavaScript exception occurred".
            Text(message)
                .font(.paseo(.codeCaption))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Diagram could not be rendered. \(message)")
    }

    private var unavailableStage: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Couldn't render diagram")
                .font(.paseo(.caption, weight: .medium))
                .foregroundStyle(Palette.failureInk)
            RichSourcePanel(code: code, role: .codeSmall)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Diagram could not be rendered.")
    }

    private func openViewer() {
        if let richActions {
            richActions.openArtifact(viewerDocument)
        }
    }

    /// One render per (content, width, scheme); hits draw from cache with no fade.
    @MainActor
    private func render() async {
        guard !unsafeSource else { return }
        guard let key = renderKey else { return }
        if let cached = RichSnapshotCache.image(for: key) {
            renderedImage = cached
            svg = MermaidSVGCache.string(for: svgKey)
            return
        }
        let outcome = await RichSnapshotQueue.shared.mermaid(
            source: code, dark: dark, slotWidth: width)
        guard !Task.isCancelled else { return }
        switch outcome {
        case .diagram(let rendered, let aspect, let renderedSVG):
            RichSnapshotCache.store(rendered, for: key)
            MermaidSVGCache.store(renderedSVG, for: svgKey)
            MediaMetadataCache.remember(aspect, for: shapeKey)
            // The ratio snaps; only the picture fades in over the reserved box.
            renderedAspect = aspect
            svg = renderedSVG
            withAnimation(Motion.fade.resolved(reduceMotion: reduceMotion)) {
                renderedImage = rendered
            }
        case .error(let message):
            errorMessage = message
        case .rejected:
            // The card does not ask for an unsafe source; the body already shows the code.
            break
        case .unavailable:
            // The title alone: the source, then no second copy of the same sentence.
            errorMessage = Self.unavailable
        }
    }
}
#endif
