#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// One failed job: its conclusion, a link to the job page and the capped log tail.
struct PRCheckFailedJobRow: View {
    let job: CheckoutCheckJob

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text(job.name)
                    .font(.paseo(.footnote, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(job.conclusion ?? job.status ?? "unknown")
                    .font(.paseo(.caption2, weight: .medium))
                    .foregroundStyle(PRCheckStatus.tone(job.conclusion ?? job.status))
            }
            if let raw = job.url, !raw.isEmpty, let url = URL(string: raw) {
                PRCheckLinkButton(title: "Open job", url: url)
            }
            if let logTail = job.logTail, !logTail.isEmpty {
                PRCheckLogBlock(text: logTail)
            }
            if job.logTruncated == true {
                Text("Log tail truncated to the latest lines.")
                    .font(.paseo(.caption2))
                    .foregroundStyle(Palette.tertiaryInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.sm)
        .background(Palette.chip, in: .rect(cornerRadius: Radius.sm))
    }
}
#endif
