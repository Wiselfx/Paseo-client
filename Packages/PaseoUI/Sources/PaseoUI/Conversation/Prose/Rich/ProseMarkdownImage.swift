#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// One image in assistant prose (`![alt](url)`).
///
/// Remote (`http`, `https`, and also `data:`/`blob:` — a markdown image is always an *image*
/// request, whatever the extension says) goes through `RichRemoteImage` and the shared
/// `MediaPipeline`: sized `URLCache`, a `Paseo/…` User-Agent, the incremental size probe,
/// downsampled decode off main, SVG through the snapshot renderer, and an honest failure card.
/// A validated local path → `RichLocalImage`, which reads through the same pipeline (daemon
/// fetch, disk cache) with the same viewer; a rejected destination or a failed/missing read
/// falls back to the chip. UNC hosts and Win32 device namespaces are rejected before any read.
struct ProseMarkdownImage: View {
    let image: MarkdownImage

    var body: some View {
        if isRemote {
            RichRemoteImage(urlString: image.source, alt: image.alt)
        } else if let path = RichLocalSource.validate(image.source) {
            RichLocalImage(path: path, alt: image.alt)
        } else {
            // A UNC host, a Win32 device namespace or a `file:` URI naming another machine is not
            // a file this phone can read: show the same unavailable state as a failed read and
            // never send the daemon request (f4a6d7841c).
            RichPathChip(path: image.source, glyph: "photo")
        }
    }

    /// A markdown image destination is never a file on this phone: `http(s)` is the normal
    /// case, `data:` is inline pixels, `blob:` is a browser handle (it gets an honest card
    /// rather than being mistaken for a workspace path and shown as a path chip).
    private var isRemote: Bool {
        let source = image.source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["http://", "https://", "data:", "blob:"] where source.hasPrefix(scheme) {
            return true
        }
        return false
    }

}
#endif
