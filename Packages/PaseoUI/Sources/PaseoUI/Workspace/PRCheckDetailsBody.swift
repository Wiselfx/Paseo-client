#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// The loaded half of the check-details sheet: output, annotations, failed jobs, pipeline.
struct PRCheckDetailsBody: View {
    let details: CheckoutCheckDetails

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            if let output = details.output, output.hasContent {
                PRCheckDetailSection("Output") {
                    VStack(alignment: .leading, spacing: 6) {
                        if let title = output.title, !title.isEmpty {
                            Text(title)
                                .font(.paseo(.footnote, weight: .medium))
                                .foregroundStyle(Palette.ink)
                        }
                        if let summary = output.summary, !summary.isEmpty {
                            Text(summary)
                                .font(.paseo(.footnote))
                                .foregroundStyle(Palette.secondaryInk)
                        }
                        if let text = output.text, !text.isEmpty {
                            PRCheckLogBlock(text: text)
                        }
                    }
                }
            }
            if !details.annotations.isEmpty {
                PRCheckDetailSection("Annotations") {
                    VStack(spacing: Space.sm) {
                        ForEach(Array(details.annotations.enumerated()), id: \.offset) {
                            _, annotation in
                            PRCheckAnnotationRow(annotation: annotation)
                        }
                    }
                }
            }
            if !details.failedJobs.isEmpty {
                PRCheckDetailSection("Failed jobs") {
                    VStack(spacing: Space.sm) {
                        ForEach(details.failedJobs, id: \.jobId) { job in
                            PRCheckFailedJobRow(job: job)
                        }
                    }
                }
            }
            if let pipeline = details.pipeline {
                PRCheckDetailSection("Pipeline") {
                    PRCheckPipelineBlock(pipeline: pipeline)
                }
            }
            if details.truncated {
                Text("The host cut these details short. Open the check for the full log.")
                    .font(.paseo(.caption2))
                    .foregroundStyle(Palette.tertiaryInk)
            }
        }
    }
}

private extension CheckoutCheckOutput {
    var hasContent: Bool {
        [title, summary, text].contains { value in
            guard let value else { return false }
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}
#endif
