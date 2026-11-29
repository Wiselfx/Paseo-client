import Foundation

// One-shot file explorer reads. Source: messages.ts `FileExplorerRequestSchema`,
// `FileExplorerResponseSchema`, `FileExplorerEntrySchema`, `FileExplorerFileSchema`,
// `FileExplorerDirectorySchema`.
//
// Live file watching (`fs.file.subscribe.request`) is not part of T7; the explorer re-reads on
// demand and the view can re-list after a mutation.

public enum FileExplorerEntryKind: Sendable, Hashable, Decodable {
    case file, directory
    case unknown(String)

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "file": self = .file
        case "directory": self = .directory
        case let other: self = .unknown(other)
        }
    }
}

/// Source: messages.ts `FileExplorerEntrySchema`.
public struct FileExplorerEntry: Sendable, Hashable, Decodable, Identifiable {
    public var name: String
    public var path: String
    public var kind: FileExplorerEntryKind
    public var size: Int
    public var modifiedAt: String

    public init(
        name: String, path: String, kind: FileExplorerEntryKind, size: Int, modifiedAt: String
    ) {
        self.name = name
        self.path = path
        self.kind = kind
        self.size = size
        self.modifiedAt = modifiedAt
    }

    public var id: String { path }
    public var isDirectory: Bool { kind == .directory }
}

/// Source: messages.ts `FileExplorerDirectorySchema`.
public struct FileExplorerDirectory: Sendable, Hashable, Decodable {
    public var path: String
    public var entries: [FileExplorerEntry]
}

public enum FileExplorerFileKind: Sendable, Hashable, Decodable {
    case text, image, binary
    case unknown(String)

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "text": self = .text
        case "image": self = .image
        case "binary": self = .binary
        case let other: self = .unknown(other)
        }
    }
}

public enum FileExplorerEncoding: Sendable, Hashable, Decodable {
    case utf8, base64, none
    case unknown(String)

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "utf-8": self = .utf8
        case "base64": self = .base64
        case "none": self = .none
        case let other: self = .unknown(other)
        }
    }
}

/// Source: messages.ts `FileExplorerFileSchema`.
public struct FileExplorerFile: Sendable, Hashable, Decodable {
    public var path: String
    public var kind: FileExplorerFileKind
    public var encoding: FileExplorerEncoding
    public var content: String?
    public var mimeType: String?
    public var size: Int
    public var modifiedAt: String
    public var revision: String?

    /// The text when the daemon sent UTF-8 inline; nil for binary or base64 payloads.
    public var textContent: String? {
        encoding == .utf8 ? content : nil
    }
}

public enum FileExplorerMode: Sendable, Encodable, Hashable, Decodable {
    case list, file
    case unknown(String)

    public init(from decoder: Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "list": self = .list
        case "file": self = .file
        case let other: self = .unknown(other)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .list: try c.encode("list")
        case .file: try c.encode("file")
        case .unknown(let raw): try c.encode(raw)
        }
    }
}

/// Source: messages.ts `FileExplorerRequestSchema`, `FileExplorerResponseSchema`.
public struct FileExplorerRequest: PaseoRequest {
    public static let type = "file_explorer_request"
    public static let responseType = "file_explorer_response"
    public var requestId = ""
    public var cwd: String
    public var path: String?
    public var mode: FileExplorerMode
    public var acceptBinary: Bool?
    public var maxBytes: Int?

    public init(
        cwd: String,
        mode: FileExplorerMode,
        path: String? = nil,
        maxBytes: Int? = nil,
        acceptBinary: Bool? = nil
    ) {
        self.cwd = cwd
        self.mode = mode
        self.path = path
        self.maxBytes = maxBytes
        self.acceptBinary = acceptBinary
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var cwd: String
        public var path: String
        public var mode: FileExplorerMode
        public var directory: FileExplorerDirectory?
        public var file: FileExplorerFile?
        public var error: String?

        public init(
            requestId: String, cwd: String, path: String, mode: FileExplorerMode,
            directory: FileExplorerDirectory?, file: FileExplorerFile?, error: String?
        ) {
            self.requestId = requestId
            self.cwd = cwd
            self.path = path
            self.mode = mode
            self.directory = directory
            self.file = file
            self.error = error
        }
    }
}

/// How a directory suggestion query matches: `fuzzy` (the default) or `suffix`.
/// Source: messages.ts `DirectorySuggestionsRequestSchema.matchMode`.
public enum DirectorySuggestionMatchMode: String, Sendable, Encodable, Hashable {
    case fuzzy
    case suffix
}

/// Source: messages.ts `DirectorySuggestionsRequestSchema`,
/// `DirectorySuggestionsResponseSchema`. The road the Files filter and the command center's file
/// search use (`packages/app/src/file-explorer/filter/internal/results.tsx`,
/// `packages/app/src/command-center/workspace-file-search.ts`).
public struct DirectorySuggestionsRequest: PaseoRequest {
    public static let type = "directory_suggestions_request"
    public static let responseType = "directory_suggestions_response"
    public var requestId = ""
    public var query: String
    public var cwd: String?
    public var includeFiles: Bool?
    public var includeDirectories: Bool?
    public var matchMode: DirectorySuggestionMatchMode?
    public var limit: Int?

    public init(
        cwd: String? = nil,
        query: String,
        includeFiles: Bool? = nil,
        includeDirectories: Bool? = nil,
        matchMode: DirectorySuggestionMatchMode? = nil,
        limit: Int? = nil
    ) {
        self.cwd = cwd
        self.query = query
        self.includeFiles = includeFiles
        self.includeDirectories = includeDirectories
        self.matchMode = matchMode
        self.limit = limit
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var directories: [String]
        public var entries: [Entry]
        public var error: String?

        public struct Entry: Decodable, Sendable, Hashable {
            public var path: String
            public var kind: FileExplorerEntryKind

            public init(path: String, kind: FileExplorerEntryKind) {
                self.path = path
                self.kind = kind
            }
        }

        public init(
            requestId: String, directories: [String], entries: [Entry], error: String?
        ) {
            self.requestId = requestId
            self.directories = directories
            self.entries = entries
            self.error = error
        }

        private enum CodingKeys: String, CodingKey {
            case requestId, directories, entries, error
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            requestId = try container.decode(String.self, forKey: .requestId)
            directories = try container.decode([String].self, forKey: .directories)
            // The schema defaults `entries` to []: an older daemon may omit it entirely.
            entries = try container.decodeIfPresent([Entry].self, forKey: .entries) ?? []
            error = try container.decodeIfPresent(String.self, forKey: .error)
        }
    }
}
