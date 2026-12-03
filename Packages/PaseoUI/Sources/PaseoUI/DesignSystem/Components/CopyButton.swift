#if canImport(UIKit)
import SwiftUI

/// A 44 pt copy affordance: the symbol becomes a checkmark for two seconds, with a selection
/// haptic.
struct CopyButton: View {
    private let text: String
    private let label: String

    @State private var showingCheck = false
    /// Counts taps: a second copy while "Copied" shows still restarts the wait and fires its
    /// haptic, where a Bool trigger would swallow it.
    @State private var copies = 0

    init(text: String, label: String = "Copy") {
        self.text = text
        self.label = label
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: copy) {
            Image(systemName: showingCheck ? "checkmark" : "doc.on.doc")
                .font(.glyph(.regular, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.paseoPress)
        .accessibilityLabel(showingCheck ? "Copied" : label)
        // Keyed by the tap count: a later copy cancels the earlier wait, so it never resets early,
        // and the task cancels with the view.
        .task(id: copies) {
            guard copies > 0 else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.feedback.resolved(reduceMotion: reduceMotion)) {
                showingCheck = false
            }
        }
        .paseoFeedback(.light, trigger: copies)
    }

    private func copy() {
        Clipboard.copy(text)
        withAnimation(Motion.feedback.resolved(reduceMotion: reduceMotion)) {
            showingCheck = true
        }
        copies += 1
    }
}

#Preview("Light") {
    HStack {
        CopyButton(text: "hello")
        CopyButton(text: "hello", label: "Copy path")
    }
    .padding()
    .background(Palette.background)
    .preferredColorScheme(.light)
}

#Preview("Dark") {
    CopyButton(text: "hello")
        .padding()
        .background(Palette.background)
        .preferredColorScheme(.dark)
}
#endif
