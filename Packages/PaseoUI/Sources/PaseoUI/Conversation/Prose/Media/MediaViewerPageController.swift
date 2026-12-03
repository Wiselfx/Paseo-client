#if canImport(UIKit)
import SwiftUI
import UIKit
import VisionKit

/// One zooming page: the thumbnail instantly, the full image crossfaded in behind it.
///
/// Gestures, all UIKit (R-3):
/// - one-finger swipe: the pager (this page does not claim horizontal drags);
/// - pinch: 1× … max(4, full pixels / display points), centred where the fingers are;
/// - double-tap: 2.5× at the tap point, or back to fit;
/// - single tap: toggle the SwiftUI chrome;
/// - drag down at 1×: tracked here; release dismisses into a velocity-matched critically
///   damped spring (`UISpringTimingParameters(dampingRatio: 1)`), or springs home.
final class MediaViewerPageController: UIViewController {
    let item: MediaViewerItem
    private let reduceMotion: Bool
    private let onToggleChrome: () -> Void
    private let onImage: (UIImage?) -> Void
    private let onLiveText: (Bool) -> Void
    private let onClose: () -> Void

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    /// The pager's black, dimmed by the dismiss drag. Owned by the pager; a plain
    /// reference here cannot cycle (the backdrop points at nothing).
    weak var backdrop: UIView?
    /// VisionKit Live Text, attached once the full image lands (G3 §4.6).
    private var textInteraction: ImageAnalysisInteraction?
    private var analyzerTask: Task<Void, Never>?
    /// The animated-frames decode. Held so a page swiped away stops installing its result.
    private var animationTask: Task<Void, Never>?

    /// The sharpest bitmap this page holds: the full fetch, the animated frames, or the
    /// thumbnail when the source needs no fetch.
    private(set) var displayedImage: UIImage?
    /// Whether the last analysis found text (reported once per page).
    private(set) var liveTextFound = false

    private var fullTask: Task<Void, Never>?
    private var dismissPan: UIPanGestureRecognizer?
    /// The running return-to-rest spring, so a new downward touch can grab the image
    /// mid-return instead of the animator snapping it home under the finger.
    private var settle: UIViewPropertyAnimator?
    /// The image's offset when the current drag began: a drag that grabs a returning image
    /// continues from where it is instead of jumping to zero.
    private var dragBaseY: CGFloat = 0
    /// The last bounds the image was fitted to, and which bitmap: a layout pass mid-zoom
    /// (a chrome toggle repaints the status bar) must not re-fit and snap the zoom.
    private var lastFittedBounds: CGSize = .zero
    private var lastFittedImage: UIImage?

    init(
        item: MediaViewerItem, reduceMotion: Bool,
        onToggleChrome: @escaping () -> Void,
        onImage: @escaping (UIImage?) -> Void,
        onLiveText: @escaping (Bool) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.item = item
        self.reduceMotion = reduceMotion
        self.onToggleChrome = onToggleChrome
        self.onImage = onImage
        self.onLiveText = onLiveText
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        configureScrollView()
        configureGestures()
        if let thumbnail = item.thumbnail {
            setImage(thumbnail, animated: false)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The window (and its screen scale) exists only once presented: the full fetch
        // waits for it, so zoom starts at true display pixels instead of a fallback.
        if fullTask == nil {
            startFullFetch(scaleOverride: nil)
        }
    }

    /// Warms a neighbour before the swipe (±1 preloaded, G3 §4.6): its view may never load,
    /// so this cannot wait for `viewDidAppear` — the 3× fallback scale is exact on most
    /// iPhones and a harmless over-decode elsewhere (capped by the 3072 side bound).
    func preloadFull() {
        if fullTask == nil {
            startFullFetch(scaleOverride: 3)
        }
    }

    deinit {
        fullTask?.cancel()
        analyzerTask?.cancel()
        animationTask?.cancel()
    }

    // MARK: Image

    private func configureScrollView() {
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .clear
        // At 1× the content cannot scroll, so the scroll view must not bounce under the
        // dismiss pan — the two would add. Zoomed pages keep their edge bounce.
        scrollView.bounces = false
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        // The page's picture is what the reader opened the viewer for: VoiceOver can focus it
        // and read its alt text (or the file name when there is none).
        imageView.isAccessibilityElement = true
        imageView.accessibilityTraits = .image
        imageView.accessibilityLabel = item.alt.isEmpty ? item.fileName : item.alt
        scrollView.addSubview(imageView)
        view.addSubview(scrollView)
    }

    private func configureGestures() {
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        singleTap.require(toFail: doubleTap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDismissPan(_:)))
        pan.delegate = self
        // On the scroll view, not the image: tapping the black letterbox toggles chrome
        // too, and a tap outside the image still finds the page.
        scrollView.addGestureRecognizer(doubleTap)
        scrollView.addGestureRecognizer(singleTap)
        scrollView.addGestureRecognizer(pan)
        dismissPan = pan
    }

