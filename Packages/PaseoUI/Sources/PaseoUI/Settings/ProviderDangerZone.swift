#if canImport(UIKit)
import SwiftUI

/// Provider detail: the config-owned provider's removal. This row owns the confirmation dialog,
/// attached to the Remove button so it presents from its source; the page owns the request and
/// passes its outcome back as the in-flight state and error.
struct ProviderDangerZone: View {
    let providerLabel: String
    let isRemoving: Bool
    let error: String?
    let onRemove: () -> Void

    @State private var confirmRemove = false

    var body: some View {
        SettingsSectionLabel(title: "Danger zone")
        RowGroup {
            HStack(spacing: Space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remove provider")
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                    Text("Deletes this provider from config.json")
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Space.sm)
                Button {
                    confirmRemove = true
                } label: {
                    Group {
                        if isRemoving {
                            HStack(spacing: Space.sm) {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(Palette.failureInk)
                                Text("Removing…")
                            }
                        } else {
                            Text("Remove")
                        }
                    }
                    .font(.paseo(.callout, weight: .semibold))
                    .foregroundStyle(Palette.failureInk)
                    .frame(minHeight: 44)
                    .padding(.horizontal, Space.lg)
                    .background(Palette.chip, in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .disabled(isRemoving)
                .accessibilityLabel(isRemoving ? "Removing provider" : "Remove provider")
                .accessibilityIdentifier("settings.providers.remove")
                .confirmationDialog(
                    "Remove \(providerLabel)?",
                    isPresented: $confirmRemove,
                    titleVisibility: .visible
                ) {
                    Button("Remove", role: .destructive) { onRemove() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This deletes the provider entry from config.json. It cannot be undone.")
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 52)
            if let error {
                RowDivider()
                InlineBanner(.failure, title: error)
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, 10)
            }
        }
    }
}
#endif
