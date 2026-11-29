import Foundation
import PaseoProtocol

/// Why a catalogue entry cannot be written to this host.
public enum ACPProviderAddError: LocalizedError, Equatable {
    /// The provider ships with a newer daemon and has no ACP command fallback.
    case hostUpdateRequired(String)

    public var errorDescription: String? {
        switch self {
        case .hostUpdateRequired(let title):
            "Update the host to add \(title)."
        }
    }
}

extension ACPProviderCatalog {
    /// The daemon config patch that adds one catalogue provider.
    ///
    /// Mirrors upstream `buildAcpProviderConfigPatch`: a host that bundles the adapter only needs
    /// `enabled: true`; goose and hermes still have an ACP command for older hosts; fx and
    /// hoplite do not, and ask the user to update the host instead.
    public static func configPatch(
        for entry: ACPProviderCatalogEntry,
        hostSupports: (String) -> Bool
    ) throws -> DaemonConfigPatch {
        if let feature = entry.bundledProviderFeature, hostSupports(feature) {
            return patch(for: entry.id, DaemonConfigPatch.Provider(enabled: true))
        }
        if let feature = entry.bundledProviderFeature,
            feature != "gooseProvider", feature != "hermesProvider"
        {
            throw ACPProviderAddError.hostUpdateRequired(entry.title)
        }
        var provider = DaemonConfigPatch.Provider()
        provider.extends = "acp"
        provider.label = entry.title
        provider.description = entry.description
        provider.command = entry.command
        // Upstream always writes an env object, empty when the entry has none.
        provider.env = entry.env ?? [:]
        if let params = entry.params { provider.params = params }
        return patch(for: entry.id, provider)
    }

    private static func patch(
        for id: String, _ provider: DaemonConfigPatch.Provider
    ) -> DaemonConfigPatch {
        var patch = DaemonConfigPatch()
        patch.providers = [id: provider]
        return patch
    }
}
