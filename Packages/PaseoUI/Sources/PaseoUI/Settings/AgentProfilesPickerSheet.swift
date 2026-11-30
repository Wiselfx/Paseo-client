#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The model picker's Edit link: the host's agent profiles, managed in place without leaving the
/// picker. Reuses `AgentProfilesSection`, which owns its own create/edit sheets and writes.
struct AgentProfilesPickerSheet: View {
    let session: HostSession

    var body: some View {
        SheetScaffold("Agent profiles", detents: .large) {
            ScrollView {
                AgentProfilesSection(session: session)
                    .padding(.bottom, Space.xxl)
            }
            .scrollIndicators(.hidden)
        }
        .task {
            // The roster reads the daemon's config; load it if the app has not yet.
            if session.hostSettings.phase == .idle {
                await session.hostSettings.load()
            }
        }
    }
}
#endif
