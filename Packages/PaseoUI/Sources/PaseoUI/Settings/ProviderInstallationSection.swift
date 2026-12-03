#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Provider detail: the installation contract (installed version, Install link), the provider's
/// update check, and the daemon-owned update with its progress. Needs a host that advertises
/// `features.providerInstallation`; older hosts show nothing.
///
/// Source: `provider-installation-section.tsx` and `provider-installation.tsx`. Versions and
/// update messages are opaque: they are shown as written and never compared.
struct ProviderInstallationSection: View {
    let session: HostSession
    let providerID: String

    @Environment(\.openURL) private var openURL

    private var state: HostSettingsStore.ProviderInstallationPhase {
        session.hostSettings.installationState(for: providerID)
    }
    private var updates: HostSettingsStore.ProviderUpdateCheckPhase {
        session.hostSettings.updateCheckState(for: providerID)
    }
    private var update: HostSettingsStore.ProviderUpdateState {
        session.hostSettings.updateState(for: providerID)
    }
    private var installation: ProviderInstallation? {
        guard case .ready(let installation) = state else { return nil }
        return installation
    }
    private var inspection: ProviderInstallationInspection? {
        installation?.inspection
    }
    private var isInstalled: Bool {
        guard let inspection else { return false }
        if case .installed = inspection { return true }
        return false
    }
    private var isUpdating: Bool {
        update.starting || (update.current?.operation.isRunning ?? false)
    }

    /// Upstream hides the whole section when the host cannot report installations, or when a
    /// working provider declares neither an inspection nor an install link.
    private var isVisible: Bool {
        switch state {
        case .unsupported:
            return false
        case .loading, .failed:
            return true
        case .ready(let installation):
            return installation?.inspection != nil || installation?.installUrl != nil
        }
    }

    var body: some View {
        Group {
            if session.hostSettings.supportsProviderInstallation, isVisible {
                VStack(alignment: .leading, spacing: Space.lg) {
                    SettingsSectionLabel(title: "Installation")
                    RowGroup {
                        installationRow
                        if showsUpdatesRow {
                            RowDivider()
                            updatesRow()
                        }
                        if showsUpdateRun {
                            RowDivider()
                            ProviderUpdateRunRow(
                                update: update.current,
                                starting: update.starting,
                                startError: update.startError,
                                updateURL: url(installation?.updateUrl)
                            )
                        }
                    }
                }
            }
        }
        .task {
            guard session.hostSettings.supportsProviderInstallation else { return }
            // Subscribe before the reads, so an update already running shows its progress and the
            // version never waits on the update check.
            await session.hostSettings.observeProviderUpdate(providerID)
            await session.hostSettings.refreshProviderInstallation(providerID, refresh: false)
        }
        .onDisappear {
            Task { await session.hostSettings.stopObservingProviderUpdate(providerID) }
        }
    }

    // MARK: Version

    @ViewBuilder private var installationRow: some View {
        switch state {
        case .unsupported:
            EmptyView()
        case .loading:
            HStack(spacing: Space.md) {
                Text("Version")
                    .font(.paseo(.body))
                Spacer(minLength: Space.sm)
                ProgressView()
                    .controlSize(.small)
                    .tint(Palette.secondaryInk)
                Text("Checking…")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
            }
            .padding(.horizontal, Space.lg)
            .frame(minHeight: 52)
        case .failed(let message):
            installationFailure(message)
        case .ready(let installation):
            if let inspection = installation?.inspection {
                switch inspection {
                case .installed(let version):
                    versionRow(version)
                case .notInstalled:
                    notInstalledRow(url(installation?.installUrl))
                case .error(let message):
                    installationFailure(message, installURL: url(installation?.installUrl))
                }
            } else if let installURL = url(installation?.installUrl) {
                HStack {
                    installInstructionsLink(installURL)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.lg)
                .frame(minHeight: 52)
            }
        }
    }

