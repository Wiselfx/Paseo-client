#if canImport(UIKit)
import SwiftUI
import UIKit

/// The system share sheet (`UIActivityViewController`), upstream's `Sharing.shareAsync`.
/// Content can be anything an activity takes (text, image, link) or a file already written to disk.
struct ActivityView: UIViewControllerRepresentable {
    private enum Content {
        case items([Any])
        /// A file URL and the name the sheet should show for it.
        case file(URL, name: String)
    }

    private let content: Content

    /// Shares the items as they are: images, links and text stand on their own.
    init(items: [Any]) {
        content = .items(items)
    }

    /// Shares a file already written to disk under `fileName`.
    ///
    /// Upstream writes a download under the name from its token, so the share sheet shows the
    /// real file name. Our cache paths are prefixed with a hash or a unique suffix to keep them
    /// collision-free, which the system would otherwise show as the file name and hand to
    /// AirDrop, Mail and Files. The file is therefore linked under its display name in a fresh
    /// temp directory first; if that link cannot be made, the file is shared as it is.
    init(fileURL: URL, fileName: String) {
        content = .file(fileURL, name: fileName)
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    private var activityItems: [Any] {
        switch content {
        case .items(let items):
            items
        case .file(let url, let name):
            [Self.fileURL(url, named: name)]
        }
    }

    /// A URL whose last path component is `name`, so the sheet titles the content by its real
    /// name. The hard link shares the cache file's bytes without copying them; the temp directory
    /// keeps two shares of one name apart, the way upstream's " (1)" suffix does.
    private static func fileURL(_ url: URL, named name: String) -> URL {
        let displayName = sanitized(name)
        guard url.lastPathComponent != displayName else { return url }
        let directory = URL.temporaryDirectory
            .appending(path: "shared-\(UUID().uuidString)", directoryHint: .isDirectory)
        let linkedURL = directory.appending(path: displayName, directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try FileManager.default.linkItem(at: url, to: linkedURL)
            return linkedURL
        } catch {
            return url
        }
    }

    /// Upstream's `sanitizeDownloadFileName`: no path separators or characters Files rejects,
    /// and never an empty name.
    private static func sanitized(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else { return "file" }
        let invalid = CharacterSet(charactersIn: "\\/:*?\"<>|")
        return trimmed.components(separatedBy: invalid).joined(separator: "_")
    }
}
#endif
