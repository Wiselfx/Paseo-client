import PaseoStore
import SwiftUI

@testable import PaseoUI

/// The two ways the composer is mounted in the app: on a conversation, and on a draft before the
/// agent exists.
enum HarnessComposerSubject {
    case conversation(store: ConversationStore, controller: ChatController)
    case draft(draft: DraftSession, session: HostSession)
}

/// Hosts the real `ComposerView` at the bottom of a window, exactly as the chat screen does
/// (nothing around it but the canvas), so the harness reads the production control frames.
struct HarnessComposerControlScreen: View {
    let subject: HarnessComposerSubject
    @State private var focused: Bool

    init(subject: HarnessComposerSubject, focused: Bool) {
        self.subject = subject
        _focused = State(initialValue: focused)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background(Palette.background)
    }

    @ViewBuilder private var composer: some View {
        switch subject {
        case .conversation(let store, let controller):
            ComposerView(
                mode: .conversation, store: store, controller: controller,
                focused: $focused, fieldLineLimit: ComposerFieldLimit.unmeasured)
        case .draft(let draft, let session):
            ComposerView(
                draft: draft, session: session, onSubmit: { _ in },
                focused: $focused, fieldLineLimit: ComposerFieldLimit.unmeasured)
        }
    }
}
