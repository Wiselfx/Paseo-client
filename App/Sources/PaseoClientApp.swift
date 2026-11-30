import PaseoUI
import SwiftUI

@main
struct PaseoClientApp: App {
    @State private var model = AppModel()
    @State private var notifications = NotificationCoordinator()

    init() {
        // Once, synchronously, before the first frame (R11 §1).
        ClaudeFontResources.register()
        // Off unless launched with `-paseo-perf` (W1; docs/perf/PERFORMANCE-RULES.md).
        PaseoPerf.startIfRequested()
        // Notification answers never depend on a view: the handlers are set once
        // at launch (G19 review). With `.authenticationRequired` and no
        // `.foreground` option the system answers without opening the app, so a
        // `RootView.onChange` would usually never run before suspension.
        notifications.performPermissionAction = { [weak model] action in
            await model?.performPermissionAction(action) ?? false
        }
        notifications.permissionRequestProvider = { [weak model] agentId, hostServerID in
            model?.latestSimplePermissionRequest(for: agentId, hostServerID: hostServerID)
        }
        // Every connected host drains its own attention queue (SA47); the rendered host's
        // delivery lives in the shell. Both end at the same coordinator.
        model.deliverAttention = { [weak notifications] intents in
            await notifications?.deliver(intents)
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model, notifications: notifications)
        }
    }
}
