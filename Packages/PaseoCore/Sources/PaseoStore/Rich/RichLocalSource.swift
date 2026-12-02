import Foundation

// MARK: - RichLocalSource (J2)

// NOTE: J2: images and file links authored by an agent name their target explicitly —
// `![shot](/abs/media/one.png)`, `[clip.mp4](/abs/media/clip.mp4)` — instead of relying
// on the bare-path scanners. The authored destination may be absolute, `~/`, `./` or a
// relative path with an extension, which no existing helper accepted (they all wanted an
// absolute or `~/` path). This is the one place that answers "is this destination a local
// file, and is it an image or playable media".

/// Classification of an authored link destination that points at a local file.
public enum RichLocalSource: Sendable, Equatable, Hashable {
    /// `~/` or `./` expanded (the UI's file viewer resolves `~` and relative paths the
    /// same way it does for a bare path).
    case file(path: String)
    /// An `http(s)` / `data:` image source that reaches the app without `//`.
    case remoteImage(url: String)

    /// A destination written without a scheme but with a dotted first label
    /// (`one.png`, `./two.png`) is a file, never a host — `bareHosts` (`example.com`)
    /// stay remote.
    static let bareHosts: Set<String> = [
        "example.com", "example.org", "example.net", "localhost",
    ]

    /// The source an image may load: a local file, or an absolute remote image URL.
    /// `data:`/`blob:` sources stay out — the parser drops the payload's spaces, so they
    /// can never round-trip (the prose image path never supported them either).
    public static func image(_ raw: String, home: String?) -> RichLocalSource? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if RichContentDetector.isRemoteImageURL(trimmed) {
            return .remoteImage(url: trimmed)
        }
        // The same host/device validation as the Markdown image path: a bare local image token
        // must not reach the daemon as a UNC share or Win32 device path either.
        guard let path = filePath(trimmed, home: home), let valid = validate(path) else {
            return nil
        }
        return .file(path: valid)
    }

    /// The file a link opens: a local path with an extension, or a scheme-less web URL,
    /// which becomes `https://` (markdown treats `[a](example.com/a)` as a relative
    /// link, but nobody writing prose means the local file `example.com/a`). Remote
    /// links come back as the URL itself — the same visible target, still an external
    /// open.
    public static func link(_ raw: String, home: String?) -> RichLocalSource? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        {
            return .file(path: trimmed)
        }
        // A scheme-less web URL first: `example.com` *is* a path (extension `com`) to the
        // file rule, so the host rule has to answer before it.
        if isSchemeLessWebURL(trimmed) { return .file(path: "https://" + trimmed) }
        if let path = filePath(trimmed, home: home) { return .file(path: path) }
        return nil
    }

    /// The expanded path when `raw` names a local file: absolute, `~/`, `./` or `../`,
    /// or a relative path whose last component carries an extension. Anything with a
    /// scheme (`http(s)`, `mailto:`, `paseo-file:`), a `#` fragment or a `?` query is
    /// not a path.
    public static func filePath(_ raw: String, home: String?) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("#"), !trimmed.contains("?") else { return nil }
        if trimmed.contains("://") || hasScheme(trimmed) { return nil }
        if trimmed.hasPrefix("/") { return trimmed }
        if trimmed.hasPrefix("~/") { return expandHome(trimmed, home: home) }
        if trimmed.hasPrefix("./") || trimmed.hasPrefix("../") {
            return joinedWithHome(trimmed, home: home)
        }
        // A relative path: only with an extension, so prose words never become files.
        guard !trimmed.hasSuffix("/"), (trimmed as NSString).pathExtension.isEmpty == false else {
            return nil
        }
        return joinedWithHome(trimmed, home: home)
    }

    /// A local image path the app may read through the daemon, or nil when the destination is
    /// not a file on the host: a UNC path naming another machine, a Win32 device namespace, or a
    /// `file:` URI with a remote host. Mirrors upstream's `parseLocalImagePath` /
    /// `normalizeLocalImagePath` after f4a6d7841c: the daemon read is never sent for a shape the
    /// file opener cannot resolve, and a Windows host can never be asked to open a network share.
    ///
    /// Accepts POSIX (`/abs/a.png`), home (`~/a.png`), drive (`C:\a.png`) and relative paths, and
    /// the `file:` forms `file:///abs/a.png` and `file://localhost/abs` (which maps to `/abs`).
    public static func validate(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased().hasPrefix("file:") {
            return validateFileURI(trimmed)
        }

        // Win32 device namespaces (`\\?\…`, `\\.\…`) name devices, pipes or extended paths that
        // the file opener cannot resolve; upstream rejects them before any read.
        if trimmed.hasPrefix("\\\\?\\") || trimmed.hasPrefix("\\\\.\\") { return nil }

        // UNC (`\\host\share\…` or `//host/share/…`): accepted only when the host is this
        // machine (empty or `localhost`), which is mapped to a POSIX path. A leading pair mixes
        // `/` and `\` too (`/\host\share`, `\/host/share`): upstream treats the two separators as
        // interchangeable, so a mixed spelling must not fall through as a POSIX path.
        let leading = trimmed.prefix(2)
        let isNetworkPath =
            leading.count == 2 && leading.allSatisfy { $0 == "/" || $0 == "\\" }
        if isNetworkPath {
            return localUNC(trimmed)
        }

        // A drive path keeps its literal shape on the wire; normalise the separators the way
        // upstream does so a host that accepts POSIX paths still finds the file.
        if trimmed.count >= 3, trimmed[trimmed.index(trimmed.startIndex, offsetBy: 1)] == ":",
            trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)] == "\\"
                || trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)] == "/"
        {
            return trimmed.replacing("\\", with: "/")
        }

        return trimmed
    }

    // MARK: - Helpers

    /// `file:///abs/a.png` → `/abs/a.png`; `file://localhost/abs` → `/abs`. A `file:` URI with a
    /// host other than `localhost` names another machine, and a URI that does not parse is not
    /// a path. A query or fragment is dropped by `URL.path`.
    ///
    /// A `file:` URI can wrap a remote path in its *path* instead of its host:
    /// `file:///\\host\share\x.png` and `file:///%5C%5Chost%5Cshare%5Cx.png` both decode to
    /// `/\\host\share\x.png`. Run the decoded path through the same checks, so its leading URI
    /// slash cannot smuggle a UNC share or device namespace past the guard.
    private static func validateFileURI(_ raw: String) -> String? {
        guard let url = URL(string: raw), url.isFileURL else { return nil }
        if let host = url.host, !host.isEmpty, host.lowercased() != "localhost" { return nil }
        let path = url.path(percentEncoded: false)
        guard !path.isEmpty else { return nil }
        return validate(path)
    }

    /// A `\\host\share\…` / `//host/share/…` path when the host is this machine, else nil.
    /// `\\?\…` and `\\.\…` never reach here (rejected before this call).
    private static func localUNC(_ raw: String) -> String? {
        let body = raw.dropFirst(2)
        let parts = body.split(whereSeparator: { $0 == "\\" || $0 == "/" })
        guard let first = parts.first else { return nil }
        let host = String(first)
        if host == "." || host == "?" { return nil }
        if !host.isEmpty, host.lowercased() != "localhost" { return nil }
        let rest = parts.dropFirst().joined(separator: "/")
        return rest.isEmpty ? nil : "/" + rest
    }

    /// `RFC 3986` scheme: a letter followed by letters, digits, `+`, `-` or `.`, then `:`.
    private static func hasScheme(_ value: String) -> Bool {
        guard let colon = value.firstIndex(of: ":") else { return false }
        let scheme = value[value.startIndex..<colon]
        guard let first = scheme.first, first.isASCII, first.isLetter else { return false }
        return scheme.dropFirst().allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == ".")
        }
    }

    /// A bare host with a path or port: `firstLabel.tld/…`, `firstLabel.tld:8080`.
    /// A `bareHosts` label qualifies on its own; anything else needs a slash or port,
    /// so a lone `README.md` stays a file.
    private static func isSchemeLessWebURL(_ value: String) -> Bool {
        let firstSegment = value.prefix(while: { $0 != "/" && $0 != ":" })
        guard let dot = firstSegment.firstIndex(of: ".") else { return false }
        let host = firstSegment[firstSegment.startIndex..<dot]
        guard !host.isEmpty else { return false }
        let label = firstSegment[dot...].dropFirst()
        guard label.first?.isLetter == true else { return false }
        if bareHosts.contains(firstSegment.lowercased()) { return true }
        // A port or a path after the host: `example.com:8080`, `example.com/a/b`.
        return firstSegment != value
    }
    /// `~` is the agent's home; without one the path keeps its `~` (the viewer tries the
    /// same expansion of the raw path).
    private static func expandHome(_ path: String, home: String?) -> String {
        guard let home, !home.isEmpty else { return path }
        let trimmedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
        return trimmedHome + path.dropFirst()
    }

    /// A relative path (`./a.png`, `../shots/a.png`, `docs/a.png`) joined onto the agent's
    /// home. Without one it keeps its relative form: the viewer resolves it against the
    /// workspace, like a bare path.
    private static func joinedWithHome(_ path: String, home: String?) -> String {
        guard let home, !home.isEmpty else { return path }
        let trimmedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
        let stripped = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        return trimmedHome + "/" + stripped
    }
}
