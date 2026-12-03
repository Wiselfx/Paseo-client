#if canImport(UIKit)
import SwiftUI
import class SwiftTerm.TerminalView
import UIKit

/// The shell's one moving part.
///
/// The sidebar sits at the bottom and never moves; the conversation card slides right over it; the
/// panel card slides in from the right over both. Every move is one `UIViewPropertyAnimator` with
/// a critically damped spring, seeded with the finger's velocity, and a pan that starts during a
/// settle grabs the surface where it is (R5 §1–§3).
///
/// With Reduce Motion on nothing travels: the panel cross-fades over the conversation, and the
/// sidebar fades in while the conversation card steps aside at once, with no parallax.
@MainActor
final class ShellContainerController: UIViewController, UIGestureRecognizerDelegate {
    private let drawer: ShellDrawer

    private let sidebarHost = UIHostingController<AnyView>(rootView: AnyView(EmptyView()))
    private let conversationHost = UIHostingController<AnyView>(rootView: AnyView(EmptyView()))
    private let panelHost = UIHostingController<AnyView>(rootView: AnyView(EmptyView()))
    private let conversationCard = ShellCardView(frame: .zero)
    private let panelCard = ShellCardView(frame: .zero)
    private let dimView = UIView()
    private let drawerPan = UIPanGestureRecognizer()

    /// The three roots exactly as SwiftUI built them; the container wraps them with the
    /// environment values it owns and never rebuilds them for a progress change (R5 §1).
    private var sidebarRoot: AnyView = AnyView(EmptyView())
    private var mainRoot: AnyView = AnyView(EmptyView())
    private var panelRoot: AnyView = AnyView(EmptyView())
    private var rootsChanged = true
    /// The key the current roots were built for (`ShellView.rootsKey`).
    var rootsKey: ShellRootsKey?
    private var mainObscured = false
    private var sidebarObscured = true
    private var panelVisible = false
    private var panelObscured = true
    /// One observable flag set per root (W1, `SurfaceFlags`): a motion's first and last frame flip
    /// these instead of re-assigning every hosting controller's `rootView`.
    private let sidebarFlags = SurfaceFlags()
    private let mainFlags = SurfaceFlags()
    private let panelFlags = SurfaceFlags()

    /// Model progress, 0…1. Written per frame while tracking, animated once per settle.
    private var sidebarProgress: CGFloat = 0
    private var panelProgress: CGFloat = 0
    private var animator: UIViewPropertyAnimator?
    /// The surface the pan in flight drives; nil between gestures.
    private var activeSurface: ShellDrawer.Surface?
    private var panOrigin: CGFloat = 0
    private var panStart: CGPoint = .zero

