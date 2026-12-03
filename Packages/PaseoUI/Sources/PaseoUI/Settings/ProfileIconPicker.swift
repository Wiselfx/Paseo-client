#if canImport(UIKit)
import SwiftUI

/// The icon grid: a fixed registry, five across, with a None cell that draws the default. Mirrors
/// upstream's appearance field.
struct ProfileIconPicker: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: Space.sm), count: 5)

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: Space.sm) {
                    cell(key: "", symbol: "star", label: "None")
                    ForEach(ProfileIcon.all) { icon in
                        cell(key: icon.key, symbol: icon.symbol, label: icon.label)
                    }
                }
                .padding(Space.lg)
            }
            .background(Palette.background)
            .navigationTitle("Icon")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("settings.profiles.icon.done")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Palette.background)
    }

    private func cell(key: String, symbol: String, label: String) -> some View {
        Button {
            selection = key
        } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.glyph(.large))
                Text(label)
                    .font(.paseo(.caption2))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 60)
            .background(Palette.chip, in: .rect(cornerRadius: Radius.sm, style: .continuous))
            .overlay {
                if selection == key {
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(Palette.selection, lineWidth: 2)
                }
            }
        }
        .buttonStyle(PaseoCardButtonStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(label)
        .accessibilityAddTraits(selection == key ? .isSelected : [])
    }
}
#endif
