import CoreFoundation
import CoreGraphics
import CoreText
import Foundation
import Litext

#if !os(watchOS)

    /// An effect that animates text changes on an ``LTXAnimatableLabel``.
    @MainActor
    public protocol LTXTextAnimator: AnyObject {
        func animateChange(_ context: LTXAnimationContext, at time: CFTimeInterval)
        func advance(to time: CFTimeInterval, invalidation: LTXInvalidationContext) -> Bool
        var animatingRange: NSRange? { get }
        var additionalContentBounds: CGRect { get }
        func draw(_ line: LTXAnimatedLine, in context: CGContext, at time: CFTimeInterval) -> Bool
        func drawAdditionalContent(in context: CGContext, at time: CFTimeInterval)
        var overdrawInsets: LTXInsets { get }
        func finish()
    }

    public extension LTXTextAnimator {
        var additionalContentBounds: CGRect {
            .null
        }

        func drawAdditionalContent(in _: CGContext, at _: CFTimeInterval) {}
        var overdrawInsets: LTXInsets {
            .zero
        }
    }

    /// A laid-out line passed to an animator, with geometry in CoreText layout space.
    public struct LTXAnimatedLine {
        public let line: CTLine
        public let index: Int
        public let stringRange: NSRange
        public let baselineOrigin: CGPoint
        public let rect: CGRect
        let layout: TextLabel.Layout?

        @MainActor
        public var lineRenderer: TextLabel.LineRenderer? {
            layout?.lineRenderer
        }

        public init(line: CTLine, index: Int, stringRange: NSRange, baselineOrigin: CGPoint, rect: CGRect, layout: TextLabel.Layout? = nil) {
            self.line = line
            self.index = index
            self.stringRange = stringRange
            self.baselineOrigin = baselineOrigin
            self.rect = rect
            self.layout = layout
        }

        /// Draws the line as at rest (renderer background and glyphs, or `CTLineDraw`), restoring text position.
        @MainActor
        public func draw(in context: CGContext) {
            guard let layout, let renderer = layout.lineRenderer else {
                CTLineDraw(line, context)
                return
            }
            drawBackground(in: context)
            let textPosition = context.textPosition
            renderer.drawGlyphs(of: line, at: index, in: context, layout: layout)
            context.textPosition = textPosition
        }

        /// Draws only the line renderer's background, restoring text position.
        @MainActor
        public func drawBackground(in context: CGContext) {
            guard let layout, let renderer = layout.lineRenderer else { return }
            let textPosition = context.textPosition
            renderer.drawBackground(of: line, at: index, in: context, layout: layout)
            context.textPosition = textPosition
        }
    }

    /// Edge distances an effect draws outside its line boxes, in view coordinates.
    public struct LTXInsets: Sendable, Hashable {
        public var top, left, bottom, right: CGFloat

        public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
            self.top = top
            self.left = left
            self.bottom = bottom
            self.right = right
        }

        public init(all value: CGFloat) {
            self.init(top: value, left: value, bottom: value, right: value)
        }

        public static let zero = LTXInsets(top: 0, left: 0, bottom: 0, right: 0)
    }

    extension LTXInsets {
        var sanitized: LTXInsets {
            let clean: (CGFloat) -> CGFloat = { $0.isFinite && $0 > 0 ? $0 : 0 }
            return LTXInsets(top: clean(top), left: clean(left), bottom: clean(bottom), right: clean(right))
        }

        func outset(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX - left, y: rect.minY - top, width: rect.width + left + right, height: rect.height + top + bottom)
        }
    }

    /// Context describing a single text change for policies and animators.
    @MainActor
    public struct LTXAnimationContext {
        @MainActor
        private final class LazyValues {
            private let previousText, currentText: NSAttributedString
            private var reducedMotionProvider: (@MainActor () -> Bool)?
            private var computedChange: LTXTextChange?
            private var computedReducedMotion: Bool?

            init(previousText: NSAttributedString, currentText: NSAttributedString, reducedMotionProvider: @escaping @MainActor () -> Bool) {
                self.previousText = previousText
                self.currentText = currentText
                self.reducedMotionProvider = reducedMotionProvider
            }

            var change: LTXTextChange {
                if let computedChange {
                    return computedChange
                }
                let value = LTXTextChange(from: previousText, to: currentText)
                computedChange = value
                return value
            }

            var prefersReducedMotion: Bool {
                if let computedReducedMotion {
                    return computedReducedMotion
                }
                let value = reducedMotionProvider?() ?? false
                computedReducedMotion = value
                reducedMotionProvider = nil
                return value
            }

            func resolveReducedMotion() {
                _ = prefersReducedMotion
            }
        }

        private enum Storage {
            case eager(change: LTXTextChange, prefersReducedMotion: Bool)
            case lazy(LazyValues)
        }

        private let storage: Storage
        public let previousIdentity, identity: AnyHashable?
        public let previousLayout, layout: TextLabel.Layout
        public let isInWindow, areAnimationsEnabled, wasAnimating: Bool

        public var change: LTXTextChange {
            switch storage {
            case let .eager(change, _): change
            case let .lazy(values): values.change
            }
        }

        public var prefersReducedMotion: Bool {
            switch storage {
            case let .eager(_, prefersReducedMotion): prefersReducedMotion
            case let .lazy(values): values.prefersReducedMotion
            }
        }

        public init(
            change: LTXTextChange, previousIdentity: AnyHashable?, identity: AnyHashable?,
            previousLayout: TextLabel.Layout, layout: TextLabel.Layout,
            isInWindow: Bool, areAnimationsEnabled: Bool, prefersReducedMotion: Bool, wasAnimating: Bool,
        ) {
            storage = .eager(change: change, prefersReducedMotion: prefersReducedMotion)
            self.previousIdentity = previousIdentity
            self.identity = identity
            self.previousLayout = previousLayout
            self.layout = layout
            self.isInWindow = isInWindow
            self.areAnimationsEnabled = areAnimationsEnabled
            self.wasAnimating = wasAnimating
        }

        init(
            previousText: NSAttributedString, currentText: NSAttributedString,
            previousIdentity: AnyHashable?, identity: AnyHashable?,
            previousLayout: TextLabel.Layout, layout: TextLabel.Layout,
            isInWindow: Bool, areAnimationsEnabled: Bool,
            prefersReducedMotion: @escaping @MainActor () -> Bool, wasAnimating: Bool,
        ) {
            storage = .lazy(LazyValues(previousText: previousText, currentText: currentText, reducedMotionProvider: prefersReducedMotion))
            self.previousIdentity = previousIdentity
            self.identity = identity
            self.previousLayout = previousLayout
            self.layout = layout
            self.isInWindow = isInWindow
            self.areAnimationsEnabled = areAnimationsEnabled
            self.wasAnimating = wasAnimating
        }

        func resolveReducedMotion() {
            if case let .lazy(values) = storage {
                values.resolveReducedMotion()
            }
        }

        public var isIdentityChange: Bool {
            previousIdentity != identity
        }
    }

    /// Decides whether a text change on an ``LTXAnimatableLabel`` should animate.
    @MainActor
    public protocol LTXAnimationPolicy {
        func shouldAnimate(_ context: LTXAnimationContext) -> Bool
    }

    /// Default policy: animates in-window, enabled, same-identity non-replacements with an insertion or active animation.
    public struct LTXDefaultAnimationPolicy: LTXAnimationPolicy, Sendable {
        public init() {}

        public func shouldAnimate(_ context: LTXAnimationContext) -> Bool {
            context.isInWindow && context.areAnimationsEnabled && !context.isIdentityChange
                && !context.change.isReplacement && (context.change.hasInsertion || context.wasAnimating)
        }
    }

    /// An animation policy backed by a closure.
    public struct LTXClosureAnimationPolicy: LTXAnimationPolicy {
        private let body: @MainActor (LTXAnimationContext) -> Bool
        public init(_ body: @escaping @MainActor (LTXAnimationContext) -> Bool) {
            self.body = body
        }

        public func shouldAnimate(_ context: LTXAnimationContext) -> Bool {
            body(context)
        }
    }

    /// Collects the regions an animator wants redrawn during a single frame.
    @MainActor
    public final class LTXInvalidationContext {
        private(set) var dirtyRect: CGRect = .null
        private(set) var invalidatesAll = false
        private var layout: TextLabel.Layout?
        private var insets: LTXInsets = .zero

        init() {}

        func reset(layout: TextLabel.Layout?, insets: LTXInsets = .zero) {
            dirtyRect = .null
            invalidatesAll = false
            self.layout = layout
            self.insets = insets
        }

        /// Marks the line strips touching UTF-16 `range` (widened by `overdrawInsets`) as needing redraw.
        public func invalidateCharacters(in range: NSRange) {
            guard !invalidatesAll else { return }
            guard let animatable = layout as? LTXAnimatableTextLayout else {
                invalidatesAll = true
                return
            }
            guard let lineIndex = animatable.lineIndex else { return }
            let lines = lineIndex.lines(touching: range)
            guard !lines.isEmpty else { return }
            dirtyRect = dirtyRect.union(insets.outset(lineIndex.strip(of: lines, in: animatable)))
        }

        /// Marks `rect` (in label coordinates) as needing redraw within the animation region.
        public func invalidate(_ rect: CGRect) {
            guard !invalidatesAll, rect.isFiniteNonEmpty else { return }
            dirtyRect = dirtyRect.union(rect)
        }

        /// Marks the entire animation region as needing redraw.
        public func invalidateAll() {
            invalidatesAll = true
        }
    }

#endif
