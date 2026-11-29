import Foundation
import Highlighter
#if canImport(UIKit)
import UIKit
#endif

/// The pure parts of highlighting, shared by the actor and the main-actor facade the Mac tests use.
enum CodeHighlightCore {
    /// Extensions and aliases → the names `Highlighter.supportedLanguages()` reports. hljs
    /// resolves aliases inside `highlight`, but its language list holds only canonical names, so a
    /// raw extension would fail the support gate. Anything absent is passed through (a canonical
    /// name, or an unknown one the caller's gate then rejects).
    private static let languageAliases: [String: String] = [
        // Scripts and shorthands.
        "py": "python", "js": "javascript", "mjs": "javascript", "cjs": "javascript",
        "jsx": "javascript", "ts": "typescript", "tsx": "typescript", "rb": "ruby",
        "rbw": "ruby", "rake": "ruby", "gemspec": "ruby", "ru": "ruby", "jbuilder": "ruby",
        "podspec": "ruby", "thor": "ruby", "rs": "rust", "c++": "cpp", "c#": "csharp",
        "cs": "csharp", "kt": "kotlin", "kts": "kotlin", "sc": "scala", "ex": "elixir",
        "exs": "elixir", "pl": "perl", "pm": "perl", "ps1": "powershell",
        "psm1": "powershell", "psd1": "powershell", "sh": "bash", "zsh": "bash",
        // Headers and Objective-C. `m` and `mm` are aliases of Mercury/Objective-C in hljs, which
        // is not what a C-family source file means.
        "h": "cpp", "hh": "cpp", "hpp": "cpp", "hxx": "cpp", "cc": "cpp", "cxx": "cpp",
        "m": "objectivec", "mm": "objectivec",
        // Markup, data and config.
        "html": "xml", "htm": "xml", "yml": "yaml", "md": "markdown", "mdx": "markdown",
        "toml": "ini", "conf": "properties", "proto": "protobuf",
        // Documents.
        "tex": "latex", "sty": "latex", "cls": "latex",
        // Patch files.
        "patch": "diff",
    ]

    /// Exact file names that identify a language on their own, as upstream's `languagesByFilename`.
    private static let rubyFileNames: Set<String> = [
        "Gemfile", "Rakefile", "Guardfile", "Capfile", "Podfile", "Vagrantfile", "Brewfile",
        "Berksfile", "Thorfile", "Fastfile", "Appfile", "Dangerfile",
    ]

    /// highlight.js names differ from fenced-code tags; anything else is passed through.
    static func canonicalLanguage(_ language: String?) -> String? {
        guard
            let name = language?.split(whereSeparator: { $0.isWhitespace }).first?.lowercased(),
            !name.isEmpty
        else { return nil }
        return languageAliases[name] ?? name
    }

    /// The highlighter language for a file path. The whole name wins for files whose name, not
    /// suffix, identifies them — Dockerfile, CMakeLists.txt and the Ruby build scripts — then the
    /// lowercased extension is mapped to a canonical hljs name. Nil when there is no extension.
    static func language(forFile path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        let lowercasedName = name.lowercased()
        if lowercasedName == "dockerfile" || lowercasedName.hasPrefix("dockerfile.") {
            return "dockerfile"
        }
        if name == "CMakeLists.txt" { return "cmake" }
        if rubyFileNames.contains(name) { return "ruby" }
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return nil }
        return canonicalLanguage(ext)
    }

    /// Token foreground colors only: SwiftUI owns font, spacing, selection and the card background.
    /// Nil when the engine can't color this source or the output would not round-trip exactly.
    static func colorized(
        source: String, canonical: String, engine: Highlighter
    ) -> NSAttributedString? {
        guard let colored = engine.highlight(source, as: canonical), colored.string == source
        else { return nil }
        let result = NSMutableAttributedString(string: source)
        colored.enumerateAttributes(in: NSRange(location: 0, length: colored.length)) {
            attributes, range, _ in
            if let color = attributes[.foregroundColor] {
                result.addAttribute(.foregroundColor, value: color, range: range)
            }
        }
        return NSAttributedString(attributedString: result)
    }
}
