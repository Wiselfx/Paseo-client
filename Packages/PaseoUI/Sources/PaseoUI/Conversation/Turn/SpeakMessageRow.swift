#if canImport(UIKit)
import SwiftUI

/// What the agent said aloud through the `speak` tool, drawn as a message rather than a tool
/// badge: a muted mic and "Spoke" over the words (upstream `components/message.tsx`
/// `SpeakMessage`, `agent-stream/view.tsx` speak branch).
struct SpeakMessageRow: View {
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Image(systemName: "mic")
                    .font(.glyph(.small))
                    .foregroundStyle(Palette.secondaryInk)
                    .accessibilityHidden(true)
                Text("Spoke")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
            }
            Text(message)
                .font(.paseo(.body))
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Read as one element: "Spoke, <what the agent said>".
        .accessibilityElement(children: .combine)
    }
}
#endif
