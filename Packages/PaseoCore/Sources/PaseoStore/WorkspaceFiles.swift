import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// Directory listing and file reads for one workspace. One-shot `file_explorer_request`s: list a
/// directory, read a file with a byte limit, keep the last result.
///
/// Created by `CheckoutStore.files`; views call `list`/`read`.
///
/// IMPLEMENTATION TICKET: docs/tickets/T7-workspaces-git.md
@MainActor @Observable
public final class WorkspaceFiles {
    public nonisolated let cwd: String

    public enum Phase: Sendable, Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    /// Bumped each time a listing starts. `list` returns the token it started with, so a caller
    /// can tell whether a newer listing on this same store superseded its result (two Files pages,
    /// or a page and the mention index). Scoped to the store: another workspace's refresh must
    /// never invalidate this one's.
    public private(set) var listingGeneration = 0
    /// The directory currently shown.
    public private(set) var path: String?
    public private(set) var entries: [FileExplorerEntry] = []
    /// The last file read, if any.
    public private(set) var file: FileExplorerFile?
    /// Observable error sink; T15's entry operations surface daemon refusals here verbatim.
    public internal(set) var error: String?

    /// Hard cap for inline reads. Bigger files come back truncated or refused by the daemon.
    public var maxReadBytes = 512 * 1024

    /// Entry-op/write capabilities, read once per host. Internal: T15's `FileEntries.swift`
    /// extension reads and updates it.
    internal var entryCapabilities = EntryCapabilities()

    /// Internal (not private) so the T15 extension file can send RPCs with it.
    internal let client: any DaemonClient

    /// The connection's streamed-read assembler, owned by `HostSession`. Nil in isolated stores
    /// (tests, scratch instances made without one): `fetchBytes` then keeps the JSON road.
    internal let binaryFileReads: BinaryFileReads?
    /// The live connection, when this store belongs to a `HostSession`. A nil gate (tests, scratch
    /// stores) keeps the old immediate-failure behaviour.
    internal let connection: ConnectionGate?

    /// The connection generation the current listing/file was loaded in. A non-nil value newer
    /// than `lastAttemptGeneration` means the host came back and the load should be retried once.
    public var connectionGeneration: Int { connection?.connectedGeneration ?? 0 }

    private enum LoadKind: Equatable {
        case list(String?)
        case read(String)
    }

    /// One load in flight, shared by concurrent callers (a view retry and the reconnect resync
    /// asking for the same thing must send one request, not two).
    private struct ListFlight {
        let id: UUID
        let path: String?
        /// The connection generation the request went out in. A flight that has sent its request
        /// is not shared across a generation change: the newer page starts a fresh request. While
        /// the flight is still waiting for the connection, it is shared across generations, so a
        /// page re-keyed by the reconnect does not send a second request.
        var generation: Int?
        var didStartRequest = false
        /// How many callers are awaiting this flight. The last one leaving cancels the request,
        /// so a view that disappears or re-keys its `.task` does not leave it waiting on the gate.
        var waiters = 0
        let task: Task<Int, Never>
    }

    private struct ReadFlight {
        let id: UUID
        let path: String
        var generation: Int?
        var didStartRequest = false
        var waiters = 0
        let task: Task<Void, Never>
    }

    @ObservationIgnored private var listFlight: ListFlight?
    @ObservationIgnored private var readFlight: ReadFlight?
    /// Bumped for every read: an older file answer never overwrites a newer opened file.
    @ObservationIgnored private var readGeneration = 0
    /// What the last load asked for, and the connection generation it ran in. The reconnect
    /// resync reads this to reload exactly once per connection.
    @ObservationIgnored private var lastLoad: LoadKind?
    @ObservationIgnored private var lastAttemptGeneration: Int?

    internal init(
        cwd: String, client: any DaemonClient, binaryFileReads: BinaryFileReads? = nil,
        connection: ConnectionGate? = nil
    ) {
        self.cwd = cwd
        self.client = client
        self.binaryFileReads = binaryFileReads
        self.connection = connection
    }

