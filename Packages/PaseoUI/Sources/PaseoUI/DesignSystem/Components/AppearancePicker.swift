#if canImport(UIKit)
import SwiftUI

/// The appearance ladder (System, Light, Dark, Zinc, Midnight, Claude, Ghostty, Pure black):
/// every choice as a tile previewing its own colours, the current one ringed in
/// `Palette.selection`. Shared by Settings and the welcome appearance sheet.
struct AppearancePicker: View {
    private let identifierPrefix: String

    @AppStorage(ClaudeAppearance.storageKey) private var appearance = ClaudeAppearance.system.rawValue
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Four tiles across a phone, more on a wider window. At accessibility sizes the wider
    /// minimum reflows them to two columns, so a caption wraps instead of shrinking or truncating.
    private var columns: [GridItem] {
        [
            GridItem(
                .adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 144 : 72), spacing: 10)
        ]
    }

    init(identifierPrefix: String = "settings.appearance") {
        self.identifierPrefix = identifierPrefix
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(ClaudeAppearance.pickerOrder, id: \.self) { choice in
                Button {
                    select(choice)
                } label: {
                    VStack(spacing: 7) {
                        AppearanceSwatch(choice: choice)
                            .clipShape(.rect(cornerRadius: Radius.md))
                            .frame(height: 58)
                            .overlay {
                                RoundedRectangle(cornerRadius: Radius.md).stroke(
                                    appearance == choice.rawValue ? Palette.selection : .clear,
                                    lineWidth: 2)
                            }
                        Text(choice.rawValue)
                            .font(.paseo(.caption))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(
                                appearance == choice.rawValue ? Palette.selection : Palette.secondaryInk)
                    }
                }
                .buttonStyle(.paseoPress)
                .accessibilityLabel("\(choice.rawValue) appearance")
                .accessibilityAddTraits(appearance == choice.rawValue ? .isSelected : [])
                .accessibilityIdentifier(identifierPrefix + "." + choice.rawValue)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Theme")
        .paseoFeedback(.selection, trigger: appearance)
    }

    private func select(_ choice: ClaudeAppearance) {
        appearance = choice.rawValue
    }
}

#Preview("Light") {
    AppearancePicker()
        .padding()
        .background(Palette.background)
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    AppearancePicker(identifierPrefix: "welcome.appearance")
        .padding()
        .background(Palette.background)
        .preferredColorScheme(.dark)
}
#endif
