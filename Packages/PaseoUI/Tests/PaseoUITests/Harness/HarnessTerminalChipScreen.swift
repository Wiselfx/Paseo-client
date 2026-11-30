import PaseoProtocol
import SwiftUI

@testable import PaseoUI

/// Which selection background a harness chip draws.
///
/// `production` hosts the real `TerminalChip` (the branch under test). The other cases are harness
/// copies of the same label with one selection background each, so a single run can compare the
/// glass version that shipped on main, the solid capsule with `matchedGeometryEffect` that is in
/// the branch, and a plain per-chip capsule. Production never uses the copies.
enum HarnessChipStyle: String, CaseIterable {
    /// The real `TerminalChip` from the branch.
    case production
    /// The real `TerminalChipBar`, with its scrolling rail and selection scroll.
    case bar
    /// Main before this change: a Liquid Glass capsule that morphs between chips.
    case glass
    /// The branch's current chip: a solid capsule animated with `matchedGeometryEffect`.
    case matchedGeometry
    /// The candidate fix: a plain per-chip capsule, no shared geometry.
    case staticCapsule
}

/// One measurement scenario: a selection background plus whether the strip runs the bar's
/// selection animation. Comparing `staticCapsule` animated and plain separates the capsule from
/// the `.animation(_:value:)` transaction.
struct HarnessChipScenario: Hashable {
    let style: HarnessChipStyle
    let animated: Bool

    var name: String {
        if style == .bar { return "bar" }
        return animated ? "\(style.rawValue)-animated" : style.rawValue
    }
}

/// The chip frames the harness reads after layout. Inert outside the test host: the callback may
/// run off the main actor, so the values are written without isolation and read on the main thread.
enum HarnessChipProbe {
    nonisolated(unsafe) static var frames: [String: CGRect] = [:]
}

/// The chip rail at the page's leading edge, on the page's canvas. The `.bar` scenario hosts the
/// real `TerminalChipBar` (its scrolling rail and selection scroll); the others host the same chip
/// label and padding the bar describes, in a plain row the harness can frame, so the only
/// difference between them is the selection background.
struct HarnessTerminalChipScreen: View {
    let terminals: [TerminalInfo]
    let scenario: HarnessChipScenario
    let selectedId: String

    @Namespace private var selectionNamespace

    private var dotStates: [String: StatusDot.State] {
        Dictionary(uniqueKeysWithValues: terminals.map { ($0.id, .attention) })
    }

    var body: some View {
        VStack(spacing: 0) {
            strip
                .padding(.top, Space.xs)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.panel)
    }

    @ViewBuilder private var strip: some View {
        switch scenario.style {
        case .bar:
            TerminalChipBar(
                terminals: terminals,
                selectedId: selectedId,
                dotStates: dotStates,
                isCreating: false,
                onSelect: { _ in },
                onCopyID: { _ in },
                onRename: { _ in },
                onClose: { _ in },
                onBulkClose: { _, _ in },
                onCreate: {},
                onEnterFullScreen: {})
        case .glass:
            GlassEffectContainer(spacing: TerminalChrome.gap) {
                animatedRow
            }
        default:
            animatedRow
        }
    }

    private var animatedRow: some View {
        HStack(spacing: TerminalChrome.gap) {
            ForEach(Array(terminals.enumerated()), id: \.element.id) { index, terminal in
                chip(terminal, index: index)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { frame in
                        HarnessChipProbe.frames[terminal.id] = frame
                    }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.lg)
        .animation(
            scenario.animated ? Motion.disclosure.resolved(reduceMotion: false) : nil,
            value: selectedId)
    }

    @ViewBuilder private func chip(_ terminal: TerminalInfo, index: Int) -> some View {
        switch scenario.style {
        case .production:
            TerminalChip(
                terminal: terminal,
                index: index,
                count: terminals.count,
                isSelected: terminal.id == selectedId,
                dotState: dotStates[terminal.id] ?? .idle,
                namespace: selectionNamespace,
                onSelect: {},
                onCopyID: {},
                onRename: {},
                onClose: {},
                onBulkClose: { _ in })
        case .glass, .matchedGeometry, .staticCapsule:
            HarnessChip(
                terminal: terminal,
                isSelected: terminal.id == selectedId,
                dotState: dotStates[terminal.id] ?? .idle,
                style: scenario.style,
                namespace: selectionNamespace)
        case .bar:
            EmptyView()
        }
    }
}

/// The production chip's label and padding, with a selectable selection background. The label is
/// copied from `TerminalChip` so the only difference between scenarios is the background; the
/// production case always hosts the real view instead.
struct HarnessChip: View {
    let terminal: TerminalInfo
    let isSelected: Bool
    let dotState: StatusDot.State
    let style: HarnessChipStyle
    let namespace: Namespace.ID

    private static let selectionID = "selection"

    var body: some View {
        Button(action: {}) {
            HStack(spacing: Space.sm) {
                StatusDot(dotState)
                Text(terminal.displayName)
                    .font(.paseo(.footnote))
                    .foregroundStyle(isSelected ? Palette.ink : Palette.secondaryInk)
                    .lineLimit(1)
            }
            .padding(.horizontal, Space.md)
            .frame(minHeight: TerminalChrome.chipVisualHeight)
            .background { selectionBackground }
            .padding(.vertical, (TerminalChrome.hit - TerminalChrome.chipVisualHeight) / 2)
            .contentShape(.rect)
        }
        .buttonStyle(TerminalChipPressStyle())
        .accessibilityLabel("Terminal \(terminal.displayName)")
    }

    @ViewBuilder private var selectionBackground: some View {
        if isSelected {
            switch style {
            case .staticCapsule:
                Capsule(style: .continuous)
                    .fill(Palette.chip)
            case .matchedGeometry:
                Capsule(style: .continuous)
                    .fill(Palette.chip)
                    .matchedGeometryEffect(id: Self.selectionID, in: namespace)
            case .glass:
                Color.clear
                    .glassEffect(.regular, in: .capsule)
                    .glassEffectID(Self.selectionID, in: namespace)
            case .production, .bar:
                EmptyView()
            }
        }
    }
}