    /// Lists `path` (nil or empty = the workspace root). Directories first, then name. Returns
    /// the generation this listing started with; see `listingGeneration`.
    ///
    /// A load started while the host is connecting waits for it instead of sending a request that
    /// would fail with `Disconnected.`. `force: false` also reuses a listing already loaded for
    /// this connection, so a page that reappears on reconnect does not ask twice; pull-to-refresh
    /// and Try again pass `force: true`.
    @discardableResult
    public func list(_ path: String? = nil, force: Bool = false) async -> Int {
        let requested = normalized(path)
        if !force, hasAnswer(for: .list(requested)) { return listingGeneration }
        if let flight = listFlight, flight.path == requested,
            (flight.generation == connection?.connectedGeneration || !flight.didStartRequest)
        {
            return await awaitListFlight(flight.id, fallback: listingGeneration)
        }

        listingGeneration &+= 1
        let generation = listingGeneration
        phase = .loading
        let id = UUID()
        let task = Task { [weak self] in
            guard let self else { return generation }
            return await self.performList(requested, token: generation, flightID: id)
        }
        listFlight = ListFlight(
            id: id, path: requested, generation: connection?.connectedGeneration, task: task)
        let result = await awaitListFlight(id, fallback: generation)
        if listFlight?.id == id { listFlight = nil }
        return result
    }

