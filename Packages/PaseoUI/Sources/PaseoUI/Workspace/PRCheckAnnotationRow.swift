#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// One annotation: its file position, level pill, title and message.
struct PRCheckAnnotationRow: View {
    let annotation: CheckoutCheckAnnotation

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Space.sm) {
                Text(location)
                    .font(.paseo(.codeCaption))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if let level = annotation.annotationLevel, !level.isEmpty {
                    Text(level.capitalized)
                        .font(.paseo(.caption2, weight: .medium))
                        .foregroundStyle(PRCheckStatus.tone(level, unknown: Palette.secondaryInk))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            PRCheckStatus.tone(level, unknown: Palette.secondaryInk).opacity(0.12),
                            in: .capsule)
                }
            }
            if let title = annotation.title, !title.isEmpty {
                Text(title)
                    .font(.paseo(.footnote, weight: .medium))
                    .foregroundStyle(Palette.ink)
            }
            if let message = annotation.message, !message.isEmpty {
                Text(message)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
            }
            if let rawDetails = annotation.rawDetails, !rawDetails.isEmpty {
                Text(rawDetails)
                    .font(.paseo(.codeCaption))
                    .foregroundStyle(Palette.tertiaryInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.sm)
        .background(Palette.chip, in: .rect(cornerRadius: Radius.sm))
    }

    /// `path:start-end`, or the path alone when the annotation names no range.
    private var location: String {
        guard let path = annotation.path, !path.isEmpty else { return "Unknown location" }
        switch (annotation.startLine, annotation.endLine) {
        case let (start?, end?) where start != end:
            return "\(path):\(start)-\(end)"
        case let (start?, _):
            return "\(path):\(start)"
        default:
            return path
        }
    }
}
#endif