    private func versionRow(_ version: String?) -> some View {
        HStack(spacing: Space.md) {
            Text("Version")
                .font(.paseo(.body))
            Spacer(minLength: Space.sm)
            if let version, !version.isEmpty {
                Text(version)
                    .font(.paseo(.code))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings.providers.installation.version")
            } else {
                Text("Installed")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(minHeight: 52)
    }

    private func notInstalledRow(_ installURL: URL?) -> some View {
        HStack(spacing: Space.md) {
            Text("Not installed")
                .font(.paseo(.body))
            Spacer(minLength: Space.sm)
            if let installURL {
                Button("Install") { openURL(installURL) }
                    .buttonStyle(.paseoSecondary)
                    .accessibilityIdentifier("settings.providers.installation.install")
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(minHeight: 52)
    }

    private func installationFailure(_ message: String, installURL: URL? = nil) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("Couldn't check this installation")
                .font(.paseo(.body))
            Text(message.isEmpty ? "The provider did not report a reason." : message)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            if let installURL {
                installInstructionsLink(installURL)
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, 10)
        .frame(minHeight: 52, alignment: .leading)
    }

    private func installInstructionsLink(_ url: URL) -> some View {
        Button {
            openURL(url)
        } label: {
            Text("Install instructions")
                .font(.paseo(.callout, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.paseoPress)
        .accessibilityLabel("Install instructions")
        .accessibilityHint("Opens the provider's install guide")
    }

    // MARK: Updates

    /// Upstream shows the Updates row only when it has something to say: an update to offer, a
    /// check that answered, or a check that failed. A provider that offers no update and is still
    /// checking (or cannot check) keeps the version row alone.
    private var showsUpdatesRow: Bool {
        guard isInstalled || isUpdating else { return false }
        if case .failed = updates { return true }
        if case .ready(.some) = updates { return true }
        return isUpdating
            || installation?.canUpdate == true
            || url(installation?.updateUrl) != nil
    }

    private func updatesRow() -> some View {
        HStack(alignment: .center, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(updatesTitle)
                    .font(.paseo(.body))
                updateCheckSummary
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            updateAction
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 52)
    }

    private var updatesTitle: String {
        guard let check = updateCheck, case .available = check else { return "Updates" }
        return "Update available"
    }

    private var updateCheck: ProviderInstallationUpdateCheck? {
        guard case .ready(let check) = updates else { return nil }
        return check
    }

    @ViewBuilder private var updateCheckSummary: some View {
        switch updates {
        case .hidden:
            EmptyView()
        case .loading:
            HStack(spacing: Space.sm) {
                ProgressView()
                    .controlSize(.small)
                    .tint(Palette.secondaryInk)
                Text("Checking…")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
            }
        case .failed(let message):
            updateCheckFailure(message)
        case .ready(let check):
            switch check {
            case .none:
                EmptyView()
            case .some(.current):
                Text("Up to date")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
            case .some(.available(let versions, let message)):
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(unique(versions), id: \.self) { version in
                        Text(version)
                            .font(.paseo(.code))
                            .foregroundStyle(Palette.secondaryInk)
                            .textSelection(.enabled)
                    }
                    if let message, !message.isEmpty {
                        Text(message)
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            case .some(.unknown(let message)):
                updateCheckFailure(message ?? "")
            case .some(.error(let message)):
                updateCheckFailure(message)
            }
        }
    }

    private func updateCheckFailure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Couldn't check for updates")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
            if !message.isEmpty {
                Text(message)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Update runs the provider's updater; without one, its update guide opens. The button carries
    /// the operation's progress from the tap until it settles.
    @ViewBuilder private var updateAction: some View {
        if isUpdating || installation?.canUpdate == true {
            Button {
                Haptics.light()
                Task { await session.hostSettings.startProviderUpdate(providerID) }
            } label: {
                HStack(spacing: Space.sm) {
                    if isUpdating {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Palette.secondaryInk)
                    }
                    Text(isUpdating ? "Updating…" : "Update")
                }
                .font(.paseo(.callout, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(minHeight: 44)
                .padding(.horizontal, Space.lg)
                .background(Palette.chip, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.paseoPress)
            .disabled(isUpdating)
            .accessibilityLabel(isUpdating ? "Updating provider" : "Update provider")
            .accessibilityIdentifier("settings.providers.installation.update")
        } else if let updateURL = url(installation?.updateUrl) {
            Button("Update instructions") { openURL(updateURL) }
                .buttonStyle(.paseoSecondary)
        }
    }

    /// While the update starts or runs, the Update button holds its progress and the row below
    /// only holds the output so far. A new start clears the previous result.
    private var showsUpdateRun: Bool {
        if update.current?.operation.isRunning == true {
            return !(update.current?.output.isEmpty ?? true)
        }
        // A new start clears the previous result; its own output appears once progress arrives.
        if update.starting { return false }
        if update.startError != nil { return true }
        return update.current != nil
    }

    // MARK: Helpers

    private func url(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        return URL(string: raw)
    }

    /// Versions are opaque; duplicates are dropped without reordering, so each one keys its own
    /// line.
    private func unique(_ versions: [String]) -> [String] {
        var seen = Set<String>()
        return versions.filter { seen.insert($0).inserted }
    }
}
#endif
