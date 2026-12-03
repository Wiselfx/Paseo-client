#if canImport(UIKit)
import Foundation
import UniformTypeIdentifiers

/// Reads a file the user picked — Files, the composer's add menu — off the main actor.
///
/// `Data(contentsOf:)` on a security-scoped URL is a **blocking** read: tens of milliseconds of
/// frozen composer for a 40 MB local file, and seconds for an iCloud file that is not downloaded
/// yet (which is also where it fails). The 50 MB cap has to be enforced around that same read, so
/// both live here, once, for the conversation's tray and the draft's.
///
/// The security scope is taken and released inside the same background hop: only the read needs it,
/// and holding it across a suspension would keep the file open for an unbounded time.
enum PickedFileLoader {
    /// One picked file, ready for the tray. `Sendable`: it crosses back to the main actor.
    struct Loaded: Sendable, Equatable {
        let data: Data
        /// From the file's extension; `application/octet-stream` when it has none.
        let mimeType: String
    }

    enum Failure: Error, Equatable, Sendable {
        /// Not a readable file: a directory, a permissions problem, a revoked security scope, an
        /// iCloud file that will not download.
        case unreadable
        /// Over the upload cap. Refused on the size the filesystem reports when it can, so a
        /// 200 MB pick is never read first.
        case tooLarge(byteCount: Int)
    }

    /// `@concurrent`: the read runs off the caller's actor, inheriting cancellation, so a draft
    /// that goes away stops the load instead of a detached task finishing into a dead tray.
    @concurrent nonisolated
    static func load(_ url: URL, maxBytes: Int) async -> Result<Loaded, Failure> {
        // Not every URL needs a security scope: a temp copy handed over by a drop is already
        // readable, and `startAccessingSecurityScopedResource` returns false for it. Attempt
        // the read regardless and let it decide — a genuinely denied URL fails as
        // `.unreadable`, the same way a dropped image's read does.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // A dataless iCloud file reports no usable size, so the read's own count is checked too.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            size > maxBytes
        {
            return .failure(.tooLarge(byteCount: size))
        }
        guard let data = try? Data(contentsOf: url) else { return .failure(.unreadable) }
        guard data.count <= maxBytes else {
            return .failure(.tooLarge(byteCount: data.count))
        }
        let mimeType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            ?? "application/octet-stream"
        return .success(Loaded(data: data, mimeType: mimeType))
    }
}
#endif
