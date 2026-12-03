#if canImport(UIKit)
import SwiftUI

/// The rename sheet for a saved host. The caller owns the text and decides what saving means.
struct RenameHostSheet: View {
    @Binding private var text: String
    private let initialText: String
    let onSave: () -> Void
    let onClose: () -> Void

    init(text: Binding<String>, onSave: @escaping () -> Void, onClose: @escaping () -> Void) {
        _text = text
        initialText = text.wrappedValue
        self.onSave = onSave
        self.onClose = onClose
    }

    private var canSave: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        SheetScaffold(
            "Rename host", detents: .mediumLarge,
            confirm: SheetConfirm("Save", isEnabled: canSave, identifier: "connect.rename.save") {
                onSave()
            },
            onClose: onClose
        ) {
            // Scrolls so Save stays reachable at accessibility text sizes.
            ScrollView {
                VStack(spacing: 16) {
                    RowGroup {
                        TextField("Label", text: $text)
                            .font(.paseo(.body))
                            .textInputAutocapitalization(.words)
                            .submitLabel(.done)
                            .onSubmit {
                                guard canSave else { return }
                                onSave()
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 52)
                            .accessibilityIdentifier("connect.rename.field")
                    }
                }
                .padding(.top, Space.sm)
            }
            .scrollIndicators(.hidden)
            .sheetDirty(text != initialText)
        }
    }
}
#endif
