#if canImport(UIKit)
import PaseoStore
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import UIKit

// MARK: - RichFileCard (G10 C10)

// NOTE: RemoteImagePipeline/G10: a standalone path line is a file card; a path inside
// a sentence stays a chip (`RichPathChip`). Nothing downloads until tapped — except a
// PDF thumbnail under 5 MB. Text, code and image files open in the workspace viewer
// (the existing path); everything else downloads (64 MB cap) into the cache and opens
// in Quick Look.

/// One standalone file path: icon or PDF thumbnail, name, parent directory and size,
/// chevron. The box is reserved from the first layout; only the thumbnail fades in.
struct RichFileCard: View {
    let path: String

    @Environment(\.richActions) private var richActions
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The parent listing's entry, for the lazy size. Nil until the listing answers.
    @State private var fileSize: Int64?
    @State private var listedDirectories = false
    /// The first PDF page, decoded off main. Nil until the ≤ 5 MB fetch lands.
    @State private var pdfThumbnail: UIImage?
    @State private var downloading = false
    @State private var downloadedURL: URL?
    @State private var showQuickLook = false
    @State private var showShare = false
    @State private var overLimit = false
    @State private var loadFailed = false
    /// Bumped when a tap starts a download: the light haptic, once per tap.
    @State private var downloadTap = 0

    private var fileExtension: String {
        (path as NSString).pathExtension.lowercased()
    }

    private var fileName: String {
        (path as NSString).lastPathComponent
    }

    /// The parent directory, middle-truncated; the card never shows a full cwd.
    private var parentDirectory: String {
        let parent = (path as NSString).deletingLastPathComponent
        if parent.isEmpty || parent == "." { return "~" }
        if parent.count <= 28 { return parent }
        return "…" + parent.suffix(27)
    }

    private var isPDF: Bool { fileExtension == "pdf" }

    /// The size reads the directory cache on the first pass: a remount shows the
    /// size on frame one instead of flashing the bare row until the listing lands.
    private var resolvedSize: Int64? {
        if let fileSize { return fileSize }
        guard let workspaceID = richActions?.daemonWorkspaceID,
            let cached = DaemonDirectoryCache.shared.cached(
                workspaceID: workspaceID, dir: rawParentDirectory),
            let entry = cached.first(where: { entry in
                (entry.path as NSString).lastPathComponent == fileName
            })
        else { return nil }
        return Int64(entry.size)
    }

    private var metaText: String? {
        guard let size = resolvedSize else { return parentDirectory }
        return "\(parentDirectory) · \(size.formatted(.byteCount(style: .file)))"
    }

