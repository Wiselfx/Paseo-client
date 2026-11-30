#if canImport(UIKit)
import SwiftTerm
import UIKit

/// The 16 ANSI colours the emulator paints with, one set per scheme, from upstream's
/// `lightTerminalAnsi` / `darkTerminalAnsi` (packages/app/src/styles/theme.ts) with the zinc
/// tint's black and bright black. SwiftTerm's own default is the xterm palette, built for a dark
/// canvas: on the light panel its yellow, cyan and bright colours wash out.
enum PaseoTerminalPalette {
    static let light: [SwiftTerm.Color] = [
        "#1a1a1e", "#dc2626", "#16a34a", "#ca8a04", "#2563eb", "#9333ea", "#0891b2", "#ffffff",
        "#3f3f46", "#ef4444", "#22c55e", "#f59e0b", "#3b82f6", "#a855f7", "#06b6d4", "#fafafa",
    ].map(color)

    static let dark: [SwiftTerm.Color] = [
        "#131316", "#e07070", "#5dba80", "#d4a44a", "#6a9de0", "#b07ad0", "#4aabb8", "#d4d4d8",
        "#3f3f46", "#e89090", "#7ecf9a", "#e0be6e", "#8ab4e8", "#c49ae0", "#6ec2cc", "#f0f0f2",
    ].map(color)

    static func colors(for style: UIUserInterfaceStyle) -> [SwiftTerm.Color] {
        style == .dark ? dark : light
    }

    /// `#rrggbb` to SwiftTerm's 16-bit-per-channel colour.
    private static func color(_ hex: String) -> SwiftTerm.Color {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        func channel(_ shift: UInt32) -> UInt16 { UInt16((value >> shift) & 0xff) * 257 }
        return SwiftTerm.Color(red: channel(16), green: channel(8), blue: channel(0))
    }
}
#endif
