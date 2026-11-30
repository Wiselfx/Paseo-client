#if canImport(UIKit)
import SwiftTerm
import UIKit

/// SwiftTerm's view with its Metal renderer switched on, and its keyboard raised in English.
///
/// SwiftTerm draws with CoreGraphics by default; its Metal path rasterises glyphs into an atlas and
/// draws cells as GPU quads, which keeps full-screen TUI repaints (Claude Code, pi, editors) off
/// the CPU. `setUseMetal` needs the view in a window, so it is enabled on the first attach. A
/// device without Metal throws, and the view simply keeps the CoreGraphics renderer.
final class PaseoTerminalSurface: TerminalView {
    /// The terminal that currently holds the hardware keyboard, if any. The shell reads this to
    /// keep the composer's ⌘D / ⇧⌘D (and the shortcuts sheet) out of a focused terminal;
    /// upstream binds all three with `terminal: false`
    /// (`packages/app/src/keyboard/keyboard-shortcuts.ts:1197-1241`, `:969-980`).
    static weak var hardwareKeyboardOwner: PaseoTerminalSurface?

    private var triedMetal = false
    private var observingInputModes = false
    private var observingForeground = false
    private var layoutChosen = false
    /// The page has covered this terminal (a retained tab that is not on screen): it parses, but
    /// does not draw.
    private(set) var isCovered = false

    /// Opens the pane's find bar on Command+F.
    ///
    /// SwiftTerm ignores Command chords (its `pressesBegan` drops them), and iOS has no system
    /// Find for a terminal, so this shortcut would otherwise do nothing. Control+F is left
    /// alone: it still reaches the shell, which is upstream's policy on iOS too
    /// (`getShortcutOs()` reports "mac" for native iOS, so Ctrl+F is the shell's page-down).
    var onFindRequest: (() -> Void)?

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses {
            guard let key = press.key,
                key.charactersIgnoringModifiers.lowercased() == "f",
                key.modifierFlags.contains(.command),
                !key.modifierFlags.contains(.control),
                !key.modifierFlags.contains(.alternate),
                !key.modifierFlags.contains(.shift),
                let request = onFindRequest
            else { continue }
            request()
            return
        }
        super.pressesBegan(presses, with: event)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        observeForeground()
        if !triedMetal {
            triedMetal = true
            try? setUseMetal(true)
        }
        // A surface that joins a window (first mount, a re-parent, a tab coming back) may be
        // holding a frame from before; repaint it whatever the output did meanwhile.
        if !isCovered { redrawNow() }
    }

    /// Covers or uncovers the terminal for the page. A covered terminal keeps parsing, so its state
    /// stays current, but draws nothing; uncovering repaints the screen once, even when no byte of
    /// output arrived while it was covered.
    func setCovered(_ covered: Bool) {
        guard covered != isCovered else { return }
        isCovered = covered
        setRenderingSuspended(covered)
    }

    private func observeForeground() {
        guard !observingForeground else { return }
        observingForeground = true
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(appCameForward),
            name: UIApplication.willEnterForegroundNotification, object: nil)
        center.addObserver(
            self, selector: #selector(appCameForward),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    /// Coming back from the app switcher or the lock screen: show the true screen at once.
    @objc private func appCameForward() {
        guard window != nil, !isCovered else { return }
        redrawNow()
    }

    // The keyboard's own text features have no place in a terminal. SwiftTerm already turns off
    // autocorrection, spell checking and the smart punctuation options; these are the newer
    // traits it does not know about. Inline predictions in particular insert and replace text
    // behind the terminal's back.
    @objc var inlinePredictionType: UITextInlinePredictionType { .no }
    @objc var mathExpressionCompletionType: UITextMathExpressionCompletionType { .no }
    @objc var writingToolsBehavior: UIWritingToolsBehavior { .none }

    /// Raises the keyboard in English whatever layout was last in use. With a Pinyin keyboard the
    /// letters sit in its candidate bar and nothing reaches the shell. The globe key still switches:
    /// once the user has picked a layout, this returns that layout until the keyboard is next
    /// raised. SwiftTerm reads this value for its Korean composition fix.
    override var textInputMode: UITextInputMode? {
        let current = super.textInputMode
        if layoutChosen { return current }
        let english = UITextInputMode.activeInputModes.first { $0.primaryLanguage?.hasPrefix("en") == true }
        return english ?? current
    }

    override func becomeFirstResponder() -> Bool {
        if !observingInputModes {
            observingInputModes = true
            NotificationCenter.default.addObserver(
                self, selector: #selector(layoutChanged),
                name: UITextInputMode.currentInputModeDidChangeNotification, object: nil)
        }
        // Only a real raise starts the layout afresh. SwiftTerm also calls this on a long press and
        // from its context menu while the keyboard is already up, and that must not undo the layout
        // the user just picked.
        if !isFirstResponder { layoutChosen = false }
        let became = super.becomeFirstResponder()
        if became { Self.hardwareKeyboardOwner = self }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned, Self.hardwareKeyboardOwner === self { Self.hardwareKeyboardOwner = nil }
        return resigned
    }

    /// Input-mode changes reach every view, so this acts only while the terminal holds the keyboard.
    @objc private func layoutChanged() {
        guard isFirstResponder else { return }
        layoutChosen = super.textInputMode?.primaryLanguage?.hasPrefix("en") != true
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
#endif
