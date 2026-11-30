import Foundation

// Source: messages.ts `PluginNotificationMessageSchema` (`plugin.notification`, :7498-7511).

/// One notification a plugin asked its daemon to deliver. The client posts it as a local
/// notification and honours the per-plugin switches in Settings → Notifications → Plugins.
///
/// `open` and `data` are deliberately not decoded: this client has no plugin surfaces to open
/// (it never renders plugin-provided UI), so a tap is a no-op besides dismissing.
public struct PluginNotification: Sendable, Decodable, Equatable {
    public var subscriptionId: String?
    /// The daemon that produced it; the owning session's server id is the fallback.
    public var serverId: String?
    public var pluginId: String
    public var notificationId: String
    public var title: String
    public var body: String
    public var shouldNotify: Bool

    public init(
        subscriptionId: String? = nil, serverId: String? = nil, pluginId: String,
        notificationId: String, title: String, body: String, shouldNotify: Bool
    ) {
        self.subscriptionId = subscriptionId
        self.serverId = serverId
        self.pluginId = pluginId
        self.notificationId = notificationId
        self.title = title
        self.body = body
        self.shouldNotify = shouldNotify
    }
}
