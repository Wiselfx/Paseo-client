#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One check: its outcome glyph, name, workflow and duration. Drills into the host-fetched
/// output, annotations and failed job logs when the host supports it; otherwise opens the
/// check's page. The context menu adds it to the chat.
struct PRCheckRow: View {
    let check: CheckoutPrCheck
    let status: CheckoutPrStatus
    let checkout: CheckoutStore

    @Environment(\.openURL) private var openURL
    @Environment(\.mentionInChat) private var mentionInChat
    @State private var showsDetails = false

    private var canShowDetails: Bool {
        checkout.canLoadCheckDetails(for: check, in: status)
    }

    private var checkURL: URL? {
        guard let raw = check.url, !raw.isEmpty, let url = URL(string: raw) else { return nil }
        return url
    }

    var body: some View {
        let failing = PRCheckStatus.isFailing(check.status)
        let passing = PRCheckStatus.isPassing(check.status)
        Button(action: activate) {
            HStack(spacing: 10) {
                Image(systemName: passing ? "checkmark.circle.fill" : failing ? "xmark.circle.fill" : "circle.dashed")
                    .font(.glyph(.regular, weight: .medium))
                    .foregroundStyle(passing ? Palette.successInk : failing ? Palette.failureInk : Palette.warning)
                VStack(alignment: .leading, spacing: 1) {
                    Text(check.name)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if let workflow = check.workflow, !workflow.isEmpty {
                        Text(workflow)
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.tertiaryInk)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let duration = check.duration, !duration.isEmpty {
                    Text(duration)
                        .font(.paseo(.codeCaption))
                        .foregroundStyle(Palette.secondaryInk)
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!canShowDetails && checkURL == nil)
        .accessibilityLabel("Check \(check.name), \(check.status)")
        .sheet(isPresented: $showsDetails) {
            PRCheckDetailsSheet(check: check, status: status, checkout: checkout)
        }
        .contextMenu {
            if canShowDetails {
                Button("Check details") { showsDetails = true }
            }
            if let checkURL {
                Button("Open in browser") { openURL(checkURL) }
            }
            if let mentionInChat {
                Button("Add to chat") {
                    mentionInChat(PRTimelineText.excerpt(check: check, prNumber: status.number ?? 0))
                }
            }
        }
    }

    private func activate() {
        if canShowDetails {
            showsDetails = true
        } else if let checkURL {
            openURL(checkURL)
        }
    }
}
#endif
