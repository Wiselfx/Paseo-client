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
    /// True while a connect attempt is in flight: the primary action shows a spinner and cannot
    /// fire twice (one attempt at a time, S1).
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
                    descriptionView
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
                    // At accessibility sizes two capsules cannot share a row without
                    // truncating; stack them instead of squeezing.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.md) { actionButtons }
                        VStack(spacing: Space.md) { actionButtons }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    /// A changed connection is the higher-risk case, so it leads with a warning glyph and ink
    /// text instead of the ordinary secondary paragraph.
    @ViewBuilder private var descriptionView: some View {
        if isChangedConnection {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.glyph(.regular))
                    .foregroundStyle(Palette.warning)
                    .accessibilityHidden(true)
                Text(model.description)
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.ink)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(model.description)
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
        }
    }

    private var isChangedConnection: Bool {
        if case .changedConnection = kind { return true }
        return false
    }

    @ViewBuilder private var actionButtons: some View {
        if model.isDestructive {
            primaryButton(destructive: true)
            cancelButton
        } else {
            cancelButton
            primaryButton(destructive: false)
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
        .accessibilityIdentifier("pairing.confirm.connect")
    }
}
#endif
