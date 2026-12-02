import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// On-demand tunnel providers and per-script tunnel actions for workspace services.
///
/// Upstream keeps this state in `use-workspace-script-actions.ts`: providers are fetched only
/// when the picker opens and are fresh for 15 s, a failed load can be retried, and an open/close
/// failure leaves the host's own error text on the script's row. The script's tunnel itself
/// arrives on the normal `WorkspaceScript` payload; this store never owns that state.
///
/// Gate: `features.workspaceScriptTunnels` only. `features.tunnelProviders` is not enough — a
/// v0.18 daemon advertises it but cannot report or close a script's tunnel.
@MainActor @Observable
public final class ScriptTunnelStore {
    public enum ProvidersStatus: Sendable, Equatable {
        case idle
        case loading
        case ready
        case failed
    }

    /// `features.workspaceScriptTunnels`; false on the owner's 0.17.4 host.
    public private(set) var supportsTunnels = false
    public private(set) var providers: [TunnelProviderInfo] = []
    public private(set) var providersStatus: ProvidersStatus = .idle
    /// The host's (or transport's) text when the provider list failed.
    public private(set) var providersError: String?

    private static let providerCacheLifetime: TimeInterval = 15

    private let client: any DaemonClient
    private let now: @Sendable () -> Date
    private var lastLoadedAt: Date?
    private var isLoadingProviders = false
    private var opening: Set<String> = []
    private var closing: Set<String> = []
    private var errors: [String: String] = [:]

    public init(
        client: any DaemonClient, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.now = now
    }

    // MARK: Capability

    /// Reads the gate on every `server_info`. Turning it off clears everything, so a host that
    /// updates or reconnects cannot leave stale providers or actions behind.
    public func update(serverInfo: ServerInfo?) {
        let supported = serverInfo?.hasFeature("workspaceScriptTunnels") ?? false
        guard supported != supportsTunnels else { return }
        supportsTunnels = supported
        providers = []
        providersStatus = .idle
        providersError = nil
        lastLoadedAt = nil
        opening.removeAll()
        closing.removeAll()
        errors.removeAll()
    }

    // MARK: Provider list

    /// Loads the provider list, unless a successful load is younger than 15 s. A failed load is
    /// always retried by the next call (the picker's Retry button passes `force`).
    public func loadProviders(force: Bool = false) async {
        guard supportsTunnels, !isLoadingProviders else { return }
        if !force, providersStatus == .ready, let lastLoadedAt,
            now().timeIntervalSince(lastLoadedAt) < Self.providerCacheLifetime
        {
            return
        }
        let previousStatus = providersStatus
        isLoadingProviders = true
        // Retrying after a failure must look like work, even with a list still on screen.
        if providers.isEmpty || providersStatus == .failed { providersStatus = .loading }
        defer { isLoadingProviders = false }
        do {
            let response = try await client.send(TunnelProvidersListRequest())
            providers = response.providers
            providersStatus = .ready
            providersError = nil
            lastLoadedAt = now()
        } catch {
            // The picker's `.task` cancels this load when the sheet closes; a cancellation is
            // not a failure, so keep the state the list had before the request.
            if error is CancellationError || Task.isCancelled {
                providersStatus = previousStatus
                return
            }
            providersStatus = .failed
            providersError = errorText(error, fallback: "Failed to load tunnel providers.")
        }
    }

    public func providerLabel(for providerId: String) -> String {
        providers.first { $0.id == providerId }?.label ?? providerId
    }

    // MARK: Open / close

    /// Asks the host to expose a running service. Returns false and records the host's error text
    /// when the request fails. Never sends anything without the feature gate.
    @discardableResult
    public func openTunnel(
        scriptName: String, providerId: String, in workspaceId: String
    ) async -> Bool {
        guard supportsTunnels else { return false }
        let key = Self.key(workspaceId: workspaceId, scriptName: scriptName)
        guard !opening.contains(key) else { return false }
        opening.insert(key)
        errors[key] = nil
        defer { opening.remove(key) }
        do {
            // Upstream gives the daemon 35 s to probe the loopback address and bring the
            // provider up (`daemon-client-core.ts`, `timeout: 35_000`).
            let response = try await client.send(
                OpenWorkspaceScriptTunnelRequest(
                    workspaceId: workspaceId, scriptName: scriptName, providerId: providerId),
                timeout: .seconds(35))
            if let message = response.error {
                errors[key] = message
                return false
            }
            return true
        } catch {
            errors[key] = errorText(
                error, fallback: "Failed to open tunnel for \(scriptName).")
            return false
        }
    }

    /// Stops the service's tunnel. Returns false and records the host's error text on failure.
    @discardableResult
    public func closeTunnel(scriptName: String, in workspaceId: String) async -> Bool {
        guard supportsTunnels else { return false }
        let key = Self.key(workspaceId: workspaceId, scriptName: scriptName)
        guard !closing.contains(key) else { return false }
        closing.insert(key)
        errors[key] = nil
        defer { closing.remove(key) }
        do {
            let response = try await client.send(
                CloseWorkspaceScriptTunnelRequest(workspaceId: workspaceId, scriptName: scriptName))
            if let message = response.error {
                errors[key] = message
                return false
            }
            return true
        } catch {
            errors[key] = errorText(
                error, fallback: "Failed to stop tunnel for \(scriptName).")
            return false
        }
    }

    // MARK: Row state

    public func isOpening(_ scriptName: String, in workspaceId: String) -> Bool {
        opening.contains(Self.key(workspaceId: workspaceId, scriptName: scriptName))
    }

    public func isClosing(_ scriptName: String, in workspaceId: String) -> Bool {
        closing.contains(Self.key(workspaceId: workspaceId, scriptName: scriptName))
    }

    /// The inline error under a script's Tunnel row, when one is open or closing.
    public func error(for scriptName: String, in workspaceId: String) -> String? {
        errors[Self.key(workspaceId: workspaceId, scriptName: scriptName)]
    }

    /// Clears a script's inline error once its tunnel recovers or it stops. Upstream clears on
    /// `script.tunnel?.state === "ready"` or when the script is no longer running/listed.
    public func reconcile(_ scripts: [WorkspaceScript], in workspaceId: String) {
        guard !errors.isEmpty else { return }
        let prefix = workspaceId + Self.keySeparator
        for key in Array(errors.keys) where key.hasPrefix(prefix) {
            let scriptName = String(key.dropFirst(prefix.count))
            guard let script = scripts.first(where: { $0.scriptName == scriptName }) else {
                errors.removeValue(forKey: key)
                continue
            }
            if script.lifecycle != .running || script.tunnel?.state == .ready {
                errors.removeValue(forKey: key)
            }
        }
    }

    // MARK: Errors

    private func errorText(_ error: Error, fallback: String) -> String {
        let description = paseoStoreErrorText(error)
        return description.isEmpty ? fallback : description
    }

    private static let keySeparator = "\u{0}"

    private static func key(workspaceId: String, scriptName: String) -> String {
        workspaceId + keySeparator + scriptName
    }
}
