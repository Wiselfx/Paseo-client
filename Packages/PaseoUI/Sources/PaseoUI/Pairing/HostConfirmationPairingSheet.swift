#if canImport(UIKit)
import PaseoStore
import SwiftUI

// MARK: - Confirmation

/// The pairing link confirmation. A new host and a changed route show the ordinary card; a
/// changed daemon key shows "Host identity changed" with both fingerprints and a destructive
/// "Replace host identity" action. Exact-match links never reach here.
public struct HostConfirmationPairingSheet: View {
    public let offer: ConnectionOffer
    public let kind: HostConfirmationKind
    /// True while a connect attempt is in flight: the primary action is disabled (one attempt
    /// at a time, S1), with a spinner in place of the label.
    public var isAttempting: Bool
    public var onConnect: () -> Void

    public init(
        offer: ConnectionOffer, kind: HostConfirmationKind, isAttempting: Bool = false,
        onConnect: @escaping () -> Void
    ) {
        self.offer = offer
        self.kind = kind
        self.isAttempting = isAttempting
        self.onConnect = onConnect
    }
    @Environment(\.dismiss) private var dismiss

    private var model: HostConfirmationSheetModel {
        HostConfirmationSheetModel(offer: offer, kind: kind)
    }

    public var body: some View {
        SheetScaffold(model.title, detents: .large) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(model.description)
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.secondaryInk)
                    RowGroup {
                        ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 {
                                RowDivider()
                            }
                            HostConfirmationDetailRow(label: row.label, value: row.value)
                        }
                    }
                    if let note = model.note {
                        Text(note)
                            .font(.paseo(.callout))
                            .foregroundStyle(Palette.secondaryInk)
                    }
                    HStack(spacing: 10) {
                        if model.isDestructive {
                            primaryButton(destructive: true)
                            cancelButton
                        } else {
                            cancelButton
                            primaryButton(destructive: false)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var cancelButton: some View {
        Button("Cancel") { dismiss() }
            .font(.paseo(.callout, weight: .medium))
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("pairing.confirm.cancel")
    }

    private func primaryButton(destructive: Bool) -> some View {
        let style: PrimaryButtonStyle =
            destructive
            ? .paseoDestructive(isWorking: isAttempting)
            : .paseoPrimary(isWorking: isAttempting)
        return Button {
            onConnect()
        } label: {
            Text(model.primaryTitle)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(style)
        .disabled(isAttempting)
        .accessibilityIdentifier("pairing.confirm.connect")
    }
}
#endif
