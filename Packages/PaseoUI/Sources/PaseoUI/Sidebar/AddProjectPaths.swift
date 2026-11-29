#if canImport(UIKit)
import Foundation

/// Directory and remote helpers for the Add project sheet. Mirrors upstream `options.ts` and
/// `git-remote`, which treat POSIX, `~`, Windows drive and UNC paths alike.

/// Whether `path` is an address the daemon can open: POSIX absolute, `~`, a Windows drive root or
/// a UNC share. Mirrors upstream `isOpenableProjectPath`.
func isOpenableProjectPath(_ path: String) -> Bool {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") || trimmed.hasPrefix("\\\\") {
        return true
    }
    return trimmed.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil
}

/// The folder that holds `path`. A root keeps its separator: `C:\repo` gives `C:\`, `.` is not a
/// share root. Mirrors upstream `parentDirectory`.
func parentDirectory(of path: String) -> String? {
    var trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.count > 1, trimmed.hasSuffix("/") || trimmed.hasSuffix("\\") {
        trimmed.removeLast()
    }
    if trimmed == "/" || trimmed == "\\" { return nil }
    // A share root (\\server\share) has no parent folder.
    if trimmed.hasPrefix("\\\\") {
        let parts = trimmed.dropFirst(2).split(whereSeparator: { $0 == "/" || $0 == "\\" })
        if parts.count == 2 { return nil }
    }
    guard let separator = trimmed.lastIndex(where: { $0 == "/" || $0 == "\\" }) else {
        return nil
    }
    let parent = String(trimmed[..<separator])
    if parent.isEmpty || isDriveRoot(parent) {
        return String(trimmed[...separator])
    }
    return parent
}

private func isDriveRoot(_ path: String) -> Bool {
    guard path.count == 2, path.last == ":" else { return false }
    return path.first?.isLetter == true
}

/// Joins a parent directory and a child name with the parent's separator. Mirrors upstream
/// `joinDirectoryPath`.
func joinDirectoryPath(_ parent: String, _ name: String) -> String {
    let separator = parent.contains("\\") && !parent.contains("/") ? "\\" : "/"
    var base = parent
    while base.hasSuffix("/") || base.hasSuffix("\\") { base.removeLast() }
    return base + separator + name
}

/// Why a typed folder name cannot be created; nil when it is empty or valid. Mirrors upstream
/// `validateNewFolderName`, which the daemon enforces again.
func validateNewFolderName(_ name: String) -> String? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty || trimmed == "." || trimmed == ".." { return "Enter a folder name" }
    if trimmed.contains("/") || trimmed.contains("\\") {
        return "Use a name without slashes"
    }
    if trimmed.range(of: #"^[A-Za-z]:"#, options: .regularExpression) != nil {
        return "Use a name without a drive letter"
    }
    return nil
}

/// Whether the text is already a complete Git remote (a URL or scp address) rather than
/// `owner/repo` shorthand that still needs a protocol. Mirrors upstream `isCompleteGitRemote`.
func isCompleteGitRemote(_ remote: String) -> Bool {
    let trimmed = remote.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    if !trimmed.contains("://") {
        return trimmed.range(of: #"^[^@]+@[^:\s]+:.+$"#, options: .regularExpression) != nil
    }
    guard
        let components = URLComponents(string: trimmed),
        let scheme = components.scheme?.lowercased(),
        ["https", "http", "ssh"].contains(scheme),
        let host = components.host, !host.isEmpty
    else { return false }
    let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    return !path.isEmpty
}

/// `owner/repo` shorthand: two non-empty segments with no whitespace. Mirrors upstream
/// `^([^\s/]+)\/([^\s/]+)$`; anything else is a search query.
func shorthandRepositoryName(_ repo: String) -> String? {
    repo.range(of: #"^([^\s/]+)/([^\s/]+)$"#, options: .regularExpression) != nil ? repo : nil
}

/// The owner/repo (or bare repository name) a pasted remote names, for the row title.
func remoteDisplayName(_ remote: String) -> String {
    let path: String
    if let schemeRange = remote.range(of: "://") {
        let afterScheme = remote[schemeRange.upperBound...]
        if let slash = afterScheme.firstIndex(of: "/") {
            path = String(afterScheme[slash...])
        } else {
            path = remote
        }
    } else if let colon = remote.firstIndex(of: ":") {
        path = String(remote[remote.index(after: colon)...])
    } else {
        path = remote
    }
    let segments = path.split(whereSeparator: { $0 == "/" }).map(String.init)
        .filter { !$0.isEmpty }
    if segments.count >= 2 {
        let owner = segments[segments.count - 2]
        var name = segments[segments.count - 1]
        if name.hasSuffix(".git") { name.removeLast(4) }
        if !owner.isEmpty && !name.isEmpty { return "\(owner)/\(name)" }
    }
    var name = pathBaseName(path)
    if name.hasSuffix(".git") { name.removeLast(4) }
    return name.isEmpty ? pathBaseName(remote) : name
}

/// The last path component, treating `/` and `\` as separators.
func pathBaseName(_ path: String) -> String {
    var trimmed = path
    while trimmed.hasSuffix("/") || trimmed.hasSuffix("\\") { trimmed.removeLast() }
    guard let index = trimmed.lastIndex(where: { $0 == "/" || $0 == "\\" }) else {
        return trimmed
    }
    return String(trimmed[trimmed.index(after: index)...])
}

/// The folder a clone checks out into: the last path component without a trailing `.git`, as the
/// host names it. Mirrors upstream `checkoutName`.
func checkoutName(for nameWithOwner: String) -> String {
    var name = pathBaseName(nameWithOwner)
    if name.hasSuffix(".git") { name.removeLast(4) }
    return name
}
#endif
