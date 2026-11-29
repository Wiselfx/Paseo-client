#if canImport(UIKit)
import Foundation

/// The profile icon registry. A profile stores a stable key, not a glyph, so every client draws
/// the same icon and an unknown key falls back to the provider mark instead of the raw string.
/// Source: `packages/app/src/agent-profiles/internal/profile-appearance.ts`.
struct ProfileIcon: Identifiable, Hashable {
    let key: String
    let symbol: String
    let label: String

    var id: String { key }

    /// Order groups related icons, the way the upstream five-across grid does.
    static let all: [ProfileIcon] = [
        ProfileIcon(key: "code", symbol: "chevron.left.forwardslash.chevron.right", label: "Code"),
        ProfileIcon(key: "terminal", symbol: "terminal", label: "Terminal"),
        ProfileIcon(key: "bug", symbol: "ant", label: "Bug"),
        ProfileIcon(key: "wrench", symbol: "wrench.and.screwdriver", label: "Wrench"),
        ProfileIcon(key: "hammer", symbol: "hammer", label: "Hammer"),

        ProfileIcon(key: "flask", symbol: "flask", label: "Flask"),
        ProfileIcon(key: "testTube", symbol: "testtube.2", label: "Test tube"),
        ProfileIcon(key: "microscope", symbol: "microscope", label: "Microscope"),
        ProfileIcon(key: "search", symbol: "magnifyingglass", label: "Search"),
        ProfileIcon(key: "eye", symbol: "eye", label: "Eye"),

        ProfileIcon(key: "palette", symbol: "paintpalette", label: "Palette"),
        ProfileIcon(key: "feather", symbol: "feather", label: "Feather"),
        ProfileIcon(key: "pencil", symbol: "pencil", label: "Pencil"),
        ProfileIcon(key: "fileText", symbol: "doc.text", label: "Text file"),
        ProfileIcon(key: "book", symbol: "book", label: "Book"),

        ProfileIcon(key: "rocket", symbol: "rocket", label: "Rocket"),
        ProfileIcon(key: "package", symbol: "shippingbox", label: "Package"),
        ProfileIcon(key: "boxes", symbol: "square.stack.3d.up", label: "Boxes"),
        ProfileIcon(key: "server", symbol: "server.rack", label: "Server"),
        ProfileIcon(key: "database", symbol: "cylinder", label: "Database"),

        ProfileIcon(key: "cpu", symbol: "cpu", label: "CPU"),
        ProfileIcon(key: "cloud", symbol: "cloud", label: "Cloud"),
        ProfileIcon(key: "globe", symbol: "globe", label: "Globe"),
        ProfileIcon(key: "gitBranch", symbol: "arrow.triangle.branch", label: "Git branch"),
        ProfileIcon(key: "layers", symbol: "square.3.layers.3d", label: "Layers"),

        ProfileIcon(key: "compass", symbol: "location.north.circle", label: "Compass"),
        ProfileIcon(key: "brain", symbol: "brain.head.profile", label: "Brain"),
        ProfileIcon(key: "sparkles", symbol: "sparkles", label: "Sparkles"),
        ProfileIcon(key: "shield", symbol: "shield", label: "Shield"),
    ]

    /// Nil for an unchanged or unknown key, so both draw the default.
    static func resolve(_ key: String?) -> ProfileIcon? {
        guard let key, !key.isEmpty else { return nil }
        return all.first { $0.key == key }
    }
}
#endif
