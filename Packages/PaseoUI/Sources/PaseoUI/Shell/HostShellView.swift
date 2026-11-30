#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The connected shell for one host, composed the way the app renders it: the shell itself,
/// attention delivery, and the session identity that makes a host switch replace the shell.
///
/// `RootView`'s `.connected` branch and the simulator harness both render this, so removing the
/// session keying from the app breaks the harness rather than being proved by a private copy.
///
/// The shell is identified by its `HostSession`; switching primary replaces the session under
/// one `.connected` case, and the identity is what gives the outgoing shell its `onDisappear`
/// (stopping that host's presence) before the incoming one appears. See `hostSessionIdentity`.
public struct HostShellView: View {
    private let session: HostSession
    private let onDisconnect: () -> Void
    @Binding private var notificationTarget: AttentionTarget?
    @Binding private var deepLinkTarget: DeepLink?
    /// Hands drained attention intents to the app's notification layer. A no-op outside the app
    /// (previews, the package harness), where there is nothing to deliver to.
    private let deliverAttention: @MainActor ([AttentionIntent]) async -> Void

    @Environment(\.scenePhase) private var scenePhase

    public init(
        session: HostSession,
        onDisconnect: @escaping () -> Void,
        notificationTarget: Binding<AttentionTarget?> = .constant(nil),
        deepLinkTarget: Binding<DeepLink?> = .constant(nil),
        deliverAttention: @escaping @MainActor ([AttentionIntent]) async -> Void = { _ in }
    ) {
        self.session = session
        self.onDisconnect = onDisconnect
        _notificationTarget = notificationTarget
        _deepLinkTarget = deepLinkTarget
        self.deliverAttention = deliverAttention
    }

    public var body: some View {
        PaseoShellView(
            session: session, onDisconnect: onDisconnect,
            notificationTarget: $notificationTarget, deepLinkTarget: $deepLinkTarget
        )
        .modifier(
            AttentionDelivery(
                session: session, scenePhase: scenePhase, deliver: deliverAttention))
        .hostSessionIdentity(session)
    }
}
#endif
