#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// The GitLab pipeline behind an MR's checks: the pipeline line, then stages and their jobs.
struct PRCheckPipelineBlock: View {
    let pipeline: CheckoutPipeline

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                PRCheckStatusGlyph(status: pipeline.rawStatus ?? pipeline.status)
                Text("Pipeline #\(pipeline.id)")
                    .font(.paseo(.footnote, weight: .medium))
                    .foregroundStyle(Palette.ink)
                if let ref = pipeline.ref, !ref.isEmpty {
                    Text(ref)
                        .font(.paseo(.codeCaption))
                        .foregroundStyle(Palette.tertiaryInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if let raw = pipeline.url, !raw.isEmpty, let url = URL(string: raw) {
                    Button { openURL(url) } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.glyph(.small, weight: .medium))
                            .foregroundStyle(Palette.accentInk)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open pipeline")
                }
            }
            ForEach(Array(pipeline.stages.enumerated()), id: \.offset) { _, stage in
                PRCheckPipelineStageBlock(stage: stage)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.sm)
        .background(Palette.chip, in: .rect(cornerRadius: Radius.sm))
    }
}
#endif
