#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Provider detail: the update's result and the updater output so far. While the update runs the
/// row holds only the output; the Update button carries the progress. A refused start shows the
/// host's reason instead.
///
/// Source: `provider-installation-section.tsx` `UpdateRunRow`.
struct ProviderUpdateRunRow: View {
    let update: ProviderInstallationUpdate?
    let starting: Bool
    let startError: String?
    let updateURL: URL?

    @Environment(\.openURL) private var openURL

    private let bottomID = "provider-update-bottom"

    private var isUpdating: Bool {
        starting || (update?.operation.isRunning ?? false)
    }

    /// Refused results carry no output: the previous update's output belongs to the old start.
    /// While the start request is in flight, only a running successor's output shows.
    private var output: String {
        guard startError == nil else { return "" }
        if starting, update?.operation.isRunning != true { return "" }
        return (update?.output ?? []).map(\.text).joined()
    }

    private var title: String? {
        if isUpdating { return nil }
        // A refused start is a failed update, not a heading-less error: upstream still shows
        // "Update failed" above the host's reason.
        if startError != nil { return "Update failed" }
        guard let update else { return nil }
        return update.operation.isSucceeded ? "Updated" : "Update failed"
    }

    private var message: String? {
        if let startError { return startError }
        guard let update, !update.operation.isRunning else { return nil }
        return update.operation.message
    }

    private var showsInstructions: Bool {
        guard let updateURL, !updateURL.absoluteString.isEmpty else { return false }
        if startError != nil { return true }
        guard let update else { return false }
        return !update.operation.isRunning && !update.operation.isSucceeded
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if let title {
                Text(title)
                    .font(.paseo(.body))
                    .accessibilityIdentifier("settings.providers.installation.updateStatus")
            }
            if let message, !message.isEmpty {
                Text(message)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("settings.providers.installation.updateMessage")
            }
            if !output.isEmpty {
                outputView
            }
            if showsInstructions, let updateURL {
                Button("Update instructions") { openURL(updateURL) }
                    .buttonStyle(.paseoSecondary)
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, 10)
        .accessibilityIdentifier("settings.providers.installation.updateRun")
    }

    private var outputView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if update?.truncated == true {
                        Text("Earlier output was dropped.")
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                    }
                    Text(output)
                        .font(.paseo(.codeCaption))
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear
                        .frame(height: 1)
                        .id(bottomID)
                }
                .padding(10)
            }
            .frame(maxHeight: 240)
            .background(Palette.background, in: .rect(cornerRadius: Radius.group))
            .onAppear { proxy.scrollTo(bottomID, anchor: .bottom) }
            .onChange(of: output) { proxy.scrollTo(bottomID, anchor: .bottom) }
            .accessibilityIdentifier("settings.providers.installation.updateOutput")
        }
    }
}
#endif
