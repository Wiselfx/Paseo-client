#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// One pipeline job: status, name, the allow-failure note and its duration. Opens the job page
/// when it has one.
struct PRCheckPipelineJobRow: View {
    let job: CheckoutPipelineJob

    @Environment(\.openURL) private var openURL

    var body: some View {
        let duration = job.durationSeconds.map { DurationText.short($0) } ?? ""
        let url: URL? = job.url.flatMap { raw in
            guard !raw.isEmpty else { return nil }
            return URL(string: raw)
        }
        Button {
            if let url { openURL(url) }
        } label: {
            HStack(spacing: Space.sm) {
                PRCheckStatusGlyph(status: job.status, failingWhenAllowed: !job.allowFailure)
                Text(job.name)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if job.allowFailure {
                    Text("Allowed to fail")
                        .font(.paseo(.caption2))
                        .foregroundStyle(Palette.tertiaryInk)
                }
                if !duration.isEmpty {
                    Text(duration)
                        .font(.paseo(.codeCaption))
                        .foregroundStyle(Palette.secondaryInk)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(url == nil)
    }
}
#endif