    /// Waits for a shared listing flight. Joining counts this caller as a waiter, and cancelling
    /// it drops that count; when the last waiter leaves, the request is cancelled instead of
    /// lingering on the connection gate.
    private func awaitListFlight(_ id: UUID, fallback: Int) async -> Int {
        guard var flight = listFlight, flight.id == id else { return fallback }
        flight.waiters += 1
        listFlight = flight
        let task = flight.task
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.leaveListFlight(id) }
        }
        if listFlight?.id == id { listFlight = nil }
        return result
    }

    /// Removes one waiter from a listing flight. A flight another caller still waits on keeps
    /// going; the last one leaving cancels the request.
    private func leaveListFlight(_ id: UUID) {
        guard var flight = listFlight, flight.id == id else { return }
        flight.waiters -= 1
        if flight.waiters > 0 {
            listFlight = flight
        } else {
            listFlight = nil
            flight.task.cancel()
        }
    }

    private func performList(_ requested: String?, token: Int, flightID: UUID) async -> Int {
        phase = .loading
        // Recorded before the wait so a load the host gave up on is retried after the next
        // connect; the wait itself sends nothing.
        lastLoad = .list(requested)
        var didStartRequest = false
        do {
            try await waitForConnection()
            guard token == listingGeneration else { return token }
            lastAttemptGeneration = connection?.connectedGeneration
            didStartRequest = true
            markListFlightStarted(flightID)
            let response = try await client.send(
                FileExplorerRequest(cwd: cwd, mode: .list, path: requested))
            guard token == listingGeneration else { return token }
            guard let directory = response.directory else {
                let message = response.error ?? "The daemon returned no directory."
                phase = .failed(message)
                error = message
                return token
            }
            self.path = directory.path
            entries = directory.entries.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            file = nil
            error = nil
            phase = .ready
        } catch is CancellationError {
            if token == listingGeneration, phase == .loading { phase = .idle }
        } catch {
            if token == listingGeneration {
                phase = .failed(paseoStoreErrorText(error))
                self.error = paseoStoreErrorText(error)
            }
            // A request that had started keeps the generation it ran in: if the socket dropped
            // and reconnected meanwhile, that generation is already behind us and the resync
            // must retry. A wait that failed never made an attempt in the new generation.
            if !didStartRequest { lastAttemptGeneration = connection?.connectedGeneration }
        }
        return token
    }

    /// Reads one file. `maxBytes` defaults to `maxReadBytes`; the daemon truncates or classifies
    /// larger content as binary. Same connection gate and per-connection reuse as `list`.
    public func read(_ path: String, maxBytes: Int? = nil, force: Bool = false) async {
        if !force, hasAnswer(for: .read(path)) { return }
        if let flight = readFlight, flight.path == path,
            (flight.generation == connection?.connectedGeneration || !flight.didStartRequest)
        {
            await awaitReadFlight(flight.id)
            return
        }

        readGeneration &+= 1
        let token = readGeneration
        phase = .loading
        let id = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performRead(path, maxBytes: maxBytes, token: token, flightID: id)
        }
        readFlight = ReadFlight(
            id: id, path: path, generation: connection?.connectedGeneration, task: task)
        await awaitReadFlight(id)
        if readFlight?.id == id { readFlight = nil }
    }

    /// Waits for a shared read flight, with the same last-waiter cancellation as `list`.
    private func awaitReadFlight(_ id: UUID) async {
        guard var flight = readFlight, flight.id == id else { return }
        flight.waiters += 1
        readFlight = flight
        let task = flight.task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.leaveReadFlight(id) }
        }
        if readFlight?.id == id { readFlight = nil }
    }

    /// Removes one waiter from a read flight; the last one leaving cancels the request.
    private func leaveReadFlight(_ id: UUID) {
        guard var flight = readFlight, flight.id == id else { return }
        flight.waiters -= 1
        if flight.waiters > 0 {
            readFlight = flight
        } else {
            readFlight = nil
            flight.task.cancel()
        }
    }

    private func performRead(_ path: String, maxBytes: Int?, token: Int, flightID: UUID) async {
        phase = .loading
        lastLoad = .read(path)
        var didStartRequest = false
        do {
            try await waitForConnection()
            guard token == readGeneration else { return }
            lastAttemptGeneration = connection?.connectedGeneration
            didStartRequest = true
            markReadFlightStarted(flightID)
            let response = try await client.send(
                FileExplorerRequest(
                    cwd: cwd,
                    mode: .file,
                    path: path,
                    maxBytes: max(maxBytes ?? maxReadBytes, 1)))
            guard token == readGeneration else { return }
            guard let file = response.file else {
                let message = response.error ?? "The daemon returned no file."
                phase = .failed(message)
                error = message
                return
            }
            self.file = file
            self.path = file.path
            entries = []
            error = nil
            phase = .ready
        } catch is CancellationError {
            if token == readGeneration, phase == .loading { phase = .idle }
        } catch {
            if token == readGeneration {
                phase = .failed(paseoStoreErrorText(error))
                self.error = paseoStoreErrorText(error)
            }
            if !didStartRequest { lastAttemptGeneration = connection?.connectedGeneration }
        }
    }

    /// Marks a flight as sent, stamping the generation the request actually ran in. Guarded by
    /// id so a superseded flight cannot mark the one that replaced it.
    private func markListFlightStarted(_ id: UUID) {
        guard var flight = listFlight, flight.id == id else { return }
        flight.generation = connection?.connectedGeneration
        flight.didStartRequest = true
        listFlight = flight
    }

    private func markReadFlightStarted(_ id: UUID) {
        guard var flight = readFlight, flight.id == id else { return }
        flight.generation = connection?.connectedGeneration
        flight.didStartRequest = true
        readFlight = flight
    }

    /// Reloads the last listing or file when the host came back. Called once from the
    /// `HostSession` reconnect resync: a page that failed while the host was away gets its answer
    /// back without the user tapping Try again. Idempotent within one connection generation.
    public func resyncIfNeeded() async {
        // A load left in flight by the dropped connection decides its own outcome first; if it
        // fails in the old generation, the retry below is the one that runs in the new one.
        if let flight = listFlight {
            _ = await awaitListFlight(flight.id, fallback: listingGeneration)
        }
        if let flight = readFlight { await awaitReadFlight(flight.id) }
        guard let connection, connection.isConnected,
            let load = lastLoad, lastAttemptGeneration != connection.connectedGeneration,
            phase == .ready || isFailed
        else { return }
        switch load {
        case .list(let path):
            _ = await list(path, force: true)
        case .read(let path):
            await read(path, force: true)
        }
    }

    /// Whether the last load ended in an error rather than an answer.
    private var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    /// Whether the current connection generation already answered this exact load. A failure
    /// counts as an answer too: a page showing the error does not silently re-ask on every
    /// redraw, while Try again passes `force: true`.
    private func hasAnswer(for load: LoadKind) -> Bool {
        guard let connection, connection.isConnected, lastLoad == load,
            lastAttemptGeneration == connection.connectedGeneration
        else { return false }
        switch phase {
        case .ready, .failed: return true
        case .idle, .loading: return false
        }
    }

    private func waitForConnection() async throws {
        guard let connection, !connection.isConnected else { return }
        try await connection.waitUntilConnected()
    }

    /// Reads one file without touching this store's visible state. For inline previews: several
    /// images can load at once without overwriting `file`/`phase`, which the Files page shows.
    /// Same request as `read`; throws when the daemon answers without a file.
    public func fetch(_ path: String, maxBytes: Int? = nil) async throws -> FileExplorerFile {
        try await waitForConnection()
        let response = try await client.send(
            FileExplorerRequest(
                cwd: readCwd(for: path),
                mode: .file,
                path: path,
                maxBytes: max(maxBytes ?? maxReadBytes, 1)))
        guard let file = response.file else {
            throw PaseoStoreError.missingFile(path: path, message: response.error)
        }
        return file
    }

    /// Reads one file's bytes through the daemon's binary file channel, so video, audio and
    /// every other binary file that the inline JSON answer refuses (`encoding: "none"`) arrives
    /// whole. Also the road for Save to Files.
    ///
    /// With `acceptBinary: true` the daemon streams `FileBegin`/`FileChunk…`/`FileEnd` frames
    /// correlated to this request's id, then sends no JSON response; the connection closes the
    /// request at `FileEnd` (`DaemonConnection.completeFileRead`) and `binaryFileReads` assembles
    /// the bytes off the main actor. Images and transports without a binary channel keep the
    /// inline JSON road, which is what the image pipeline already reads.
    ///
    /// Upstream: `packages/client/src/daemon-client.ts:5635` (`readFile`).
    public func fetchBytes(_ path: String, maxBytes: Int? = nil) async throws -> FileReadResult {
        try await waitForConnection()
        let limit = max(maxBytes ?? maxReadBytes, 1)
        guard client.canReceiveBinaryFrames, !Self.isInlineImage(path),
            let binaryFileReads
        else {
            return try await fetchJSONBytes(path, maxBytes: limit)
        }

        let requestId = UUID().uuidString
        await binaryFileReads.register(requestId: requestId, maxBytes: limit)

        let response: FileExplorerRequest.Response
        do {
            var request = FileExplorerRequest(
                cwd: readCwd(for: path), mode: .file, path: path, maxBytes: limit,
                acceptBinary: true)
            request.requestId = requestId
            // The timeout bounds the whole transfer — the daemon streams every byte before the
            // connection closes the request — so it is the read's ceiling, not one frame's.
            // Upstream's `readFile` takes the same bound as an argument (`daemon-client.ts:5635`);
            // 120 s carries a 64 MB file over the relay.
            response = try await client.send(request, timeout: .seconds(120))
        } catch {
            await binaryFileReads.abandon(requestId: requestId)
            throw error
        }

        if let message = response.error {
            // The daemon stats first: over `maxBytes` it answers "File is too large to display"
            // and streams nothing.
            await binaryFileReads.abandon(requestId: requestId)
            throw PaseoStoreError.missingFile(path: path, message: message)
        }
        if let file = response.file {
            // A daemon without a binary channel (or one that answered inline) sends the JSON
            // shape even when asked to stream; the bytes are in `content`.
            await binaryFileReads.abandon(requestId: requestId)
            return try await Self.decodeOffMain(file)
        }

        let assembly: BinaryFileReads.Assembly
        do {
            assembly = try await binaryFileReads.result(for: requestId)
        } catch let failure as BinaryFileReads.Failure {
            switch failure {
            case .tooLarge:
                throw PaseoStoreError.missingFile(path: path, message: Self.tooLargeText)
            case .incomplete, .timedOut:
                throw PaseoStoreError.transferIncomplete(path: path)
            }
        }
        return FileReadResult(
            data: assembly.data, mimeType: assembly.mimeType, size: assembly.size, path: path,
            kind: Self.kind(mimeType: assembly.mimeType), modifiedAt: assembly.modifiedAt,
            revision: assembly.revision)
    }

    /// The inline JSON read behind `fetchBytes`: base64 or UTF-8 content decoded off the main
    /// actor, so a multi-megabyte image never stalls a frame.
    private func fetchJSONBytes(_ path: String, maxBytes: Int) async throws -> FileReadResult {
        let response = try await client.send(
            FileExplorerRequest(
                cwd: readCwd(for: path), mode: .file, path: path, maxBytes: maxBytes))
        guard let file = response.file else {
            throw PaseoStoreError.missingFile(path: path, message: response.error)
        }
        return try await Self.decodeOffMain(file)
    }

    /// The directory a read is rooted in. A path inside the workspace reads from the workspace; `~/`
    /// reads from home; any other absolute path (a screenshot in `/tmp`) reads from the filesystem
    /// root. Upstream: `packages/app/src/file-explorer/preview-target.ts:60-107`.
    nonisolated func readCwd(for path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "~" || trimmed.hasPrefix("~/") { return "~" }
        guard trimmed.hasPrefix("/") else { return cwd }
        let root = cwd.count > 1 && cwd.hasSuffix("/") ? String(cwd.dropLast()) : cwd
        if root == "/" || trimmed == root || trimmed.hasPrefix(root + "/") { return cwd }
        return "/"
    }

    /// Files and folders matching `query` by name anywhere in the workspace, in the daemon's own
    /// ranking. The road upstream's Files filter uses (`directory_suggestions_request`;
    /// `packages/app/src/file-explorer/filter/internal/results.tsx`), so matches come from
    /// collapsed folders and follow the workspace's ignore rules.
    ///
    /// A read only: `path`, `entries`, `file` and `phase` (what an open Files page shows) are
    /// untouched.
    public func suggest(
        _ query: String,
        includeFiles: Bool = true,
        includeDirectories: Bool = false,
        limit: Int = 100
    ) async throws -> [FileSuggestion] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        try await waitForConnection()
        let response = try await client.send(
            DirectorySuggestionsRequest(
                cwd: cwd, query: trimmed, includeFiles: includeFiles,
                includeDirectories: includeDirectories, limit: limit))
        if let message = response.error {
            throw PaseoStoreError.daemon(message: message)
        }
        return response.entries.map {
            FileSuggestion(path: $0.path, isDirectory: $0.kind == .directory)
        }
    }

    /// A parent listing without touching the Files page's state (`read`/`list` reset
    /// `file`, `entries` and `phase`, which the open panel shows). Throws when the
    /// daemon answers without a directory. The transcript uses it for lazy file sizes.
    public func entries(at path: String?) async throws -> [FileExplorerEntry] {
        try await waitForConnection()
        let response = try await client.send(
            FileExplorerRequest(cwd: cwd, mode: .list, path: normalized(path)))
        guard let directory = response.directory else {
            throw PaseoStoreError.missingFile(path: path ?? "", message: response.error)
        }
        return directory.entries
    }

    /// Drops the last file so a view can go back to the listing without a re-read.
    public func clearFile() {
        file = nil
    }

    private func normalized(_ path: String?) -> String? {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else {
            return nil
        }
        return path
    }

    // MARK: Byte decoding

    /// The daemon's own refusal text (`workspace-files-session.ts:296`), so a streamed file past
    /// the cap reads exactly like an inline one past the cap.
    private nonisolated static let tooLargeText = "File is too large to display"

    /// Extensions the daemon answers inline as base64 (`IMAGE_MIME_TYPES`,
    /// `packages/server/src/server/file-explorer/service.ts:130-137`). They keep the JSON road:
    /// the image pipeline already reads those bytes, and a second road buys nothing.
    private nonisolated static func isInlineImage(_ path: String) -> Bool {
        switch (path as NSString).pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "webp", "svg": return true
        default: return false
        }
    }

    /// The file kind a streamed read implies. Mirrors upstream's `binaryFileKind`
    /// (`daemon-client.ts:1214`).
    private nonisolated static func kind(mimeType: String) -> FileExplorerFileKind {
        if mimeType.hasPrefix("image/") { return .image }
        if mimeType.hasPrefix("text/") || mimeType == "application/json" { return .text }
        return .binary
    }

    /// Extracts the bytes of an inline file off the main actor: a 64 MB base64 string never
    /// decodes (or copies) on the thread that draws. `@concurrent` runs it on the global
    /// executor without a detached task, so it keeps the caller's task priority.
    @concurrent private nonisolated static func decodeOffMain(_ file: FileExplorerFile) async throws
        -> FileReadResult
    {
        let data: Data
        switch file.encoding {
        case .base64:
            guard let content = file.content,
                let decoded = Data(
                    base64Encoded: content, options: [.ignoreUnknownCharacters])
            else {
                throw PaseoStoreError.missingFile(path: file.path, message: nil)
            }
            data = decoded
        case .utf8:
            data = Data((file.content ?? "").utf8)
        case .none, .unknown:
            throw PaseoStoreError.missingFile(path: file.path, message: nil)
        }
        return FileReadResult(
            data: data, mimeType: file.mimeType ?? "application/octet-stream", size: file.size,
            path: file.path, kind: file.kind, modifiedAt: file.modifiedAt,
            revision: file.revision)
    }
}

