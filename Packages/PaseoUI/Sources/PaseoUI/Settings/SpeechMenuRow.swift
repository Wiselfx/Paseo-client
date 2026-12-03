#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// A title and the current value as a menu button (OpenAI model, voice). The menu holds an
/// inline `Picker`, so the system marks the selected option and VoiceOver announces it.
struct SpeechMenuRow: View {
    let title: String
    let options: [SpeechModelOption]
    @Binding var selection: String

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: Space.md) {
                Text(title)
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: Space.sm)
                HStack(spacing: 5) {
                    Text(visibleSelection)
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.tertiaryInk)
                }
            }
            .padding(.horizontal, Space.lg)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(.rect)
        }
        .accessibilityLabel("\(title), currently \(visibleSelection)")
        .paseoFeedback(.selection, trigger: selection)
    }

    private var visibleSelection: String {
        options.first { $0.value == selection }?.label ?? selection
    }
}
#endif