    @objc
    private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
        onToggleChrome()
    }

    @objc
    private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard displayedImage != nil else { return }
        if scrollView.zoomScale > 1.5 {
            scrollView.setZoomScale(1, animated: !reduceMotion)
        } else {
            var point = recognizer.location(in: imageView)
            if !imageView.bounds.contains(point) {
                point = CGPoint(x: imageView.bounds.midX, y: imageView.bounds.midY)
            }
            let zoom: CGFloat = 2.5
            let size = CGSize(
                width: scrollView.bounds.width / zoom, height: scrollView.bounds.height / zoom)
            scrollView.zoom(
                to: CGRect(
                    x: point.x - size.width / 2, y: point.y - size.height / 2,
                    width: size.width, height: size.height),
                animated: !reduceMotion)
        }
    }

    /// Full resolution on open, off main; neighbours ±1 preload because the pager builds
    /// them before the swipe. A still source (`fullSource == nil`) skips the fetch: the
    /// thumbnail *is* the full image.
    private func startFullFetch(scaleOverride: CGFloat? = nil) {
        guard let source = item.fullSource else {
            onImage(item.thumbnail)
            return
        }
        fullTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let pixels = self.fullPixelWidth(scaleOverride: scaleOverride)
            let outcome = await MediaPipeline.shared.load(
                source: source, pixelWidth: pixels, maxSide: 3072, cacheResult: false)
            guard !Task.isCancelled else { return }
            switch outcome {
            case .image(let payload):
                if payload.isAnimated, let data = payload.fullData {
                    self.setAnimatedImage(data: data)
                } else {
                    self.setImage(payload.image, animated: !self.reduceMotion)
                }
                self.startTextAnalysis(image: payload.image)
            case .svg, .failure:
                // The thumbnail (or nothing) stands: a failed full fetch never empties the page.
                self.onImage(self.displayedImage)
            }
        }
    }

    /// The decode width for the full image: the display pixels, so zoom starts sharp. Capped
    /// by the pipeline's 3072 side bound (~36 MB transient, released with the page).
    private func fullPixelWidth(scaleOverride: CGFloat? = nil) -> Int {
        let scale = scaleOverride ?? view.window?.screen.scale ?? 2
        let width = max(view.bounds.width, 1) * scale
        return MediaSizing.pixelWidth(points: width, scale: 1)
    }

    private func setImage(_ image: UIImage, animated: Bool) {
        displayedImage = image
        if scrollView.zoomScale <= 1.01 {
            layoutImage()
            updateMaxZoom(for: image)
        }
        if animated {
            // Cross-dissolve over the thumbnail that is already on screen: assigning inside
            // the transition snapshot means the page never dips through black.
            UIView.transition(
                with: imageView, duration: Motion.uiFadeDuration,
                options: [.transitionCrossDissolve, .allowUserInteraction]
            ) {
                self.imageView.image = image
            }
        } else {
            imageView.image = image
        }
        onImage(image)
    }

    private func setAnimatedImage(data: Data) {
        let width = max(scrollView.bounds.width, 1)
            * (view.window?.screen.scale ?? 2)
        animationTask?.cancel()
        animationTask = Task { @MainActor [weak self] in
            let animated = await Task.detached(priority: .userInitiated) {
                AnimatedImageDecoder.animatedImage(data: data, pixelWidth: width)
            }.value
            guard let self, !Task.isCancelled, let animated else { return }
            self.setImage(animated, animated: !self.reduceMotion)
            self.startTextAnalysis(image: animated)
        }
    }

    /// VisionKit Live Text (G3 §4.6): the analysis runs once per page, off main. The button
    /// appears only when text is found; it toggles the selection UI.
    private func startTextAnalysis(image: UIImage) {
        analyzerTask?.cancel()
        analyzerTask = Task.detached(priority: .utility) { [weak self] in
            guard ImageAnalyzer.isSupported else { return }
            let analyzer = ImageAnalyzer()
            let analysis: ImageAnalysis?
            do {
                analysis = try await analyzer.analyze(
                    image, orientation: .up,
                    configuration: ImageAnalyzer.Configuration([.text]))
            } catch {
                analysis = nil
            }
            // The decoded bitmaps already carry EXIF orientation, so `.up` is exact.
            let found = !(analysis?.transcript.isEmpty ?? true)
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled, let analysis, found else { return }
                if self.textInteraction == nil {
                    let interaction = ImageAnalysisInteraction()
                    interaction.preferredInteractionTypes = .automatic
                    self.imageView.addInteraction(interaction)
                    self.textInteraction = interaction
                }
                self.textInteraction?.analysis = analysis
                self.liveTextFound = true
                self.onLiveText(true)
            }
        }
    }

    func setLiveTextMode(_ mode: Bool) {
        textInteraction?.preferredInteractionTypes = mode ? .automatic : []
    }

    private func updateMaxZoom(for image: UIImage) {
        let pixels = max(image.size.width * image.scale, 1)
        scrollView.maximumZoomScale = max(4, pixels / fittedWidth(for: image))
    }

    /// The fitted width from the bounds and the aspect alone — never from the image
    /// view's frame, which is scaled while zoomed.
    private func fittedWidth(for image: UIImage) -> CGFloat {
        let bounds = scrollView.bounds.size
        guard bounds.width > 1, bounds.height > 1 else { return max(image.size.width, 1) }
        let aspect = image.size.width / max(image.size.height, 1)
        var width = bounds.width
        if width / aspect > bounds.height {
            width = bounds.height * aspect
        }
        return max(width, 1)
    }

    // MARK: Dismiss (R-3)

    @objc
    private func handleDismissPan(_ recognizer: UIPanGestureRecognizer) {
        // Zoomed content pans; only a 1× page dismisses.
        guard scrollView.zoomScale <= 1.01 else { return }
        let translation = recognizer.translation(in: view)
        let velocity = recognizer.velocity(in: view)
        switch recognizer.state {
        case .began:
            // Grab a running return: finish it at its current presentation value and drop it,
            // then continue the drag from that offset (not from zero).
            if let settle {
                settle.stopAnimation(false)
                settle.finishAnimation(at: .current)
                self.settle = nil
            }
            dragBaseY = scrollView.transform.ty
        case .changed:
            let offset = dragBaseY + translation.y
            let dy = offset > 0 ? offset : offset / 3
            scrollView.transform = CGAffineTransform(translationX: 0, y: dy)
            backdrop?.alpha = 1 - min(max(offset, 0) / (view.bounds.height * 0.5), 0.6)
        case .ended, .cancelled:
            let distance = dragBaseY + translation.y
            if recognizer.state == .ended
                && (distance > Metrics.dismissDistance || velocity.y > Metrics.dismissVelocity)
            {
                dismissWithVelocity(velocity)
            } else {
                springHome(velocity: velocity)
            }
        default:
            break
        }
    }

    /// Release into a velocity-matched critically damped spring, then close. The spring's
    /// initial velocity is relative to the remaining distance (not points/second), so a
    /// slow drag and a flick both settle without overshoot. The content is already gone
    /// when the cover dismisses, so no transition ever jumps.
    private func dismissWithVelocity(_ velocity: CGPoint) {
        if reduceMotion {
            // No slide under Reduce Motion: the page and its backdrop fade, then close.
            UIView.animate(withDuration: Motion.uiFadeDuration) {
                self.scrollView.alpha = 0
                self.backdrop?.alpha = 0
            } completion: { _ in self.onClose() }
            return
        }
        let remaining = max(view.bounds.height - scrollView.transform.ty, 1)
        let timing = UISpringTimingParameters(
            dampingRatio: 1,
            initialVelocity: CGVector(dx: 0, dy: velocity.y / remaining))
        let animator = UIViewPropertyAnimator(
            duration: Metrics.dismissDuration, timingParameters: timing)
        animator.addAnimations {
            self.scrollView.transform = CGAffineTransform(
                translationX: 0, y: self.view.bounds.height)
            self.backdrop?.alpha = 0
        }
        animator.addCompletion { _ in self.onClose() }
        animator.startAnimation()
    }

    private func springHome(velocity: CGPoint) {
        if reduceMotion {
            // A cancelled drag snaps home without motion; the backdrop is restored at once.
            scrollView.transform = .identity
            backdrop?.alpha = 1
            return
        }
        let remaining = max(abs(scrollView.transform.ty), 1)
        let timing = UISpringTimingParameters(
            dampingRatio: 1,
            initialVelocity: CGVector(dx: 0, dy: -velocity.y / remaining))
        let animator = UIViewPropertyAnimator(
            duration: Metrics.springHomeDuration, timingParameters: timing)
        animator.addAnimations {
            self.scrollView.transform = .identity
            self.backdrop?.alpha = 1
        }
        animator.addCompletion { [weak self, weak animator] _ in
            if self?.settle === animator { self?.settle = nil }
        }
        settle = animator
        animator.startAnimation()
    }
}
extension MediaViewerPageController: UIScrollViewDelegate {
    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        scrollView.bounces = scrollView.zoomScale > 1.01
        centreImage()
    }

    /// Keeps a sub-screen image centred while zooming; a taller image scrolls.
    private func centreImage() {
        let horizontal = max((scrollView.bounds.width - scrollView.contentSize.width) / 2, 0)
        let vertical = max((scrollView.bounds.height - scrollView.contentSize.height) / 2, 0)
        imageView.frame.origin = CGPoint(
            x: scrollView.contentSize.width < scrollView.bounds.width
                ? horizontal : imageView.frame.origin.x,
            y: scrollView.contentSize.height < scrollView.bounds.height
                ? vertical : imageView.frame.origin.y)
    }
}
extension MediaViewerPageController: UIGestureRecognizerDelegate {
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // The dismiss pan owns 1× pages; zoomed content pans inside the scroll view.
        guard let pan = dismissPan, gestureRecognizer === pan else { return true }
        guard scrollView.zoomScale <= 1.01 else { return false }
        // Downward-dominant to begin: a horizontal swipe stays with the pager.
        let velocity = pan.velocity(in: view)
        return velocity.y > 0 && abs(velocity.y) > abs(velocity.x)
    }
}
extension MediaViewerPageController {
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutImage()
    }

    /// The fitted frame: aspect-fit in the scroll view, never upscaled past it.
    /// Re-fits only at 1× with new bounds or a new bitmap: any layout pass mid-zoom
    /// (a chrome toggle repainting the status bar) must not snap the zoom.
    private func layoutImage() {
        guard let image = displayedImage ?? item.thumbnail else { return }
        let bounds = scrollView.bounds.size
        guard bounds.width > 1, bounds.height > 1 else { return }
        guard scrollView.zoomScale <= 1.01,
            bounds != lastFittedBounds || lastFittedImage !== image
        else { return }
        lastFittedBounds = bounds
        lastFittedImage = image
        let width = fittedWidth(for: image)
        let height = width / (image.size.width / max(image.size.height, 1))
        imageView.frame = CGRect(
            x: max((bounds.width - width) / 2, 0),
            y: max((bounds.height - height) / 2, 0),
            width: width, height: max(height, 1))
        scrollView.contentSize = imageView.frame.size
        updateMaxZoom(for: image)
    }
}
#endif