    /// The raw parent path for the daemon listing (never the truncated display form).
    private var rawParentDirectory: String {
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    private var ref: DaemonFileRef? {
        guard let workspaceID = richActions?.daemonWorkspaceID else { return nil }
        return DaemonFileRef(workspaceID: workspaceID, path: path, revision: nil)
    }

    /// Text, code and images open in the workspace file viewer (the existing path).
    private var opensInWorkspaceViewer: Bool {
        if isPDF { return false }
        if let type = UTType(filenameExtension: fileExtension) {
            if type.conforms(to: .text) || type.conforms(to: .sourceCode) { return true }
            if type.conforms(to: .image) { return true }
        }
        return Self.textLikeExtensions.contains(fileExtension)
    }

    private static let textLikeExtensions: Set<String> = [
        "txt", "md", "markdown", "mdown", "mkdn", "json", "yaml", "yml", "toml", "xml",
        "csv", "tsv", "log", "diff", "patch",
    ]

    /// SF Symbols by type family (flagged for the gate: names, not behavior).
    private var glyph: String {
        switch fileExtension {
        case "pdf": "doc.richtext"
        case "csv", "tsv": "tablecells"
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar": "archivebox"
        case "mp3", "m4a", "wav", "aac", "caf", "aiff", "flac", "opus": "waveform"
        case "mp4", "mov", "m4v", "webm": "film"
        case "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "tiff", "bmp": "photo"
        case "doc", "docx", "pages", "rtf", "odt": "doc.richtext"
        case "xls", "xlsx", "numbers", "ods": "tablecells"
        case "key", "ppt", "pptx", "odp": "rectangle.on.rectangle"
        default: "doc"
        }
    }

    var body: some View {
        // Read once: until the size lands each read searches the cached directory listing.
        let meta = metaText
        Group {
            if loadFailed || overLimit {
                // A failed or refused download says so, in the image cards' failure
                // wording, and offers Try again where trying again can help.
                PaseoCard(content:
                    RichFileFailureRow(
                        fileName: fileName, overLimit: overLimit, onRetry: open))
            } else {
                Button(action: open) {
                    PaseoCard(content:
                        RichFileRow(
                            fileName: fileName, meta: meta, glyph: glyph,
                            thumbnail: pdfThumbnail, downloading: downloading))
                }
                .buttonStyle(PaseoCardButtonStyle(reduceMotion: reduceMotion))
                .paseoCardAccessibility(
                    kind: "File", title: fileName, meta: meta, isButton: true)
            }
        }
        .paseoCardMenu(
            openTitle: opensInWorkspaceViewer ? "Open" : nil,
            onOpen: opensInWorkspaceViewer ? { open() } : nil,
            onShare: shareTarget != nil ? { showShare = true } : nil,
            copyTitle: "Copy path",
            copyText: path,
            filePath: path)
        .paseoFeedback(.light, trigger: downloadTap)
        // A user-initiated download that failed (or was refused as too large) says so once,
        // on the transition into failure; background failures never buzz.
        .paseoFeedback(.failure, trigger: loadFailed || overLimit) { _, failed in failed }
        .task(id: path) { await loadMetadata() }
        .fullScreenCover(isPresented: $showQuickLook) {
            if let downloadedURL {
                QuickLookPreview(url: downloadedURL)
                    .ignoresSafeArea()
            }
        }
        .sheet(isPresented: $showShare) {
            if let shareTarget {
                ActivityView(fileURL: shareTarget, fileName: fileName)
            }
        }
    }

    // MARK: Lazy size and PDF thumbnail

    /// The parent listing answers the size without reading the file; a PDF at or
    /// under 5 MB is worth one bounded fetch for its thumbnail.
    @MainActor
    private func loadMetadata() async {
        guard fileSize == nil, !listedDirectories else { return }
        // Coalesced with every other card in this directory (one listing, 30 s TTL);
        // the size publishes from the same fetch the first pass already drew.
        guard let workspaceID = richActions?.daemonWorkspaceID,
            let list = richActions?.listDaemonDirectory,
            let fetched = await DaemonDirectoryCache.shared.entries(
                workspaceID: workspaceID, dir: rawParentDirectory, fetch: list)
        else { return }
        guard !Task.isCancelled else { return }
        // Only a successful listing stops the retry: a failed or cancelled one re-runs on the
        // next appearance, so a missing size is not permanent.
        listedDirectories = true
        if let entry = fetched.first(where: { entry in
            (entry.path as NSString).lastPathComponent == fileName
        }) {
            fileSize = Int64(entry.size)
        }
        await loadPDFThumbnailIfSmall()
    }

    @MainActor
    private func loadPDFThumbnailIfSmall() async {
        guard isPDF, pdfThumbnail == nil, let size = fileSize, let ref else { return }
        // A thumbnail is a download: relay ≤ 1 MB auto (the `.daemonImage` rule),
        // Low Data Mode waits for the tap. The ≤ 5 MB bound is the fetch cap below.
        guard
            mediaFetchPolicy(
                kind: .daemonImage, knownBytes: size,
                condition: richActions?.linkCondition ?? .assumed) == .automatic,
            size <= 5 * 1024 * 1024
        else { return }
        guard case .bytes(let bytes) = await MediaPipeline.shared.fetchDaemonFile(ref: ref, maxBytes: 5 * 1024 * 1024) else { return }
        let width = 44 * displayScale
        let thumbnail = await RichPDFThumbnail.render(data: bytes.data, width: width)
        guard !Task.isCancelled else { return }
        pdfThumbnail = thumbnail
    }

    // MARK: Open

    private func open() {
        if opensInWorkspaceViewer {
            richActions?.openFile(path)
            return
        }
        // Try again on the failure row lands here too: it clears the failure and fetches.
        overLimit = false
        loadFailed = false
        downloadTap += 1
        Task { @MainActor in
            await downloadAndPreview()
        }
    }

    private var shareTarget: URL? { downloadedURL }

    /// Downloads (64 MB cap) into the cache, then Quick Look when the system can
    /// preview the kind, else the share sheet. The card keeps its box throughout.
    @MainActor
    private func downloadAndPreview() async {
        guard !downloading else { return }
        guard let ref else {
            // No workspace to fetch from: say so instead of doing nothing.
            loadFailed = true
            return
        }
        downloading = true
        defer { downloading = false }
        let result = await MediaPipeline.shared.fetchDaemonFile(ref: ref, maxBytes: 64 * 1024 * 1024)
        guard !Task.isCancelled else { return }
        switch result {
        case .bytes(let fetched):
            // The write — and the cache-file naming — happen off main; the card
            // only ever holds the resulting URL.
            guard let url = await MediaPipeline.cacheDaemonFile(data: fetched.data, ref: ref)
            else {
                loadFailed = true
                return
            }
            if QLPreviewController.canPreview(url as NSURL) {
                downloadedURL = url
                showQuickLook = true
            } else {
                downloadedURL = url
                showShare = true
            }
        case .tooLarge:
            overLimit = true
        case .unavailable:
            loadFailed = true
        }
    }
}
#endif
