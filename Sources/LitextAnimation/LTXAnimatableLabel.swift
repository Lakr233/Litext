import CoreFoundation
import CoreGraphics
import Foundation
import Litext
import QuartzCore

#if !os(watchOS)
    public import DisplayLink

    #if canImport(UIKit)
        import UIKit
    #elseif canImport(AppKit)
        import AppKit
    #endif

    /// A `TextLabelView` that animates text changes with an ``LTXTextAnimator`` driven by a display link.
    @MainActor
    open class LTXAnimatableLabel: TextLabelView {
        /// The effect animating text changes, or `nil` for plain `TextLabelView` behavior.
        open var animator: (any LTXTextAnimator)? {
            didSet {
                guard animator !== oldValue, isAnimating else { return }
                oldValue?.finish()
                stopAnimating()
            }
        }

        /// Decides whether each text change animates. Defaults to ``LTXDefaultAnimationPolicy``.
        open var animationPolicy: any LTXAnimationPolicy = LTXDefaultAnimationPolicy()

        /// Content identity used to suppress animations when a reused label displays a different item.
        open var animationIdentity: AnyHashable? {
            didSet {
                guard animationIdentity != oldValue else { return }
                finishAnimations()
            }
        }

        /// Preferred display link frame rate range while animating.
        open var preferredFrameRateRange = DisplayLinkFrameRateRange(minimum: 30, maximum: 120, preferred: 60) {
            didSet { displayLink?.preferredFrameRateRange = preferredFrameRateRange }
        }

        /// Whether any text animation is currently in flight (KVO-compliant).
        @objc public private(set) dynamic var isAnimating = false

        /// Sets the text, animating only when `animated` is `true` and ``animationPolicy`` allows it.
        open func setAttributedText(_ text: NSAttributedString, animated: Bool) {
            assign(animated: animated) { attributedText = text }
        }

        /// Sets the text from a pre-built `TextLabel.Layout`, preserving this label's animatable layout.
        open func setTextLayout(_ layout: TextLabel.Layout, animated: Bool) {
            assign(animated: animated) { setTextLayout(layout) }
        }

        /// Sets the text from a `TextLabel.PreparedLayout`, adopting its typesetting caches without re-typesetting.
        open func setPreparedLayout(_ prepared: TextLabel.PreparedLayout, animated: Bool) {
            assign(animated: animated) { setPreparedLayout(prepared) }
        }

        private func assign(animated: Bool, _ apply: () -> Void) {
            guard !animated else {
                apply()
                return
            }
            isAssigningWithoutAnimation = true
            apply()
            isAssigningWithoutAnimation = false
            finishAnimations()
        }

        /// Immediately finishes any active animation and restores final text.
        open func finishAnimations() {
            guard isAnimating else { return }
            animator?.finish()
            stopAnimating()
        }

        override open var attributedText: NSAttributedString {
            willSet { layoutBeforeChange = textLayout }
            didSet {
                let previousLayout = layoutBeforeChange ?? textLayout
                layoutBeforeChange = nil
                textDidChange(from: oldValue, previousLayout: previousLayout)
            }
        }

        override open func makeTextLayout(_ attributedText: NSAttributedString) -> TextLabel.Layout {
            let layout = LTXAnimatableTextLayout(attributedString: attributedText)
            layout.label = self
            return layout
        }

        // MARK: - Internal state

        private(set) var displayLink: DisplayLink?
        private var displayLinkTarget: LTXDisplayLinkTarget?
        var currentTime: CFTimeInterval = 0
        var clock: () -> CFTimeInterval = { CACurrentMediaTime() }
        var reducedMotionOverride: Bool?
        var displayScaleOverride: CGFloat?
        let invalidation = LTXInvalidationContext()
        var animationLayer: LTXAnimationLayer?
        var animationRegion: CGRect = .null
        var labelDisplayRequestCount = 0, animationLayerDisplayRequestCount = 0
        private var layoutBeforeChange: TextLabel.Layout?
        private var identityOfDisplayedText: AnyHashable?
        private var isAssigningWithoutAnimation = false, isObservingReducedMotion = false, isObservingDisplayScale = false

        var drawingAnimator: (any LTXTextAnimator)? {
            isAnimating ? animator : nil
        }

        private func textDidChange(from previousText: NSAttributedString, previousLayout: TextLabel.Layout) {
            let previousIdentity = identityOfDisplayedText
            identityOfDisplayedText = animationIdentity
            guard textLayout !== previousLayout, let animator, !isAssigningWithoutAnimation else { return }
            let isInWindow = window != nil, areAnimationsEnabled = Self.platformAllowsAnimations
            // Fast path for the default policy before building a context or diffing text.
            if animationPolicy is LTXDefaultAnimationPolicy,
               !isInWindow || !areAnimationsEnabled || previousIdentity != animationIdentity
            {
                finishAnimations()
                return
            }
            let context = LTXAnimationContext(
                previousText: previousText, currentText: attributedText,
                previousIdentity: previousIdentity, identity: animationIdentity,
                previousLayout: previousLayout, layout: textLayout,
                isInWindow: isInWindow, areAnimationsEnabled: areAnimationsEnabled,
                prefersReducedMotion: { [weak self] in self?.prefersReducedMotion ?? false }, wasAnimating: isAnimating,
            )
            guard animationPolicy.shouldAnimate(context) else {
                finishAnimations()
                return
            }
            context.resolveReducedMotion()
            currentTime = clock()
            animator.animateChange(context, at: currentTime)
            startAnimating()
        }

        private static var platformAllowsAnimations: Bool {
            #if canImport(UIKit)
                UIView.areAnimationsEnabled
            #else
                true
            #endif
        }

        var prefersReducedMotion: Bool {
            #if canImport(UIKit)
                reducedMotionOverride ?? UIAccessibility.isReduceMotionEnabled
            #else
                reducedMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            #endif
        }

        private func startAnimating() {
            if !isAnimating {
                isAnimating = true
                observeReducedMotion(true)
            }
            updateAnimationRegion()
            guard displayLink == nil else { return }
            displayLinkTarget = displayLinkTarget ?? LTXDisplayLinkTarget(label: self)
            let link = DisplayLink(context: .view(self), preferredFrameRateRange: preferredFrameRateRange)
            link.delegate = displayLinkTarget
            displayLink = link
        }

        private func stopAnimating() {
            guard isAnimating else { return }
            displayLink = nil
            invalidation.reset(layout: nil)
            isAnimating = false
            removeAnimationLayer()
            observeReducedMotion(false)
        }

        func displayLinkDidUpdate(_ frame: DisplayLinkFrame) {
            guard isAnimating, let animator else {
                stopAnimating()
                return
            }
            currentTime = frame.targetTimestamp
            invalidation.reset(layout: textLayout, insets: animator.overdrawInsets.sanitized)
            guard animator.advance(to: currentTime, invalidation: invalidation) else {
                stopAnimating()
                return
            }
            guard !updateAnimationRegion(), invalidation.invalidatesAll || !invalidation.dirtyRect.isNull else { return }
            setNeedsAnimationLayerDisplay(in: invalidation.invalidatesAll ? nil : invalidation.dirtyRect)
        }

        func windowDidChange() {
            guard window != nil else {
                finishAnimations()
                return
            }
            displayScaleDidChange()
        }

        func displayScaleDidChange() {
            guard let animationLayer, animationLayer.contentsScale != backingScale else { return }
            animationLayer.contentsScale = backingScale
            updateAnimationRegion()
            setNeedsAnimationLayerDisplay()
        }

        private func observeReducedMotion(_ observes: Bool) {
            guard observes != isObservingReducedMotion else { return }
            isObservingReducedMotion = observes
            #if canImport(UIKit)
                let center = NotificationCenter.default, name = UIAccessibility.reduceMotionStatusDidChangeNotification
            #else
                let center = NSWorkspace.shared.notificationCenter, name = NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
            #endif
            if observes {
                center.addObserver(self, selector: #selector(reducedMotionStatusDidChange), name: name, object: nil)
            } else {
                center.removeObserver(self, name: name, object: nil)
            }
        }

        @objc func reducedMotionStatusDidChange() {
            guard prefersReducedMotion else { return }
            finishAnimations()
        }

        func layoutDidChange() {
            guard isAnimating else { return }
            updateAnimationRegion()
            layoutAnimationLayer()
        }

        var backingScale: CGFloat {
            #if os(visionOS)
                let scale = traitCollection.displayScale
            #elseif canImport(UIKit)
                let scale = window?.screen.scale ?? traitCollection.displayScale
            #else
                let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
            #endif
            return displayScaleOverride ?? (scale > 0 ? scale : 1)
        }

        // MARK: - Platform hooks

        #if canImport(UIKit)
            override open func didMoveToWindow() {
                super.didMoveToWindow()
                windowDidChange()
            }

            override open func layoutSubviews() {
                super.layoutSubviews()
                layoutDidChange()
            }

            override open func setNeedsDisplay() {
                super.setNeedsDisplay()
                labelDisplayRequestCount += 1
                setNeedsAnimationLayerDisplay()
            }

            #if !os(visionOS)
                override open func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
                    super.traitCollectionDidChange(previousTraitCollection)
                    if #unavailable(iOS 17.0, tvOS 17.0) {
                        displayScaleDidChange()
                    }
                }
            #endif

            func observeDisplayScale() {
                guard !isObservingDisplayScale else { return }
                if #available(iOS 17.0, tvOS 17.0, visionOS 1.0, *) {
                    isObservingDisplayScale = true
                    registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _) in self.displayScaleDidChange() }
                }
            }
        #else
            override open var needsDisplay: Bool {
                get { super.needsDisplay }
                set {
                    super.needsDisplay = newValue
                    guard newValue else { return }
                    labelDisplayRequestCount += 1
                    setNeedsAnimationLayerDisplay()
                }
            }

            override open func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                windowDidChange()
            }

            override open func viewDidChangeBackingProperties() {
                super.viewDidChangeBackingProperties()
                displayScaleDidChange()
            }

            override open func layout() {
                super.layout()
                layoutDidChange()
            }
        #endif

        // MARK: - Animation layer & region

        func currentAnimationRegion() -> CGRect {
            guard isAnimating, let animator else { return .null }
            var region: CGRect = if let range = animator.animatingRange, let layout = textLayout as? LTXAnimatableTextLayout,
                                    let index = layout.lineIndex, case let lines = index.lines(touching: range), !lines.isEmpty
            {
                index.strip(of: lines, in: layout)
            } else {
                .null
            }
            let additional = animator.additionalContentBounds
            if additional.isFiniteNonEmpty {
                region = region.union(additional)
            }
            guard !region.isNull, !region.isEmpty else { return .null }
            region = animator.overdrawInsets.sanitized.outset(region)
            let scale = backingScale
            let minX = (region.minX * scale).rounded(.down) / scale, minY = (region.minY * scale).rounded(.down) / scale
            let maxX = (region.maxX * scale).rounded(.up) / scale, maxY = (region.maxY * scale).rounded(.up) / scale
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }

        @discardableResult
        func updateAnimationRegion() -> Bool {
            let region = currentAnimationRegion()
            guard region != animationRegion else { return false }
            let previous = animationRegion
            animationRegion = region
            if !region.isNull {
                let layer = animationLayer ?? makeAnimationLayer()
                layer.region = region
                layer.isHidden = false
                layoutAnimationLayer()
                setNeedsAnimationLayerDisplay()
            } else {
                animationLayer?.isHidden = true
            }
            setNeedsLabelDisplay(in: previous.union(region))
            return true
        }

        func removeAnimationLayer() {
            let previous = animationRegion
            animationRegion = .null
            animationLayer?.removeFromSuperlayer()
            animationLayer = nil
            setNeedsLabelDisplay(in: previous)
        }

        private func makeAnimationLayer() -> LTXAnimationLayer {
            let layer = LTXAnimationLayer()
            layer.label = self
            layer.isOpaque = false
            layer.contentsScale = backingScale
            // Behind selection, link highlight, and attachment sublayers (zPosition 0).
            layer.zPosition = -1
            #if canImport(UIKit)
                self.layer.insertSublayer(layer, at: 0)
                observeDisplayScale()
            #else
                wantsLayer = true
                self.layer?.insertSublayer(layer, at: 0)
            #endif
            animationLayer = layer
            return layer
        }

        func layoutAnimationLayer() {
            guard let layer = animationLayer, let hostLayer = layer.superlayer, !layer.region.isNull else { return }
            var frame = layer.region
            frame.origin.y = hostLayer.contentsAreFlipped() ? frame.origin.y : hostLayer.bounds.height - layer.region.maxY
            guard layer.assignedFrame != frame else { return }
            layer.assignedFrame = frame
            layer.frame = frame
        }

        func setNeedsAnimationLayerDisplay(in rect: CGRect? = nil) {
            guard let animationLayer, !animationLayer.isHidden else { return }
            if let rect {
                let clipped = rect.intersection(animationLayer.region)
                guard !clipped.isNull, !clipped.isEmpty else { return }
                animationLayer.setNeedsDisplay(animationLayer.layerRect(fromViewRect: clipped))
            } else {
                animationLayer.setNeedsDisplay()
            }
            animationLayerDisplayRequestCount += 1
        }

        func setNeedsLabelDisplay(in rect: CGRect) {
            let clipped = rect.intersection(bounds)
            guard !clipped.isNull, !clipped.isEmpty else { return }
            labelDisplayRequestCount += 1
            setNeedsDisplay(clipped)
        }

        func drawAnimation(in context: CGContext, layer: LTXAnimationLayer) {
            let size = bounds.size, region = layer.region
            guard size.width.isFinite, size.height.isFinite, size.width >= 0, size.height >= 0,
                  textLayout.containerSize == size, !region.isNull, let textLayout = textLayout as? LTXAnimatableTextLayout
            else { return }
            context.saveGState()
            defer { context.restoreGState() }
            if !layer.contentsAreFlipped() {
                context.translateBy(x: 0, y: layer.bounds.height)
                context.scaleBy(x: 1, y: -1)
            }
            context.translateBy(x: -region.minX, y: -region.minY)
            let visibleRect = context.boundingBoxOfClipPath.intersection(region)
            // Make the view's traits/appearance current so dynamic colors resolve properly.
            #if canImport(UIKit)
                traitCollection.performAsCurrent {
                    UIGraphicsPushContext(context)
                    textLayout.drawAnimation(in: context, visibleRect: visibleRect)
                    UIGraphicsPopContext()
                }
            #else
                effectiveAppearance.performAsCurrentDrawingAppearance {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                    textLayout.drawAnimation(in: context, visibleRect: visibleRect)
                    NSGraphicsContext.restoreGraphicsState()
                }
            #endif
        }
    }

    /// Sublayer drawing only the animating region so per-frame updates avoid redrawing the full label.
    final class LTXAnimationLayer: CALayer {
        nonisolated(unsafe) weak var label: LTXAnimatableLabel?
        nonisolated(unsafe) var region: CGRect = .null, assignedFrame: CGRect = .null

        override init() {
            super.init()
        }

        override init(layer: Any) {
            super.init(layer: layer)
            guard let other = layer as? LTXAnimationLayer else { return }
            label = other.label
            region = other.region
            assignedFrame = other.assignedFrame
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        override func action(forKey _: String) -> (any CAAction)? {
            nil
        }

        override func draw(in context: CGContext) {
            nonisolated(unsafe) let context = context, layer = self
            MainActor.assumeIsolated { layer.label?.drawAnimation(in: context, layer: layer) }
        }

        func layerRect(fromViewRect rect: CGRect) -> CGRect {
            let local = rect.offsetBy(dx: -region.minX, dy: -region.minY)
            guard !contentsAreFlipped() else { return local }
            return CGRect(x: local.minX, y: bounds.height - local.maxY, width: local.width, height: local.height)
        }
    }

    /// Forwards display link frames without retaining the label or exposing `DisplayLinkDelegate`.
    @MainActor
    final class LTXDisplayLinkTarget: DisplayLinkDelegate {
        weak var label: LTXAnimatableLabel?
        init(label: LTXAnimatableLabel) {
            self.label = label
        }

        func displayLink(_: DisplayLink, didUpdate frame: DisplayLinkFrame) {
            label?.displayLinkDidUpdate(frame)
        }
    }

#endif
