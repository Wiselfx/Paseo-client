#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Provider detail: the daemon's diagnostic log for this provider (or its failure message), and
/// the provider's documentation link when it declares one.
struct ProviderDiagnosticSection: View {
    let diagnostic: HostSettingsStore.ProviderDiagnosticState?
    var docsURL: URL?

    @Environment(\.openURL) private var openURL

    var body: some View {
        SettingsSectionLabel(title: "Troubleshooting")
        RowGroup {
            switch diagnostic {
            case .loading, .none:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).tint(Palette.ink)
                    Text("Running diagnostic…")
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.secondaryInk)
                }
                .padding(.horizontal, Space.lg)
                .frame(minHeight: 52)
            case .ready(let text):
                ProviderDiagnosticPane(text: text, isFailure: false)
            case .failed(let message):
                ProviderDiagnosticPane(text: message, isFailure: true)
            }
            if let docsURL {
                RowDivider()
                Button {
                    openURL(docsURL)
                } label: {
                    HStack(spacing: Space.md) {
                        Text("Docs")
                            .font(.paseo(.body))
                            .foregroundStyle(Palette.ink)
                        Spacer(minLength: Space.sm)
                        Image(systemName: "arrow.up.right")
                            .font(.glyph(.small))
                            .foregroundStyle(Palette.tertiaryInk)
                    }
                    .padding(.horizontal, Space.lg)
                    .frame(minHeight: 52)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Docs")
                .accessibilityHint("Opens the provider's documentation")
                .accessibilityIdentifier("settings.providers.docs")
            }
        }
    }
}
#endif
