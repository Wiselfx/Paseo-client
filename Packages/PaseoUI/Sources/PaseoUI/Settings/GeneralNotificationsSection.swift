#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// General → Notifications: the master toggle, the per-event switches, the sound cue and the
/// test row.
struct GeneralNotificationsSection: View {
    /// M10: post local OS notifications when an agent or terminal needs you. On by default.
    @AppStorage(AttentionNotificationKeys.enabled) private var notificationsEnabled = true
    /// ST43: one switch per built-in event, matching upstream `notification-preferences.ts`.
    /// Permission, error and terminal needs-input notify by default; finished turns stay quiet.
    @AppStorage(AttentionNotificationKeys.Event.agentPermission.rawValue)
    private var agentPermission = true
    @AppStorage(AttentionNotificationKeys.Event.agentError.rawValue)
    private var agentError = true
    @AppStorage(AttentionNotificationKeys.Event.agentFinished.rawValue)
    private var agentFinished = false
    @AppStorage(AttentionNotificationKeys.Event.terminalNeedsInput.rawValue)
    private var terminalNeedsInput = true
    @AppStorage(AttentionNotificationKeys.Event.terminalFinished.rawValue)
    private var terminalFinished = false
    /// M12: attention sound cue level (off | soft | clear), DSH wording. Default off.
    @AppStorage(SoundCueLevel.storageKey) private var soundCueLevel = SoundCueLevel.off.rawValue

    @Environment(\.notificationActions) private var notificationActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSendingTestNotification = false
    @State private var testNotificationSent: Bool?

    /// Upstream `settings.notifications.testHint` / `permissionRequired` (en.ts:2383-2384),
    /// keyed on the notifications toggle since PaseoUI cannot read the OS status.
    private var testNotificationHint: String {
        notificationsEnabled
            ? "Send a notification using these settings"
            : "Allow notification access before testing"
    }

    private var currentSoundCue: SoundCueLevel {
        SoundCueLevel(rawValue: soundCueLevel) ?? .off
    }

    var body: some View {
        Section {
            ListRow(title: "Agent notifications", systemImage: "bell", accessory: ListRow.Accessory.toggle($notificationsEnabled))
                .panelRow()
                .accessibilityIdentifier("settings.notifications.enabled")
                .onChange(of: notificationsEnabled) { _, enabled in
                    if enabled { notificationActions?.requestPermission() }
                }
            SettingsMenuRow("Sound cue", value: currentSoundCue.title) {
                Picker("Sound cue", selection: $soundCueLevel) {
                    ForEach(SoundCueLevel.allCases, id: \.rawValue) { level in
                        Text(level.title).tag(level.rawValue)
                    }
                }
                .pickerStyle(.inline)
            }
            .accessibilityIdentifier("settings.notifications.soundCue")
            .paseoFeedback(.selection, trigger: soundCueLevel)
            testNotificationRow
        } header: {
            Text("Notifications")
        } footer: {
            Text(
                "Play a cue when a task finishes or is blocked. Local notifications while Paseo is open or recently backgrounded. True push while the app is closed is not available without a relay."
            )
        }

        Section {
            eventRow(
                "Agent needs permission",
                subtitle: "Approvals, plans, and questions",
                isOn: $agentPermission,
                identifier: "agentPermission")
            eventRow(
                "Agent errored",
                subtitle: "When an agent stops with an error",
                isOn: $agentError,
                identifier: "agentError")
            eventRow(
                "Agent finished",
                subtitle: "When an agent completes a turn",
                isOn: $agentFinished,
                identifier: "agentFinished")
            eventRow(
                "Terminal needs input",
                subtitle: "When a terminal command is waiting for input",
                isOn: $terminalNeedsInput,
                identifier: "terminalNeedsInput")
            eventRow(
                "Terminal finished",
                subtitle: "When a terminal command finishes",
                isOn: $terminalFinished,
                identifier: "terminalFinished")
        } header: {
            Text("Events")
        } footer: {
            Text("Each event can notify you separately. Finished turns stay quiet until you turn them on.")
        }
    }

    /// One per-event switch. The master toggle gates every one of them, as upstream disables the
    /// event card when notifications are paused.
    private func eventRow(
        _ title: String, subtitle: String, isOn: Binding<Bool>, identifier: String
    ) -> some View {
        ListRow(title: title, subtitle: subtitle, accessory: ListRow.Accessory.toggle(isOn))
            .panelRow()
            .opacity(notificationsEnabled ? 1.0 : 0.5)
            .disabled(!notificationsEnabled)
            .animation(
                Motion.fade.resolved(reduceMotion: reduceMotion), value: notificationsEnabled)
            .accessibilityIdentifier("settings.notifications.event.\(identifier)")
    }

    /// The test row: the label, the hint and the chip button. The result is an alert, since it
    /// is not visible on screen. The alert hangs off this row, the control that triggers it.
    private var testNotificationRow: some View {
        HStack(spacing: Space.sm) {
            ListRow(title: "Test notification", subtitle: testNotificationHint)
            Button(isSendingTestNotification ? "Sending..." : "Send") {
                sendTestNotification()
            }
            .buttonStyle(.paseoSecondary)
            .disabled(!notificationsEnabled || isSendingTestNotification)
            .padding(.trailing, Space.lg)
            .accessibilityIdentifier("settings.notifications.test")
        }
        .panelRow()
        .alert(
            testNotificationSent == true
                ? "Test notification sent" : "Unable to send test notification",
            item: $testNotificationSent
        ) { _ in
            Button("OK") { testNotificationSent = nil }
        } message: { sent in
            Text(
                sent
                    ? "Paseo handed the notification to the operating system."
                    : "Couldn't send the notification.")
        }
    }

    private func sendTestNotification() {
        guard !isSendingTestNotification else { return }
        isSendingTestNotification = true
        Task {
            let sent = await notificationActions?.sendTestNotification() ?? false
            isSendingTestNotification = false
            testNotificationSent = sent
        }
    }
}
#endif
