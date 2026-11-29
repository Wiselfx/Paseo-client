#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One pipeline stage: its name and outcome, then its jobs.
struct PRCheckPipelineStageBlock: View {
    let stage: CheckoutPipelineStage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Space.sm) {
                PRCheckStatusGlyph(status: stage.status)
                Text(stage.name)
                    .font(.paseo(.caption, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .textCase(.uppercase)
                Spacer(minLength: 0)
            }
            ForEach(stage.jobs, id: \.id) { job in
                PRCheckPipelineJobRow(job: job)
            }
        }
    }
}
#endif
