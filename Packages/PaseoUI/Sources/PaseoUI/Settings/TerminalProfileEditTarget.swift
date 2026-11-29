#if canImport(UIKit)
import PaseoProtocol

/// Which terminal profile edit sheet to present and with what.
struct TerminalProfileEditTarget: Identifiable {
    enum Mode: Equatable { case create, edit }

    let mode: Mode
    let profile: TerminalProfile?

    var id: String {
        switch mode {
        case .create: "create"
        case .edit: "edit.\(profile?.id ?? "unknown")"
        }
    }
}
#endif
