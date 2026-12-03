#if canImport(UIKit)
import SwiftUI

// MARK: - Paste

/// Paste a pairing link: `PasteButton` (no pasteboard prompt) or a text field, through the
/// same offer parser as scan. The link is never logged.
public struct PastePairingSheet: View {
    /// A failure from the last attempt (parse or connect), shown when the paste step is
    /// re-presented with the error (S6).
    public var error: String?
    /// True while the accepted payload is connecting: Connect spins and cannot fire twice.
    public var isAttempting: Bool
    /// Called once with the accepted raw payload, already trimmed.
    public var onPasted: (String) -> Void

    public init(error: String? = nil, isAttempting: Bool = false, onPasted: @escaping (String) -> Void) {
        self.error = error
        self.isAttempting = isAttempting
        self.onPasted = onPasted
    }

    @State private var text = ""
    @State private var invalid = false

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A paste writes `text` directly, so the message the paste produced survives its own write;
    /// typing goes through this binding so any edit clears the stale message.
    private var fieldText: Binding<String> {
        Binding(
            get: { text },
            set: { newValue in
                text = newValue
                if invalid { invalid = false }
            })
    }

    public var body: some View {
        SheetScaffold("Paste pairing link", detents: .large) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Treat this pairing link like a password. Anyone with it can access this host.")
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                    // Prompt-free PasteButton (system label): reads the pasteboard on tap.
                    PasteButton(payloadType: String.self, onPaste: acceptPasted)
                    .font(.paseo(.callout, weight: .medium))
                    .buttonStyle(.bordered)
                    .disabled(isAttempting)
                    .accessibilityIdentifier("pairing.paste.button")
                    TextField("Pairing link", text: fieldText)
                        .font(.paseo(.body))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .frame(minHeight: 48)
                        .background(Palette.chip, in: .rect(cornerRadius: Radius.md))
                        .onSubmit { submit() }
                        .accessibilityIdentifier("pairing.paste.field")
                    Button {
                        submit()
                    } label: {
                        Text("Connect").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.paseoPrimary(isWorking: isAttempting))
                    .disabled(trimmed.isEmpty)
                    .accessibilityIdentifier("pairing.paste.connect")
                    if invalid {
                        InlineBanner(
                            .failure, title: "That link doesn't look right.",
                            systemImage: "exclamationmark.triangle")
                    } else if let error {
                        InlineBanner(
                            .failure, title: error,
                            systemImage: "exclamationmark.triangle")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .onChange(of: invalid) { _, isInvalid in
            if isInvalid {
                AccessibilityNotification.Announcement("That link doesn't look right.").post()
            }
        }
        .onChange(of: isAttempting) { wasAttempting, attempting in
            if wasAttempting, !attempting, let error {
                AccessibilityNotification.Announcement(error).post()
            }
        }
    }

    private func acceptPasted(_ strings: [String]) {
        text = strings.first ?? ""
        invalid = false
        submit()
    }

    private func submit() {
        guard !isAttempting, !trimmed.isEmpty, PairingLink.looksValid(trimmed) else {
            invalid = true
            return
        }
        onPasted(trimmed)
    }
}
#endif
