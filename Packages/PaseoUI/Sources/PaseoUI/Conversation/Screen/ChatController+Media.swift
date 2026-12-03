#if canImport(UIKit)
import Observation
import PaseoStore
import SwiftUI
import UIKit

extension ChatController {
    // MARK: Markdown and images

    func handleMarkdown(_ action: MarkdownAction) {
        switch action {
        case .openLink(let url):
            // CH29: `[text](/command)` inserts the command instead of opening a URL. Upstream
            // `matchCommandLink` only treats a root-relative link with a loaded name as one.
            if let token = slashCommandToken(for: url) {
                insertSlashCommand(token)
            } else {
                openURLFromEnvironment?(url)
            }
        case .command(let token):
            insertSlashCommand(token)
        case .copyCode(let code):
            Clipboard.copy(code)
            Haptics.light()
            showToast("Code copied")
        case .image(let image):
            // `![alt](url)` inside a sentence renders as one link-styled run (a thumbnail
            // would reflow the line), so tapping it is the only way to see the picture.
            presentInlineImage(image)
        case .previewCode(let language, let content):
            // Preview is explicit and never automatic (G5 §2 C8): closed html/svg fences
            // open the artifact page instead of rendering inline.
            let kind = language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch kind {
            case "svg":
                artifactDocument = ArtifactDocument(kind: .svg(source: content), shareImage: nil)
            case "html":
                artifactDocument = ArtifactDocument(
                    kind: .html(source: content, fileName: nil), shareImage: nil)
            default:
                break
            }
        default:
            break
        }
    }

    /// Opens an inline prose image full screen through the same loader the cards use. A workspace
    /// path is read first (cached, off main); a remote one is the viewer's own job.
    func presentInlineImage(_ image: MarkdownImage) {
        switch ProseImageSource.classify(image.source) {
        case .remote:
            inlineImage = InlineProseImage(markdown: image, uiImage: nil)
        case .rejected:
            // UNC hosts, Win32 device namespaces and remote `file:` URIs are not readable files:
            // reject them before the daemon read (f4a6d7841c). The rejected shapes are pinned in
            // `RichLocalSourceTests`, so no `files.fetch` can be sent for them.
            showToast("Couldn't read that image.")
        case .local(let path):
            // Present at once: the viewer's own loading state covers the read, so a large or
            // slow workspace image no longer keeps the reader waiting with no response. The id
            // is the source, so the cover updates in place when the pixels land.
            inlineImage = InlineProseImage(markdown: image, uiImage: nil)
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let loaded = await self.loadImage(path: path) else {
                    // Clear only if the same image is still open: a dismissal, or a different
                    // image opened meanwhile, must not be closed by this load failing.
                    if self.inlineImage?.id == image.source {
                        self.inlineImage = nil
                        self.showToast("Couldn't read that image.")
                    }
                    return
                }
                if self.inlineImage?.id == image.source {
                    self.inlineImage = InlineProseImage(markdown: image, uiImage: loaded)
                }
            }
        }
    }

    /// Reads an inline image through `WorkspaceFiles.fetch` (never `read`, which writes the Files
    /// page's visible state) and decodes it off main at display resolution. Cached by
    /// `(workspaceId, path, width bucket)`.
    func loadImage(path: String) async -> UIImage? {
        guard let agent = store.agent, let workspaceId = agent.workspaceId,
            let descriptor = session.workspaceDirectory.workspace(id: workspaceId)
        else { return nil }
        // Decode at the width of the window this conversation is in; a different width (a resize,
        // Split View) is a different cache entry, bucketed so a drag does not decode per frame.
        let width = contentWidth > 0 ? contentWidth : Self.fallbackScreenWidth
        let maxPixel = Double(width * displayScale)
        let key = "\(workspaceId)\u{0}\(path)\u{0}\(Int(maxPixel / 256))" as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        let checkout = session.checkout(for: descriptor)
        guard let file = try? await checkout.files.fetch(path, maxBytes: 8 * 1024 * 1024),
            file.kind == .image, file.encoding == .base64, let content = file.content
        else { return nil }
        // Base64 decode and downsample both run off the main actor: an up-to-8 MB payload
        // decoded here would stall the frame the reader is watching (`@concurrent`, not a
        // detached task, so structured cancellation survives).
        let image = await InlineImageDecode.thumbnail(base64: content, maxPixelSize: maxPixel)
        guard let image else { return nil }
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        imageCache.setObject(image, forKey: key, cost: Int(max(pixels, 1) * 4))
        return image
    }
}
#endif
