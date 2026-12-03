#if canImport(UIKit)
import PaseoStore

/// The leading glyph of a host selector: the rack for "All hosts", otherwise the selected host's
/// icon badged with its status. Upstream keeps the rack for the all-hosts row and uses a
/// `HostStatusIcon` for a specific host (b6220fd9c6).
enum HostSelectorGlyph: Equatable {
    case allHostsRack
    case host(HostStatusIcon.Dot)

    /// `selection` is nil (or no longer a listed host) for "All hosts".
    init(selection: String?, status: HostConnectionStatus) {
        self = selection == nil ? .allHostsRack : .host(HostStatusIcon.Dot(status))
    }
}
#endif
