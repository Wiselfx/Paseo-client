#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// What you said: the ClaudeUI bubble, trailing, with a pending state while the daemon confirms it.
/// A message sent this session grows into place (scale 0.96 + fade, DSH chat-send);
/// Reduce Motion fades. History bubbles never animate.
///
/// Long-press → "Rewind to this message" appears only once the provider acknowledged the message
/// (`rewindChoices` non-empty). The actual rewind confirm lives in the transcript.
///
/// The long-press preview is the bubble itself, clipped to its rounded shape (UX spec §4.3),
/// and text selection moved out of the bubble into "Select text": selection drawn inside the
/// padded, filled bubble painted a full-width rectangle (B12).
///
/// A prompt taller than the preview cap draws collapsed, its last lines faded, with "Show more"
/// under the bubble; opened, the whole prompt shows and the control says "Show less" (upstream
/// `MessagePreview`, packages/app/src/components/user-message/index.tsx). Whether it overflows is
/// decided in the same layout pass that caps it, so the hosting cell is sized with the fade and the
/// control already in place (upstream #8089 measures the uncapped body; #9302 settles the shape in
/// that first commit).
struct ClaudeUserBubble: View {
    var text: String
    var isPending: Bool
    /// The scopes the provider supports, in menu order; empty hides the rewind item.
    var rewindChoices: [RewindScope] = []
    /// Called with the chosen scope; the parent presents the confirmation dialog.
    var onRewind: ((RewindScope) -> Void)? = nil
    /// A rewind is in flight: the rewind items are disabled until it settles (upstream
    /// `rewind-menu.tsx` `isLocked`).
    var rewindInFlight: Bool = false
    /// This device's sent images, looked up by the send's `clientMessageId` (§9.5).
    /// Nil (another device, an evicted entry) draws nothing: no placeholder, no fetch.
    var clientMessageId: String? = nil
    /// When the daemon recorded the message; drawn under the bubble once it is acknowledged
    /// (upstream `message.tsx:423,527`, `user-message-timestamp`).
    var sentAt: Date? = nil
    /// The timeline row this bubble stands for, keying the conversation's expansion store so a
    /// remounted row paints the reader's choice (upstream `expansion.ts`). Nil off the transcript
    /// (the draft's pending bubble): there the choice lives with the view.
    var itemID: Int? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.promptExpansion) private var promptExpansion
    /// Disk entries for a send whose memory seed is gone (relaunch, eviction).
    @State private var diskImages: [UIImage]? = nil

    /// Captured at insertion: true only for a message that was pending when it appeared
    /// (i.e. sent this session). History rows are never pending, so they never animate.
    @State private var entered: Bool
    /// The "Select text" sheet.
    @State private var showingText = false
    /// Counts copies so the confirmation haptic fires per tap.
    @State private var copyCount = 0
    /// The reader opened the whole prompt, when there is no conversation store to keep it in.
    @State private var localExpanded = false

    /// The collapsed prompt's content cap (upstream `PREVIEW_HEIGHT`).
    private static let previewHeight: CGFloat = 240
    /// The bubble's vertical padding, part of the capped height the layout sees.
    private static let bubbleVerticalPadding: CGFloat = Space.md
    /// The collapsed bubble's height: the content cap plus its padding.
    private static let bubbleCap: CGFloat = previewHeight + bubbleVerticalPadding * 2
    /// The fade under the capped text (upstream `theme.spacing[12]`).
    private static let fadeHeight: CGFloat = 48

    init(
        text: String, isPending: Bool, rewindChoices: [RewindScope] = [],
        onRewind: ((RewindScope) -> Void)? = nil,
        rewindInFlight: Bool = false, clientMessageId: String? = nil, sentAt: Date? = nil,
        itemID: Int? = nil
    ) {
        self.text = text
        self.isPending = isPending
        self.rewindChoices = rewindChoices
        self.onRewind = onRewind
        self.rewindInFlight = rewindInFlight
        self.clientMessageId = clientMessageId
        self.sentAt = sentAt
        self.itemID = itemID
        self._entered = State(initialValue: !isPending)
    }

    var body: some View {
        // The bubble's width is decided once, by the column: a fixed inset on the leading side and
        // the text's own wrapped width, never an HStack/Spacer split that depends on the height
        // offered (the measure and the draw were offered different heights, so a bubble flipped
        // between wide and narrow while scrolling).
        VStack(alignment: .trailing, spacing: Space.xs) {
            bubble
                .padding(.leading, 42)
            if let sentAt, !isPending, !text.isEmpty {
                Text(PaseoFormat.messageTimestamp(sentAt))
                    .font(.paseo(.caption))
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.trailing, Space.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .offset(y: shownOffset)
        .opacity(shownOpacity)
        .animation(
            reduceMotion
                ? Motion.fade.animation
                : Motion.bubbleEnter.animation,
            value: entered)
        .onAppear { entered = true }
        // Disk fills what memory lost (relaunch, eviction): one lookup per send,
        // never per body pass. The manifest loads first so the boxes reserve before
        // the pixels land. Unknown stays empty — no box, no placeholder, no fetch.
        .task(id: clientMessageId) {
            guard let id = clientMessageId else { return }
            await UserImageCache.shared.ensureManifestLoaded()
            guard UserImageCache.shared.memoryThumbnails(for: id) == nil else { return }
            diskImages = await UserImageCache.shared.diskThumbnails(for: id)
        }
    }

    /// This device's sent images for the send, memory first: the seed lands at send
    /// time, disk fills history after a relaunch. Unknown stays empty.
    private var sentImages: [UIImage] {
        if let id = clientMessageId,
            let memory = UserImageCache.shared.memoryThumbnails(for: id)
        {
            return memory
        }
        return diskImages ?? []
    }

    /// Reserved boxes from the manifest: the bubble keeps its height while the
    /// pixels load, so nothing jumps. No manifest entry means no box at all.
    private var reservedRatios: [CGFloat] {
        if !sentImages.isEmpty { return [] }
        guard let id = clientMessageId else { return [] }
        return UserImageCache.shared.manifestRatios(for: id) ?? []
    }

    /// The filled bubble, and the thing the context-menu preview shows.
    ///
    /// The control sits under the bubble rather than on it. Upstream renders it inside the bubble,
    /// whose surface is `surface3`; Paseo's bubble is the opaque send blue, where a control inside
    /// it would read as a button painted on the bubble. That is a deliberate deviation from
    /// upstream's placement, not an oversight.
    private var bubble: some View {
        PromptPreviewLayout(collapsed: !isExpanded, cap: Self.bubbleCap, spacing: Space.xs) {
            PromptBodyLayout(fadeHeight: Self.fadeHeight) {
                bodyContent
                previewFade
            }
            .compositingGroup()
            .clipped()
            .padding(.horizontal, 16)
            .padding(.vertical, Self.bubbleVerticalPadding)
            .background(Palette.userBubble, in: .rect(cornerRadius: Radius.bubble))
            .contentShape(
                .contextMenuPreview,
                RoundedRectangle(cornerRadius: Radius.bubble))
            .opacity(isPending ? 0.6 : 1)
            .animation(Motion.fade.resolved(reduceMotion: reduceMotion), value: isPending)
            .contextMenu { menuItems }
            .sheet(isPresented: $showingText) { MessageTextSheet(text: text) }
            .paseoFeedback(.light, trigger: copyCount)

            expansionToggle
        }
        // Hides the control when it is not shown: it is placed outside these bounds, not sized out.
        .clipped()
    }

    /// The message body: sent images, their reserved boxes, and the text. Laid out at its natural
    /// size; `PromptBodyLayout` caps and fades it against the bubble's background.
    private var bodyContent: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ForEach(sentImages.enumerated(), id: \.offset) { index, image in
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: Metrics.userImageMaxHeight)
                    .clipShape(.rect(cornerRadius: Radius.sm))
                    .transition(.opacity)
                    .accessibilityLabel("Sent image \(index + 1)")
            }
            ForEach(reservedRatios.enumerated(), id: \.offset) { _, ratio in
                Rectangle()
                    .fill(.clear)
                    .aspectRatio(ratio, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
            bodyText
        }
        // UX-SPEC §4.1 (amended): the user bubble is 17 pt with 4 pt line spacing.
        .font(.paseo(.body))
        .foregroundStyle(Palette.onUserBubble)
        // Links in your bubble read in the bubble's own text colour: the link blue would vanish on blue.
        .tint(Palette.onUserBubble)
        .lineSpacing(4)
        // The natural height stays the natural height even when the bubble is capped: the cap
        // clips this, it never squeezes the text.
        .fixedSize(horizontal: false, vertical: true)
        .animation(Motion.fade.resolved(reduceMotion: reduceMotion), value: sentImages.count)
    }

    /// The fade that dissolves the clipped bottom of the prompt into the bubble. It erases the text
    /// (`destinationOut`) instead of painting the bubble's colour over it, so it hides the text on
    /// a translucent bubble too: Claude dark's bubble is 6 % white over the transcript, and a
    /// painted surface-coloured fade would veil the text rather than fade it.
    private var previewFade: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 1),
            ],
            startPoint: .top, endPoint: .bottom)
            .blendMode(.destinationOut)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// "Show more" / "Show less" under the bubble, left-aligned with the text it opens and closes.
    private var expansionToggle: some View {
        Button(action: toggleExpanded) {
            Text(isExpanded ? "Show less" : "Show more")
                .font(.paseo(.caption, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .frame(minHeight: Metrics.hitSize)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isExpanded ? "Show less of this message" : "Show more of this message")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .paseoFeedback(.selection, trigger: isExpanded)
    }

    /// The conversation's choice when this bubble stands for a transcript row; otherwise the view's.
    private var isExpanded: Bool {
        if let itemID, let promptExpansion { return promptExpansion.isExpanded(itemID) }
        return localExpanded
    }

    private func toggleExpanded() {
        withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
            if let itemID, let promptExpansion {
                promptExpansion.toggle(itemID)
            } else {
                localExpanded.toggle()
            }
        }
    }

    @ViewBuilder private var menuItems: some View {
        Button("Copy", systemImage: "doc.on.doc", action: copyText)
        Button("Select text", systemImage: "textformat.alt") {
            showingText = true
        }
        if let onRewind, !rewindChoices.isEmpty {
            Divider()
            // Upstream: rewind.tooltip, packages/app/src/i18n/resources/en.ts:2011.
            if rewindChoices.count == 1, let scope = rewindChoices.first {
                Button(rewindScopeTitle(scope), systemImage: "arrow.uturn.left") { onRewind(scope) }
                    .disabled(rewindInFlight)
            } else {
                Menu("Rewind to this message", systemImage: "arrow.uturn.left") {
                    ForEach(rewindChoices, id: \.self) { scope in
                        Button(rewindScopeTitle(scope)) { onRewind(scope) }
                    }
                }
                .disabled(rewindInFlight)
            }
        }
    }

    private func copyText() {
        Clipboard.copy(text)
        copyCount += 1
    }

    /// The plain text, or with its file paths as tappable links (M7g), memoized by text.
    @ViewBuilder private var bodyText: some View {
        Group {
            if let linked = FilePathLinks.bubbleText(text) {
                Text(linked)
            } else {
                Text(text)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A sent message rises 10 pt into place (fade-up, OCU §12.20).
    private var shownOffset: CGFloat {
        entered || reduceMotion ? 0 : 10
    }

    private var shownOpacity: Double {
        entered ? 1 : 0
    }
}
#endif
