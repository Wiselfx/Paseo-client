# Paseo patches to SwiftTerm

Base: upstream `migueldeicaza/SwiftTerm` at `92cbebc` ("iOS: keep delete repeating over text the
program wrote", #861), which is 37 commits ahead of the 56d5cb3 pin the app used before. Only
`Sources/SwiftTerm`, the build-info generator/plugin and `swifterm-terminfo` are vendored; the
manifest is trimmed to the Apple library (no Linux/WASM products, no sample apps, no tests).

Each patch is marked `Paseo:` in the source so `grep -rn "Paseo:" Sources` lists them. When one
lands upstream, drop it and move the base.

1. **replace(_:withText:) under marked text** (`iOS/iOSTextInput.swift`). Upstream returned early
   while a composition existed, so a keyboard correction (glide typing, QuickType) was silently
   discarded, the next `unmarkText` committed the stale candidate, and the mirror drifted from the
   screen. A replacement inside the composition is now committed once as the new text; one that
   reaches outside it commits the composition and then edits committed text.
2. **`setRenderingSuspended(_:)` and `redrawNow()`** (`iOS/iOSTerminalView.swift`,
   `Apple/FrameDriver.swift`). A host can stop frame production for a covered terminal (parsing
   continues) and force one repaint of the current screen. `requestRedraw()` is not enough: a
   frame whose snapshot is unchanged asks for no display.
3. **Display link frame-rate range** (`Apple/FrameDriver.swift`): 80...120 Hz, preferred 120.
4. **Edits whose range ends away from the caret** (`iOS/iOSTextInput.swift`,
   `iOS/iOSTerminalView.swift`). The program deletes before its cursor, which the mirror keeps at
   the caret (the space-bar trackpad sends the arrows to keep them together). `replace` and the
   ranged `deleteBackward` counted backspaces for the range but sent them wherever the cursor was,
   so a correction that ended before or after the caret deleted the wrong characters. They now
   move the cursor to the range end with arrow keys first (`sendCursorMove(toOffset:)`), and
   `replace` leaves the caret after the replacement, where the program's cursor is. Nothing extra
   is sent when the range already ends at the caret, so the usual byte sequences are unchanged.
