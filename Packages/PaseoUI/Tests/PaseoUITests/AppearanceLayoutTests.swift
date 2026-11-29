import Foundation
import Testing
@testable import PaseoUI

#if canImport(UIKit)
/// The content-width union upstream stores (`ContentWidthPreset | number`): presets resolve like
/// `resolveContentMaxWidth`, a numeric width is clamped to the legacy 600...4000 schema, and any
/// malformed value falls back to the default column.
@Test func contentWidthResolvesPresetsAndClampsCustom() {
    #expect(ClaudeContentWidth.maxWidth("default") == 820)
    #expect(ClaudeContentWidth.maxWidth("wide") == 1200)
    #expect(ClaudeContentWidth.maxWidth("full") == nil)
    #expect(ClaudeContentWidth.maxWidth("500") == 600)
    #expect(ClaudeContentWidth.maxWidth("900") == 900)
    #expect(ClaudeContentWidth.maxWidth("9999") == 4000)
    #expect(ClaudeContentWidth.maxWidth("nonsense") == 820)
    #expect(ClaudeContentWidth.hint("900") == "Custom width · 900 px")
}

/// Interface size: native default 15, bounds 10...21, scale is size / 15.
@Test func interfaceSizeClampsAndScalesFromNativeDefault() {
    #expect(ClaudeInterfaceSize.clamp(5) == 10)
    #expect(ClaudeInterfaceSize.clamp(30) == 21)
    let suite = UserDefaults(suiteName: "paseo.tests.interfaceSize")!
    suite.removePersistentDomain(forName: "paseo.tests.interfaceSize")
    #expect(ClaudeInterfaceSize.current(suite) == 15)
    #expect(ClaudeInterfaceSize.scale(suite) == 1)
    suite.set(20, forKey: ClaudeInterfaceSize.storageKey)
    #expect(ClaudeInterfaceSize.current(suite) == 20)
    #expect(ClaudeInterfaceSize.scale(suite) == 20.0 / 15.0)
}

/// Code font: trimmed, empty means system default, over-long and control-character values are
/// rejected at the boundary, as are the punctuation and unmatched-quote/escape forms upstream
/// rejects (a field restores the committed value, and a persisted bad value reads as default).
@Test func codeFontSanitizesAtTheBoundary() {
    #expect(ClaudeCodeFont.sanitized("  Menlo  ") == "Menlo")
    #expect(ClaudeCodeFont.sanitized("   ") == "")
    #expect(ClaudeCodeFont.sanitized(String(repeating: "a", count: 201)) == nil)
    #expect(ClaudeCodeFont.sanitized("Bad\u{0007}Name") == nil)
    // Upstream `sanitizeFontFamily`: stylesheet punctuation and unfinished strings/escapes.
    #expect(ClaudeCodeFont.sanitized("Foo;bar") == nil)
    #expect(ClaudeCodeFont.sanitized("Foo{bar}") == nil)
    #expect(ClaudeCodeFont.sanitized("foo(") == nil)
    #expect(ClaudeCodeFont.sanitized("foo/bar") == nil)
    #expect(ClaudeCodeFont.sanitized("'Foo") == nil)
    #expect(ClaudeCodeFont.sanitized("Foo\\") == nil)
    #expect(ClaudeCodeFont.sanitized("\"Foo Bar\"") == "\"Foo Bar\"")
}

/// A persisted malformed family is recovered through the default path (upstream's sanitizer).
@Test func codeFontCurrentTreatsMalformedStorageAsDefault() {
    let suite = UserDefaults(suiteName: "paseo.tests.codeFont")!
    suite.removePersistentDomain(forName: "paseo.tests.codeFont")
    suite.set("'Foo", forKey: ClaudeCodeFont.storageKey)
    #expect(ClaudeCodeFont.current(suite) == "")
    suite.set("  Menlo  ", forKey: ClaudeCodeFont.storageKey)
    #expect(ClaudeCodeFont.current(suite) == "Menlo")
}
#endif
