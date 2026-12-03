#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Terminal: how much scrollback SwiftTerm keeps, what tapping a script's service URL
/// does, and the host's saved terminal launch profiles. Read live by `PaseoTerminalView`.
struct TerminalPage: View {
    let session: HostSession

    /// Shared with `Workspace/PaseoTerminalView.swift`. Default 2,000 lines.
    @AppStorage(PaseoTerminalScrollback.storageKey) private var scrollback =
        PaseoTerminalScrollback.defaultValue
    /// Shared with `Workspace/WorkspaceTerminalsView.swift`. Default `ask` (upstream).
    @AppStorage(ServiceUrlBehavior.storageKey) private var serviceUrlBehavior = ServiceUrlBehavior.ask.rawValue

    /// Shared with `Workspace/PaseoTerminalCoordinator.swift`. Default a soft tap.
    @AppStorage(PaseoTerminalBell.storageKey) private var bell = PaseoTerminalBell.defaultValue.rawValue

    private let options: [(label: String, value: Int)] = [
        ("1,000 lines", 1_000),
        ("2,000 lines", 2_000),
        ("5,000 lines", 5_000),
        ("10,000 lines", 10_000),
    ]

    private var selectedLabel: String {
        options.first { $0.value == scrollback }?.label ?? "2,000 lines"
    }

    private var currentBehavior: ServiceUrlBehavior {
        ServiceUrlBehavior(rawValue: serviceUrlBehavior) ?? .ask
    }

    private var currentBell: PaseoTerminalBell {
        PaseoTerminalBell(rawValue: bell) ?? .soft
    }

    var body: some View {
        PageList {
            Section {
                SettingsMenuRow("Scrollback", value: selectedLabel) {
                    Picker("Scrollback", selection: $scrollback) {
                        ForEach(options, id: \.value) { option in
                            Text(option.label).tag(option.value)
                        }
                    }
                    .pickerStyle(.inline)
                }
                .accessibilityIdentifier("settings.terminal.scrollback")
                .paseoFeedback(.selection, trigger: scrollback)
                SettingsMenuRow(
                    "Clicking a script's service URL", value: currentBehavior.label
                ) {
                    Picker("Clicking a script's service URL", selection: $serviceUrlBehavior) {
                        ForEach(ServiceUrlBehavior.allCases, id: \.self) { option in
                            Text(option.label).tag(option.rawValue)
                        }
                    }
                    .pickerStyle(.inline)
                }
                .accessibilityIdentifier("settings.terminal.serviceUrls")
                .paseoFeedback(.selection, trigger: serviceUrlBehavior)
                SettingsMenuRow("When a program rings the bell", value: currentBell.label) {
                    Picker("When a program rings the bell", selection: $bell) {
                        ForEach(PaseoTerminalBell.allCases, id: \.self) { option in
                            Text(option.label).tag(option.rawValue)
                        }
                    }
                    .pickerStyle(.inline)
                }
                .accessibilityIdentifier("settings.terminal.bell")
                .paseoFeedback(.selection, trigger: bell)
            } header: {
                PageSectionHeader("Terminal")
            } footer: {
                Text("Applies to new and already-open terminal views on this device.")
            }
            TerminalProfilesSection(session: session)
        }
        .inlinePageTitle("Terminal")
        .refreshable { await session.hostSettings.load() }
    }
}
#endif
