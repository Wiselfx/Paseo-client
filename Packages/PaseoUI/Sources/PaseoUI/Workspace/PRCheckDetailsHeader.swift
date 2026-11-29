#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// The check-details sheet's top: outcome glyph, name, the status and workflow line, and the
/// link to the check's web page.
struct PRCheckDetailsHeader: View {
    let check: CheckoutPrCheck
    let displayStatus: String
    let linkURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                PRCheckStatusGlyph(status: displayStatus)
                Text(check.name)
                    .font(.paseo(.headline))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
            }
            HStack(spacing: Space.sm) {
                Text(displayStatus.isEmpty ? "Unknown" : displayStatus)
                    .font(.paseo(.caption, weight: .medium))
                    .foregroundStyle(PRCheckStatus.tone(displayStatus))
                if let workflow = check.workflow, !workflow.isEmpty {
                    Text(workflow)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.tertiaryInk)
                        .lineLimit(1)
                }
            }
            if let linkURL {
                PRCheckLinkButton(title: "Open in browser", url: linkURL)
            }
        }
    }
}
#endif
