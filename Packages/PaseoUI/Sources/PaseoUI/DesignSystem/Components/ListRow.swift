#if canImport(UIKit)
import SwiftUI

/// A standard list row: an optional leading glyph, title and subtitle, and one trailing
/// accessory. Rows with an action get a `PressableRowStyle` button; a toggle row without an
/// action is one `Toggle` over the whole row, as in Settings.
struct ListRow: View {
    enum Accessory {
        case none
        case chevron
        /// An optional value and the push chevron, both inside the row's own padding. A
        /// `NavigationLink`'s system chevron sits at the cell edge, out of line with the value
        /// text and the separators; `PageLink` uses this instead.
        case disclosure(String?)
        case checkmark(Bool)
        /// A neutral tag beside the selection checkmark, for a row that is both tagged (a folded
        /// older model) and, when it is the current selection, checked.
        case checkmarkAndBadge(Bool, String)
        case value(String)
        /// A path or URL: one line, truncated in the middle so the file name stays visible.
        case path(String)
        case toggle(Binding<Bool>)
        case badge(String)
        case progress
    }

    private let title: String
    private let subtitle: String?
    private let systemImage: String?
    private let accessory: Accessory
    private let titleLines: Int?
    private let subtitleLines: Int?
    private let subtitleTruncation: Text.TruncationMode
    /// An extra trailing control (an info button, say) kept inside the row's button label.
    private let trailing: AnyView?
    private let action: (() -> Void)?

    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        accessory: Accessory = .none,
        titleLines: Int? = nil,
        subtitleLines: Int? = nil,
        subtitleTruncation: Text.TruncationMode = .tail,
        action: (() -> Void)? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.accessory = accessory
        self.titleLines = titleLines
        self.subtitleLines = subtitleLines
        self.subtitleTruncation = subtitleTruncation
        self.trailing = nil
        self.action = action
    }

    init<Trailing: View>(
        title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        accessory: Accessory = .none,
        titleLines: Int? = nil,
        subtitleLines: Int? = nil,
        subtitleTruncation: Text.TruncationMode = .tail,
        @ViewBuilder trailing: () -> Trailing,
        action: (() -> Void)? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.accessory = accessory
        self.titleLines = titleLines
        self.subtitleLines = subtitleLines
        self.subtitleTruncation = subtitleTruncation
        self.trailing = AnyView(trailing())
        self.action = action
    }

    var body: some View {
        if let action {
            Button(action: action) {
                row
            }
            .buttonStyle(.paseoRow)
            .accessibilityElement(children: .combine)
            // The checkmark is hidden from VoiceOver, so the selected state is announced instead.
            .accessibilityAddTraits(isChecked ? .isSelected : [])
        } else if case .toggle(let isOn) = accessory {
            // The whole row is the switch, so VoiceOver reads one labelled element and a tap
            // anywhere on the row flips it, as a Settings row does.
            Toggle(isOn: isOn) {
                content(includeAccessory: false)
                    .padding(.leading, Space.lg)
                    .padding(.vertical, Space.md)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .toggleStyle(.switch)
            .tint(Palette.toggleTint)
            .padding(.trailing, Space.lg)
            .alignmentGuide(.listRowSeparatorLeading) { [titleLeading] _ in titleLeading }
        } else {
            row
        }
    }

    private var row: some View {
        content(includeAccessory: true)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 44)
            .contentShape(.rect)
            // The separator starts under the title, not under the icon (D3 §2).
            .alignmentGuide(.listRowSeparatorLeading) { [titleLeading] _ in titleLeading }
    }

    private func content(includeAccessory: Bool) -> some View {
        HStack(spacing: Space.md) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.glyph(.regular, weight: .light))
                    .foregroundStyle(Palette.tertiaryInk)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading)
                    .lineLimit(titleLines)
                if let subtitle {
                    Text(subtitle)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .multilineTextAlignment(.leading)
                        .lineLimit(subtitleLines)
                        .truncationMode(subtitleTruncation)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let trailing {
                trailing
            }
            if includeAccessory {
                ListRowAccessoryView(accessory: accessory)
            }
        }
    }

    private var isChecked: Bool {
        switch accessory {
        case .checkmark(true), .checkmarkAndBadge(true, _): true
        default: false
        }
    }

    /// Where the title starts: past the glyph and its gap when the row has one.
    private var titleLeading: CGFloat {
        systemImage == nil ? Space.lg : Space.lg + 24 + Space.md
    }
}

#Preview("Light") {
    VStack(spacing: 0) {
        ListRow(title: "Title", subtitle: "Subtitle line", systemImage: "person")
        ListRow(title: "Chevron row", systemImage: "folder", accessory: .chevron, action: {})
        ListRow(title: "Disclosure", systemImage: "folder", accessory: .disclosure("Light"), action: {})
        ListRow(title: "Checkmark", accessory: .checkmark(true), action: {})
        ListRow(title: "Value", accessory: .value("12 KB"), action: {})
        ListRow(title: "Path", accessory: .path("~/dev/Paseo-client/Packages/PaseoUI"))
        ListRow(title: "Badge", accessory: .badge("3"))
        ListRow(title: "Working", accessory: .progress)
        ListRow(title: "Toggle", accessory: .toggle(.constant(true)))
        ListRow(title: "Disabled-looking", subtitle: "No action")
    }
    .background(Palette.background)
    .preferredColorScheme(.light)
}

#Preview("Dark") {
    VStack(spacing: 0) {
        ListRow(title: "Title", subtitle: "Subtitle line", systemImage: "person")
        ListRow(title: "Chevron row", systemImage: "folder", accessory: .chevron, action: {})
        ListRow(title: "Toggle", accessory: .toggle(.constant(true)))
        ListRow(title: "Path", accessory: .path("~/dev/Paseo-client/Packages/PaseoUI"))
    }
    .background(Palette.background)
    .preferredColorScheme(.dark)
}
#endif