    init(drawer: ShellDrawer) {
        self.drawer = drawer
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    // MARK: Geometry

    private var width: CGFloat { max(view.bounds.width, 1) }
    /// At most `EdgeDrawer.drawerMaxWidth`. 75 % of a 13-inch iPad landscape (about 1024 pt)
    /// would make the open sidebar a near-full-screen sheet and leave only a quarter of the
    /// conversation; extra width belongs to the conversation. Phone portrait stays under the
    /// cap, so its width is unchanged.
    private var drawerWidth: CGFloat {
        min((width * 0.75).rounded(), EdgeDrawer.drawerMaxWidth)
    }
    private var parallax: CGFloat { width * 0.3 }
    private var isDark: Bool { traitCollection.userInterfaceStyle == .dark }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        // The sidebar sits on the container's canvas (OCU §12.4).
        view.backgroundColor = UIColor(Palette.sidebar)
        view.insetsLayoutMarginsFromSafeArea = false
        edgesForExtendedLayout = .all
        extendedLayoutIncludesOpaqueBars = true

        addChild(sidebarHost)
        sidebarHost.view.backgroundColor = .clear
        view.addSubview(sidebarHost.view)
        sidebarHost.didMove(toParent: self)

        addChild(conversationHost)
        conversationHost.view.backgroundColor = .clear
        conversationCard.contentView.addSubview(conversationHost.view)
        conversationHost.didMove(toParent: self)

        // Clear and drawn with nothing: the tap target only (N3 E).
        dimView.backgroundColor = .clear
        dimView.alpha = 0
        dimView.isUserInteractionEnabled = false
        dimView.isAccessibilityElement = false
        dimView.accessibilityLabel = "Close"
        dimView.accessibilityTraits = .button
        dimView.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(closeSurface)))
        conversationCard.addSubview(dimView)

        addChild(panelHost)
        panelHost.view.backgroundColor = .clear
        panelCard.contentView.addSubview(panelHost.view)
        panelHost.didMove(toParent: self)

        // Both cards cast toward their leading edge, which is the edge the sidebar and the panel
        // reveal when they slide out over the other surface (E2b §7).
        view.addSubview(conversationCard)
        view.addSubview(panelCard)

        drawerPan.addTarget(self, action: #selector(handlePan))
        drawerPan.delegate = self
        drawerPan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(drawerPan)

        drawer.controller = self
        applyColors()
        applyChrome()

        // The cards snapshot `Palette.background`/`Palette.ink` as layer colours, so they must be
        // re-applied on every trait that changes those tokens: the scheme, Pure black, and the
        // dark variants (`themeChoice`), which all share `.dark`.
        _ = registerForTraitChanges([
            UITraitUserInterfaceStyle.self, PureBlackTrait.self, ThemeChoiceTrait.self,
        ]) {
            (controller: ShellContainerController, _: UITraitCollection) in
            controller.applyColors()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The key commands hang off this controller; nothing else is first responder when the
        // shell appears, and a focused field later keeps working because it inherits the chain.
        if !isFirstResponder { becomeFirstResponder() }
    }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layout(card: conversationCard, hosting: conversationHost)
        layout(card: panelCard, hosting: panelHost)
        // The sidebar lays out at the width the drawer reveals, not at the screen's width: at full
        // width its rows ran under the conversation card and the New session pill was cut off
        // (D3 §1).
        sidebarHost.view.frame = CGRect(
            x: 0, y: 0, width: drawerWidth, height: view.bounds.height)
        dimView.frame = conversationCard.bounds
        // Rotation and first layout: the state is unchanged, the geometry is not.
        writeModel(sidebar: sidebarProgress, panel: panelProgress)
    }

    private func layout(card: ShellCardView, hosting: UIHostingController<AnyView>) {
        card.bounds = CGRect(origin: .zero, size: view.bounds.size)
        card.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        card.contentView.frame = card.bounds
        hosting.view.frame = card.bounds
        card.updateHairlinePath()
        // Only here, never per drag frame: without a path Core Animation re-renders the shadow
        // offscreen on every transform, which is exactly the drag jank E2 must not ship.
        card.updateShadowPath()
    }

    // MARK: Model

    private func applyColors() {
        conversationCard.applyColors(in: traitCollection)
        panelCard.applyColors(in: traitCollection)
        writeModel(sidebar: sidebarProgress, panel: panelProgress)
    }

    /// The one place that writes the four moving values. Called inside an animator's animation
    /// block for a settle, and with actions disabled while a finger drives it.
    private func applyModel(sidebar s: CGFloat, panel p: CGFloat) {
        if UIAccessibility.isReduceMotionEnabled {
            // Cross-fade instead of slide and parallax (accessibility.md: opacity, not travel).
            // The transforms step; only the alphas ride the animator.
            UIView.performWithoutAnimation {
                conversationCard.transform = CGAffineTransform(
                    translationX: s > 0 ? drawerWidth : 0, y: 0)
                panelCard.transform = .identity
            }
            sidebarHost.view.alpha = s
            panelCard.alpha = p
        } else {
            conversationCard.transform = CGAffineTransform(
                translationX: drawerWidth * s - parallax * p, y: 0)
            panelCard.transform = CGAffineTransform(translationX: width * (1 - p), y: 0)
            sidebarHost.view.alpha = 1
            panelCard.alpha = 1
        }
        // No scrim: the dim view draws nothing, and the front card's shadow supplies the depth (E2 §1).
        // It must stay hit-testable while a surface is on screen: UIKit skips hit-testing below
        // alpha 0.01, so a zero alpha let the tap-to-close never arrive (N3 E).
        dimView.alpha = max(s, p) > 0 ? 1 : 0
        // A surface that is on screen casts the full token shadow. Never write 0 here: this body
        // also runs inside the settle animation, where a zero would vanish at release while the
        // card is still sliding (E2b §8). The zero is written when a settle finishes closed.
        let shadow = EdgeDrawer.shadowOpacity(dark: isDark)
        if s > 0 { conversationCard.shadowOpacity = shadow }
        if p > 0 { panelCard.shadowOpacity = shadow }
        conversationCard.hairlineOpacity = Float(s)
        panelCard.hairlineOpacity = Float(p)
    }

    private func writeModel(sidebar s: CGFloat, panel p: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation { applyModel(sidebar: s, panel: p) }
        // The unanimated path: a surface at exactly 0 with no settle in flight is fully closed,
        // so its shadow can go. A settle in flight goes through the animator's completion
        // instead, so a layout pass mid-spring cannot make the shadow vanish (E2b §8).
        if animator == nil {
            if s == 0 { conversationCard.shadowOpacity = 0 }
            if p == 0 { panelCard.shadowOpacity = 0 }
        }
        CATransaction.commit()
    }

    private func setProgress(_ value: CGFloat, for surface: ShellDrawer.Surface) {
        let clamped = min(max(value, 0), 1)
        switch surface {
        case .sidebar: sidebarProgress = clamped
        case .panel: panelProgress = clamped
        case .none: break
        }
    }

    // MARK: Committed state

    private func applyChrome() {
        let open = drawer.state
        // Hide the hosted conversation, not the card: `dimView` (the "Close" button) is a subview of
        // the card, and VoiceOver needs it while a surface is open.
        conversationHost.view.accessibilityElementsHidden = open != .none
        sidebarHost.view.accessibilityElementsHidden = open != .sidebar
        panelCard.isHidden = panelProgress == 0
        panelCard.accessibilityElementsHidden = panelProgress == 0
        panelCard.isUserInteractionEnabled = panelProgress > 0
        let interactive = max(sidebarProgress, panelProgress) > 0
        dimView.isUserInteractionEnabled = interactive
        dimView.isAccessibilityElement = interactive

        mainObscured = open != .none
        sidebarObscured = open != .sidebar
        panelVisible = panelProgress > 0
        panelObscured = panelProgress == 0
        applyRoots()
    }

    /// Flips `\.isSurfaceObscured` / `\.isPanelVisible` at the start and end of a motion only.
    private func beginMotion(target: ShellDrawer.Surface) {
        // The panel mounts its page on this flip, so a closed panel that is only sliding the
        // sidebar never mounts anything (P5-D).
        let panelOnScreen = target == .panel || panelProgress > 0
        if panelOnScreen {
            panelCard.isHidden = false
            panelCard.isUserInteractionEnabled = true
        }
        dimView.isUserInteractionEnabled = true
        dimView.isAccessibilityElement = true

        mainObscured = true
        sidebarObscured = false
        panelVisible = panelOnScreen
        panelObscured = !panelOnScreen
        applyRoots()
    }

    private func commit(_ target: ShellDrawer.Surface, fromFinger: Bool) {
        let changed = drawer.state != target
        drawer.adopt(target)
        if changed {
            // A tick belongs to the finger that chose the surface. A tap, a keyboard shortcut, a
            // notification, a deep link or an agent pick that closes the drawer must not buzz
            // (Haptics §3: one call per intent, never on navigation).
            if fromFinger { Haptics.selection() }
            if target == .sidebar { view.endEditing(true) }
        }
        applyChrome()
        if changed {
            announceSurfaceChange(to: target)
            drawer.onStateChange?(target)
        }
    }

    /// VoiceOver: the surface that just opened (or the conversation that was uncovered) becomes
    /// the screen, so focus leaves the control that was hidden by the move and lands on the new
    /// surface's first element.
    private func announceSurfaceChange(to target: ShellDrawer.Surface) {
        let focus: UIView
        switch target {
        case .sidebar: focus = sidebarHost.view
        case .panel: focus = panelHost.view
        case .none: focus = conversationHost.view
        }
        UIAccessibility.post(notification: .screenChanged, argument: focus)
    }

    private func applyRoots() {
        // Each write only when the value changed, so an unchanged flag notifies nobody.
        if sidebarFlags.obscured != sidebarObscured { sidebarFlags.obscured = sidebarObscured }
        if mainFlags.obscured != mainObscured { mainFlags.obscured = mainObscured }
        if panelFlags.obscured != panelObscured { panelFlags.obscured = panelObscured }
        if panelFlags.panelVisible != panelVisible { panelFlags.panelVisible = panelVisible }
        guard rootsChanged else { return }
        rootsChanged = false

        sidebarHost.rootView = AnyView(sidebarRoot.environment(\.surfaceFlags, sidebarFlags))
        conversationHost.rootView = AnyView(mainRoot.environment(\.surfaceFlags, mainFlags))
        panelHost.rootView = AnyView(panelRoot.environment(\.surfaceFlags, panelFlags))
    }

    func setRoots(sidebar: AnyView, main: AnyView, panel: AnyView) {
        sidebarRoot = sidebar
        mainRoot = main
        panelRoot = panel
        rootsChanged = true
        applyRoots()
    }

    // MARK: Motion

    /// Programmatic: the same animator with no finger speed (R5 §3).
    func animate(to target: ShellDrawer.Surface) {
        if target == drawer.state, animator == nil, activeSurface == nil { return }
        // A code-driven reversal takes over from where the surface is *drawn*, not from the
        // interrupted animation's end value, so a tap that reverses a moving drawer does not
        // jump to that end first. The pan path already re-syncs in `interruptMotion`.
        if animator?.isRunning == true { interruptMotion() }
        runMotion(to: target, velocity: 0, fromFinger: false)
    }

    private func runMotion(
        to target: ShellDrawer.Surface, velocity: CGFloat, fromFinger: Bool
    ) {
        // Nil the animator before stopping it: `stopAnimation(true)` freezes the old motion in
        // place without running its completion, and clearing the reference means its identity
        // guard could never let the old target commit under the new motion anyway.
        let previous = animator
        animator = nil
        previous?.stopAnimation(true)

        let driven: ShellDrawer.Surface =
            target == .none ? (activeSurface ?? drawer.state) : target
        let distance = driven == .panel ? width : drawerWidth
        let progress = driven == .panel ? panelProgress : sidebarProgress
        let targetProgress: CGFloat = target == driven ? 1 : 0
        let remaining = (targetProgress - progress) * distance

        let s: CGFloat = target == .sidebar ? 1 : 0
        let p: CGFloat = target == .panel ? 1 : 0
        let animator = makeAnimator(velocity: velocity, remaining: remaining)
        animator.addAnimations { [weak self] in
            guard let self else { return }
            self.sidebarProgress = s
            self.panelProgress = p
            self.applyModel(sidebar: s, panel: p)
        }
        animator.addCompletion { [weak self] position in
            guard let self, self.animator === animator else { return }
            self.animator = nil
            guard position == .end else { return }
            self.commit(target, fromFinger: fromFinger)
            // A settle that came to rest closed: the card is offscreen, and zeroing stops its
            // blur from bleeding at the display edge. An interrupted or still-open settle keeps
            // the token shadow (E2b §8).
            if self.sidebarProgress == 0 { self.conversationCard.shadowOpacity = 0 }
            if self.panelProgress == 0 { self.panelCard.shadowOpacity = 0 }
        }
        self.animator = animator
        beginMotion(target: target)
        animator.startAnimation()
    }

    private func makeAnimator(velocity: CGFloat, remaining: CGFloat) -> UIViewPropertyAnimator {
        guard !UIAccessibility.isReduceMotionEnabled else {
            return UIViewPropertyAnimator(duration: 0.2, curve: .easeOut)
        }
        // The finger's speed, as a fraction of the distance still to travel.
        let relative = abs(remaining) >= 1 ? velocity / remaining : 0
        return UIViewPropertyAnimator(
            duration: 0.32,
            timingParameters: UISpringTimingParameters(
                dampingRatio: 1, initialVelocity: CGVector(dx: relative, dy: 0)))
    }

    /// A pan that starts during a settle stops the surface dead where it is and keeps tracking.
    private func interruptMotion() {
        guard let animator, animator.isRunning else { return }
        if UIAccessibility.isReduceMotionEnabled {
            // Nothing travels under Reduce Motion: the progress is the fade's opacity.
            let sidebarAlpha = sidebarHost.view.layer.presentation()?.opacity ?? sidebarHost.view.layer.opacity
            let panelAlpha = panelCard.layer.presentation()?.opacity ?? panelCard.layer.opacity
            self.animator = nil
            animator.stopAnimation(true)
            sidebarProgress = min(max(CGFloat(sidebarAlpha), 0), 1)
            panelProgress = min(max(CGFloat(panelAlpha), 0), 1)
            writeModel(sidebar: sidebarProgress, panel: panelProgress)
            return
        }
        let conversationX =
            conversationCard.layer.presentation()?.transform.m41
            ?? conversationCard.layer.transform.m41
        let panelX =
            panelCard.layer.presentation()?.transform.m41
            ?? panelCard.layer.transform.m41
        self.animator = nil
        animator.stopAnimation(true)
        panelProgress = min(max(1 - panelX / max(1, width), 0), 1)
        sidebarProgress = min(
            max((conversationX + parallax * panelProgress) / max(1, drawerWidth), 0), 1)
        writeModel(sidebar: sidebarProgress, panel: panelProgress)
    }

    // MARK: Gestures

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            interruptMotion()
            // UIKit only begins recognizing after its movement threshold, and `translation` is
            // measured from touch-down. Zeroing it here makes every later `.changed` relative to
            // the point UIKit accepted the grab, so the card tracks 1:1 instead of jumping by
            // that threshold while `panOrigin` already holds the current progress.
            gesture.setTranslation(.zero, in: view)
            guard let surface = activeSurface else { return }
            beginMotion(target: surface)
            panOrigin = surface == .panel ? panelProgress : sidebarProgress
            Haptics.prepare()
            if surface == .sidebar, drawer.state != .sidebar { view.endEditing(true) }
        case .changed:
            guard let surface = activeSurface else { return }
            let translation = gesture.translation(in: view).x
            let signed = surface == .panel ? -translation : translation
            let distance = surface == .panel ? width : drawerWidth
            setProgress(panOrigin + signed / max(1, distance), for: surface)
            writeModel(sidebar: sidebarProgress, panel: panelProgress)
        case .ended, .cancelled, .failed:
            guard let surface = activeSurface else { return }
            settle(surface: surface, velocity: gesture.velocity(in: view).x,
                   cancelled: gesture.state != .ended)
        default:
            break
        }
    }

    private func settle(surface: ShellDrawer.Surface, velocity: CGFloat, cancelled: Bool) {
        let signed = cancelled ? 0 : (surface == .panel ? -velocity : velocity)
        let distance = surface == .panel ? width : drawerWidth
        let progress = surface == .panel ? panelProgress : sidebarProgress
        // UIKit's deceleration projection (WWDC18): v * 0.998 / (1 - 0.998) / 1000.
        let projectedPoints = signed / 1000 * 0.998 / (1 - 0.998)
        let projected = progress + projectedPoints / max(1, distance)
        let opens = !cancelled && projected >= 0.5
        runMotion(to: opens ? surface : .none, velocity: signed, fromFinger: true)
        activeSurface = nil
    }

    private func horizontallyScrollable(_ scrollView: UIScrollView) -> Bool {
        scrollView.isScrollEnabled && scrollView.contentSize.width > scrollView.bounds.width + 1
    }

    /// The touch's own view, or one of its ancestors: a horizontally scrollable scroll view,
    /// text that is being edited, or the terminal, owns the gesture instead.
    private func isBlocked(at point: CGPoint) -> Bool {
        guard let hit = view.hitTest(point, with: nil) else { return false }
        var node: UIView? = hit
        while let current = node, current !== view {
            if let scrollView = current as? UIScrollView, horizontallyScrollable(scrollView) {
                return true
            }
            if current is UITextInput, current.isFirstResponder { return true }
            // The terminal owns its drags (text selection, scrollback): SwiftTerm's `TerminalView`
            // is a `UIScrollView` whose content is not wider than its frame, so the check above
            // never sees it.
            if current is TerminalView { return true }
            node = current.superview
        }
        return false
    }

    private func card(at point: CGPoint) -> UIView {
        panelCard.frame.contains(point) ? panelCard : conversationCard
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === drawerPan,
            let pan = gestureRecognizer as? UIPanGestureRecognizer
        else { return true }
        let velocity = pan.velocity(in: view)
        let start = pan.location(in: view)
        guard abs(velocity.x) > abs(velocity.y) * 1.2, velocity.x != 0 else { return false }
        guard !isBlocked(at: start) else { return false }

        let driving: ShellDrawer.Surface
        switch drawer.state {
        case .none:
            if velocity.x > 0 {
                // The trailing strip belongs to the turn rail when it is on screen.
                if drawer.trailingEdgeReserved, start.x > width - EdgeDrawer.edgeZone {
                    return false
                }
                driving = .sidebar
            } else {
                // A swipe from anywhere opens the panel, as the sidebar does; only the turn rail's
                // strip stays the rail's (upstream `mobile-panels.md`: one position, three panels).
                if drawer.trailingEdgeReserved, start.x > width - EdgeDrawer.edgeZone {
                    return false
                }
                driving = .panel
            }
        case .sidebar:
            guard velocity.x < 0 else { return false }
            driving = .sidebar
        case .panel:
            guard velocity.x > 0, !drawer.panelHandlesBack,
                panelCard.frame.contains(start)
            else { return false }
            driving = .panel
        }
        activeSurface = driving
        panStart = start
        return true
    }

    /// Vertical scrolling waits for `drawerPan` to fail, and it fails at its first movement when
    /// the movement is not horizontal, so scrolls keep their own timing (R5 §3).
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === drawerPan,
            let scrollView = otherGestureRecognizer.view as? UIScrollView,
            scrollView.panGestureRecognizer === otherGestureRecognizer,
            scrollView.isDescendant(of: card(at: panStart))
        else { return false }
        return !horizontallyScrollable(scrollView)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    // MARK: Closing

    @objc private func closeSurface() {
        drawer.close()
    }

    override func accessibilityPerformEscape() -> Bool {
        guard drawer.state != .none else { return false }
        drawer.close()
        return true
    }

    // MARK: Keyboard

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(
                title: "Search", action: #selector(searchCommand), input: "k",
                modifierFlags: .command),
            UIKeyCommand(
                title: "New session", action: #selector(newSessionCommand), input: "n",
                modifierFlags: .command),
            UIKeyCommand(
                title: "Focus message input", action: #selector(focusComposerCommand), input: "l",
                modifierFlags: .command),
            UIKeyCommand(
                title: "Start/stop dictation", action: #selector(dictationCommand), input: "d",
                modifierFlags: .command),
            UIKeyCommand(
                title: "Toggle voice mode", action: #selector(voiceCommand), input: "d",
                modifierFlags: [.command, .shift]),
            UIKeyCommand(
                title: "Show keyboard shortcuts", action: #selector(shortcutsCommand),
                input: "h", modifierFlags: [.command, .shift]),
            UIKeyCommand(
                title: "Archive workspace", action: #selector(archiveWorkspaceCommand),
                input: "\u{8}", modifierFlags: [.command, .shift]),
            UIKeyCommand(
                title: "Pin chat", action: #selector(pinWorkspaceCommand), input: "p",
                modifierFlags: [.command, .shift]),
            UIKeyCommand(
                title: "Show sidebar", action: #selector(toggleSidebarCommand), input: "\\",
                modifierFlags: .command),
            UIKeyCommand(
                title: "Show workspace", action: #selector(togglePanelCommand), input: "\\",
                modifierFlags: [.command, .shift]),
            UIKeyCommand(
                input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapeCommand)),
        ]
    }

    @objc private func searchCommand() {
        drawer.onSearch?()
    }

    @objc private func newSessionCommand() {
        drawer.onNewSession?()
    }

    /// ⌘L: focus the composer (upstream `message-input-focus-cmd-l-mac`).
    @objc private func focusComposerCommand() {
        drawer.onFocusComposer?()
    }

    /// A terminal holds the hardware keyboard. Upstream binds ⌘D, ⇧⌘D and the shortcuts sheet
    /// with `terminal: false` (`keyboard-shortcuts.ts:1197-1241`, `:969-980`), so the shell must
    /// not start a composer action while one is focused. Requiring the panel surface ignores a
    /// terminal that kept first-responder status after the panel closed.
    private var terminalOwnsKeyboard: Bool {
        guard drawer.state == .panel, let terminal = PaseoTerminalSurface.hardwareKeyboardOwner
        else { return false }
        return terminal.window != nil && terminal.window === view.window
    }

    /// ⌘D: start or stop dictation (upstream `message-input-dictation-toggle-cmd-d-mac`).
    @objc private func dictationCommand() {
        guard !terminalOwnsKeyboard else { return }
        _ = drawer.composerActions?.toggleDictation()
    }

    /// ⇧⌘D: start or stop realtime voice (upstream `message-input-voice-toggle-cmd-shift-d-mac`).
    @objc private func voiceCommand() {
        guard !terminalOwnsKeyboard else { return }
        _ = drawer.composerActions?.toggleVoice()
    }

    /// ⇧⌘H: the shortcuts cheat sheet. Upstream opens it with `Shift+?` when focus is not in a
    /// text field (`shortcuts-dialog-toggle-question-mark`); a bare `?` command would take the
    /// character away from every field, and ⇧⌘/ is already the composer's effort cycle, so the
    /// swipe- and Settings-visible page gets its own chord.
    @objc private func shortcutsCommand() {
        guard !terminalOwnsKeyboard else { return }
        drawer.onShowShortcuts?()
    }

    /// ⇧⌘⌫: archive the workspace on screen (upstream `workspace.archive`). The command carries
    /// the modifiers, so plain Delete still edits text.
    @objc private func archiveWorkspaceCommand() {
        drawer.onArchiveWorkspace?()
    }

    /// ⇧⌘P: pin or unpin the workspace on screen (upstream `workspace.pin`).
    @objc private func pinWorkspaceCommand() {
        drawer.onPinWorkspace?()
    }

    @objc private func toggleSidebarCommand() {
        drawer.toggle(.sidebar)
    }

    @objc private func togglePanelCommand() {
        drawer.toggle(.panel)
    }

    /// Escape interrupts the running agent while the conversation is on screen, and keeps its
    /// old meaning (close the open surface) otherwise. Upstream `agent-interrupt`
    /// (`packages/app/src/keyboard/keyboard-shortcuts.ts:1246-1258`,
    /// `packages/app/src/composer/index.tsx:595-600`).
    @objc private func escapeCommand() {
        drawer.handleEscape()
    }
}
#endif