/// Entry-operation and file-editing capabilities for `WorkspaceFiles`, set once per host.
/// Internal on purpose: views read the derived `supports*` flags on T15's extension.
struct EntryCapabilities: Sendable, Hashable {
    public var supportsEntryOps: Bool
    public var supportsEntryDuplicate: Bool
    public var supportsFileEditing: Bool

    public init(
        supportsEntryOps: Bool = false, supportsEntryDuplicate: Bool = false,
        supportsFileEditing: Bool = false
    ) {
        self.supportsEntryOps = supportsEntryOps
        self.supportsEntryDuplicate = supportsEntryDuplicate
        self.supportsFileEditing = supportsFileEditing
    }
}

/// A side-effect-free file read that failed (`WorkspaceFiles.fetch`). `read` reports the same
/// failures through `phase`/`error` instead of throwing.
public enum PaseoStoreError: LocalizedError, Sendable, Equatable {
    /// The daemon answered without a file: it refused, or sent an unexpected shape.
    case missingFile(path: String, message: String?)
    /// A streamed read that began but did not finish: bytes short of the advertised size, a chunk
    /// past the cap, or no end frame before the assembly deadline.
    case transferIncomplete(path: String)
    /// A one-shot request the daemon answered with its own refusal text
    /// (`directory_suggestions_response.payload.error`).
    case daemon(message: String)

