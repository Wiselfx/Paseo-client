#if canImport(UIKit)
import Foundation
import PaseoStore

/// Inert simulator-harness hook: nil in the app. A SwiftUI view hosted in a unit-test process
/// does not build the accessibility tree, so the All-hosts harness learns the rows here and
/// invokes a row's production action (the same call its Button runs) instead of a touch it
/// cannot deliver. Production never sets this.
@MainActor
enum SidebarAllHostsProbe {
    struct Row {
        let hostID: UUID
        let agentID: String
        let hostLabel: String
        /// The row's production action.
        let open: @MainActor () -> Void
    }

    static var renderedRows: (([Row]) -> Void)?
}
#endif
