#if canImport(UIKit)
import Observation
import SwiftUI

/// The shell's drawer bridge: SwiftUI asks for a surface, the container moves it. Views read
/// `state`, never a progress, so nothing in SwiftUI invalidates per frame (R5 §1).
@MainActor
final class ShellDrawer {
    /// Which surface is on top.
    enum Surface: Equatable {
        case none
        case sidebar
        case panel
    }

    /// Committed state only: it changes when a motion ends, never mid-drag.
    private(set) var state: Surface = .none

    /// The turn rail is visible: a trailing-edge pan belongs to the rail, not the panel.
    var trailingEdgeReserved = false
    /// The panel's inner `NavigationStack` is deeper than its root (R7's Files stack).
    var panelHandlesBack = false
    /// Pops one pushed page (a folder, or a file) of the panel's Files stack; nil while the panel
    /// is at its root. The header's back chevron calls it first and closes the panel only when
    /// it is nil, so Back means one level up everywhere.
    var panelPopOne: (() -> Void)?
    /// Called once per committed change, so the shell can mirror it for accessibility and pausing.
    var onStateChange: ((Surface) -> Void)?
    /// The sidebar's search route, called by ⌘K. The sidebar sets it.
    var onSearch: (() -> Void)?
    /// A new session, called by ⌘N.
    var onNewSession: (() -> Void)?
    /// Focuses the composer, called by ⌘L. The request travels as the environment's
    /// `composerFocusRequested`, so it reaches a conversation and a draft alike.
    var onFocusComposer: (() -> Void)?
    /// Presents the keyboard-shortcuts sheet, called by ⇧⌘H (upstream `shortcuts.dialog.toggle`).
    var onShowShortcuts: (() -> Void)?
    /// Archives the workspace on screen, called by ⇧⌘⌫ (upstream `workspace.archive`).
    var onArchiveWorkspace: (() -> Void)?
    /// Pins or unpins the workspace on screen, called by ⇧⌘P (upstream `workspace.pin`).
    var onPinWorkspace: (() -> Void)?
    /// Hides or shows the status bar. The panel's hosting controller is a child of the shell's
    /// container, so its own `statusBarHidden` never reaches the window; the shell applies the
    /// flag at its root instead. Set by `ShellStatusBarHiding`.
    var onStatusBarHiddenChange: ((Bool) -> Void)?
    /// Escape while the conversation is the surface on screen. Upstream binds Escape to
    /// `agent-interrupt` (`packages/app/src/keyboard/keyboard-shortcuts.ts:1246-1258`); the open
    /// conversation installs this and returns true when it consumed the key (cancelled dictation,
    /// or interrupted the running turn), so an unhandled Escape falls through to the drawer's own
    /// close.
    var onEscape: (() -> Bool)?
    /// Who installed `onEscape`: a disappearing conversation clears only its own handler, never a
    /// newer screen's (the shell swaps screens under `.id(agentId)`).
    private weak var escapeOwner: AnyObject?

    /// The composer's dictation and voice chords. The composer owns both, so it installs these
    /// while it is mounted; the owner check keeps a disappearing composer from clearing a newer
    /// one's (`KeyboardShortcutsSheet`, `keyboard-shortcuts.ts:1133-1147`).
    struct ComposerKeyboardActions {
        var toggleDictation: @MainActor () -> Bool
        var toggleVoice: @MainActor () -> Bool
    }
    private(set) var composerActions: ComposerKeyboardActions?
    private weak var composerActionsOwner: AnyObject?

    func installComposerActions(owner: AnyObject, _ actions: ComposerKeyboardActions) {
        composerActionsOwner = owner
        composerActions = actions
    }

    func removeComposerActions(owner: AnyObject) {
        guard composerActionsOwner === owner else { return }
        composerActionsOwner = nil
        composerActions = nil
    }

    /// The terminal's full screen asks for the status bar to go (and come back).
    func setStatusBarHidden(_ hidden: Bool) {
        onStatusBarHiddenChange?(hidden)
    }

    /// The container, which owns the motion. Weak: the container keeps the drawer alive.
    weak var controller: ShellContainerController?

    func open(_ surface: Surface) {
        controller?.animate(to: surface)
    }

    func close() {
        controller?.animate(to: .none)
    }

    /// ⌘\ and ⌘⇧\: open the surface, or close it when it is already the one on screen.
    func toggle(_ surface: Surface) {
        controller?.animate(to: state == surface ? .none : surface)
    }

    /// Escape: the conversation gets it first when it is the surface on screen. An open surface
    /// keeps its old meaning and closes (upstream's binding excludes the terminal, and the command
    /// center owns Escape while it is up).
    func handleEscape() {
        if state == .none, onEscape?() == true { return }
        close()
    }

    /// The conversation installs its Escape route when it appears and removes it when it leaves.
    func installEscapeHandler(owner: AnyObject, _ handler: @escaping () -> Bool) {
        escapeOwner = owner
        onEscape = handler
    }

    func removeEscapeHandler(owner: AnyObject) {
        guard escapeOwner === owner else { return }
        escapeOwner = nil
        onEscape = nil
    }

    /// The container's commit point.
    func adopt(_ surface: Surface) {
        state = surface
    }
}
extension EnvironmentValues {
    /// The shell's drawer bridge; nil outside the shell.
    @Entry var shellDrawer: ShellDrawer?

    /// The shell container's observable flags for this root; nil outside the shell.
    @Entry var surfaceFlags: SurfaceFlags?

    /// What `isPanelVisible` reads outside the shell, where there are no surface flags.
    @Entry var panelVisibleFallback = false

    /// True while the workspace panel is on screen or moving. The panel mounts its page content
    /// on this instead of on every progress frame (P5-D).
    var isPanelVisible: Bool {
        get { surfaceFlags?.panelVisible ?? panelVisibleFallback }
        set { panelVisibleFallback = newValue }
    }
}
#endif
