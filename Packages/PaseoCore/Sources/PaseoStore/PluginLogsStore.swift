import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// The bounded stdout/stderr tail the daemon captured for one plugin's subprocess
/// (`plugin.logs.get`, gated by `features.pluginLogs`). Source:
/// `packages/app/src/plugins/gallery/menus.tsx` (`PluginLogsSheet`) and
/// `packages/server/src/server/plugins/runtime.ts` (500 entries / 256 KiB, oldest dropped first).
///
/// Only one plugin is read at a time: a fetch records the plugin it is for, and a response for a
/// plugin the person has already left is dropped instead of replacing the new plugin's output.
@MainActor @Observable
public final class PluginLogsStore {
    public enum Phase: Sendable, Equatable {
        case idle
        case loading
        case ready
        case failed(String)
        /// The host predates `features.pluginLogs`; it cannot serve plugin output.
        case unsupported
    }

    public private(set) var phase: Phase = .idle
    public private(set) var entries: [PluginLogEntry] = []
    /// The plugin whose entries are shown, so a late response for another one is ignored.
    public private(set) var pluginID: String?
    public private(set) var isSupported = false

    private let client: any DaemonClient

    public init(client: any DaemonClient) {
        self.client = client
    }

    /// Reads the `pluginLogs` gate once per `server_info`. A host without it never gets a request:
    /// the daemon would answer `unknown_schema`.
    public func update(serverInfo info: ServerInfo?) {
        guard let info else { return }
        isSupported = info.hasFeature("pluginLogs")
        if !isSupported {
            entries = []
            phase = .unsupported
        } else if phase == .unsupported {
            phase = .idle
        }
    }

    /// Fetches the current tail. The daemon keeps only its last lines, so every open re-reads
    /// rather than showing a cached list.
    public func load(pluginID: String) async {
        guard isSupported else {
            self.pluginID = pluginID
            entries = []
            phase = .unsupported
            return
        }
        if self.pluginID != pluginID {
            entries = []
            self.pluginID = pluginID
        }
        phase = .loading
        do {
            let response = try await client.send(PluginLogsGetRequest(pluginId: pluginID))
            // The page may have moved to another plugin, or the host lost the feature, while this
            // request was out.
            guard self.pluginID == pluginID, isSupported else { return }
            entries = response.entries
            phase = .ready
        } catch {
            // Leaving the page cancels its task; an abandoned read is not a failure to show.
            if Task.isCancelled { return }
            guard self.pluginID == pluginID, isSupported else { return }
            phase = .failed(Self.errorText(error))
        }
    }

    static func errorText(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let message = localized.errorDescription {
            return message
        }
        return error.localizedDescription
    }
}
