#if canImport(UIKit)
import SwiftUI

/// Provider detail: the config-owned provider's removal. The page owns the confirmation dialog
/// and the request, so this row only reports its in-flight state and error.
struct ProviderDangerZone: View {
    let isRemoving: Bool
    let error: String?
    let onRemove: () -> Void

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
                Button(action: onRemove) {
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