    public var errorDescription: String? {
        switch self {
        case .missingFile(_, let message): return message ?? "The daemon returned no file."
        case .transferIncomplete: return "The host didn't finish sending the file."
        case .daemon(let message): return message
        }
    }
}

/// One name match from `WorkspaceFiles.suggest`: a workspace-relative path and what it is.
public struct FileSuggestion: Sendable, Hashable, Identifiable {
    public var path: String
    public var isDirectory: Bool
    public var id: String { path }

    public init(path: String, isDirectory: Bool) {
        self.path = path
        self.isDirectory = isDirectory
    }
}

/// One finished file read: the bytes plus what the daemon said about them. Both roads (streamed
/// binary frames and the inline JSON answer) return this shape.
/// Source: `FileReadResult` (`packages/client/src/daemon-client.ts:604`).
public struct FileReadResult: Sendable, Hashable {
    public var data: Data
    public var mimeType: String
    public var size: Int
    public var path: String
    public var kind: FileExplorerFileKind
    public var modifiedAt: String
    public var revision: String?

    public init(
        data: Data, mimeType: String, size: Int, path: String, kind: FileExplorerFileKind,
        modifiedAt: String, revision: String?
    ) {
        self.data = data
        self.mimeType = mimeType
        self.size = size
        self.path = path
        self.kind = kind
        self.modifiedAt = modifiedAt
        self.revision = revision
    }
}
