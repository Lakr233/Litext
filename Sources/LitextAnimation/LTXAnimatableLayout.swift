import CoreGraphics
import CoreText
import Foundation
import Litext

#if !os(watchOS)

    /// Layout subclass that clips the animation region out of the label's pass and routes animating lines to the animator.
    @MainActor
    final class LTXAnimatableTextLayout: TextLabel.Layout {
        weak var label: LTXAnimatableLabel?
        private var cachedLineIndex: LTXLineIndex?
        private var drawingAnimator: (any LTXTextAnimator)?
        private var drawingRange = NSRange(location: NSNotFound, length: 0)
        private var drawingTime: CFTimeInterval = 0

        var lineIndex: LTXLineIndex? {
            if let cachedLineIndex {
                return cachedLineIndex
            }
            let lines = layoutLines
            cachedLineIndex = lines.isEmpty ? nil : LTXLineIndex(lines: lines)
            return cachedLineIndex
        }

        override var containerSize: CGSize {
            didSet {
                guard containerSize != oldValue else { return }
                cachedLineIndex = nil
            }
        }

        override func invalidateLayout() {
            super.invalidateLayout()
            cachedLineIndex = nil
        }

        override func draw(in context: CGContext, visibleRect: CGRect?) {
            guard let rect = visibleRect else {
                super.draw(in: context, visibleRect: nil)
                return
            }
            let clipBox = context.boundingBoxOfClipPath
            // Include lines within `drawingReach` past the clip so tiled drawing renders overflowing ink.
            let visible = rect.intersection(clipBox.insetBy(dx: 0, dy: -drawingReach))
            guard !visible.isNull, !visible.isEmpty else { return }
            let region = label?.animationRegion ?? .null
            guard !region.isNull else {
                super.draw(in: context, visibleRect: visible)
                return
            }
            let excluded = region.intersection(clipBox)
            guard !excluded.isNull, !excluded.isEmpty else {
                super.draw(in: context, visibleRect: visible)
                return
            }
            // Exclude the animation region via even-odd clipping so text in flight is not drawn underneath.
            guard !excluded.contains(visible) else { return }
            context.saveGState()
            context.addRect(clipBox)
            context.addRect(excluded)
            context.clip(using: .evenOdd)
            super.draw(in: context, visibleRect: visible)
            context.restoreGState()
        }

        func drawAnimation(in context: CGContext, visibleRect: CGRect) {
            guard !visibleRect.isNull, !visibleRect.isEmpty, let label, let animator = label.drawingAnimator else { return }
            let time = label.currentTime
            drawingAnimator = animator
            drawingRange = animator.animatingRange ?? NSRange(location: NSNotFound, length: 0)
            drawingTime = time
            super.draw(in: context, visibleRect: visibleRect)
            drawingAnimator = nil

            guard let flipHeight else { return }
            context.saveGState()
            context.textMatrix = .identity
            context.translateBy(x: 0, y: flipHeight)
            context.scaleBy(x: 1, y: -1)
            animator.drawAdditionalContent(in: context, at: time)
            context.restoreGState()
        }

        override func draw(line: CTLine, at index: Int, in context: CGContext) {
            guard let animator = drawingAnimator, drawingRange.location != NSNotFound else {
                super.draw(line: line, at: index, in: context)
                return
            }
            let cfRange = CTLineGetStringRange(line), lineStart = cfRange.location
            guard drawingRange.location < lineStart + cfRange.length, lineStart < NSMaxRange(drawingRange) else {
                super.draw(line: line, at: index, in: context)
                return
            }
            let rect = if let lineIndex, index < lineIndex.count {
                lineIndex.rects[index]
            } else {
                CGRect.null
            }
            let animatedLine = LTXAnimatedLine(
                line: line, index: index, stringRange: NSRange(location: lineStart, length: cfRange.length),
                baselineOrigin: context.textPosition, rect: rect, layout: self,
            )
            let textPosition = context.textPosition
            context.saveGState()
            let didDraw = animator.draw(animatedLine, in: context, at: drawingTime)
            context.restoreGState()
            context.textMatrix = .identity
            context.textPosition = textPosition
            guard !didDraw else { return }
            super.draw(line: line, at: index, in: context)
        }
    }

    /// Character-range index over laid-out lines for O(log n) range lookup and O(1) strip geometry.
    struct LTXLineIndex {
        private(set) var starts: [Int] = [], ends: [Int] = []
        private(set) var rects: [CGRect] = []

        @MainActor
        init(lines: [TextLabel.LayoutLine]) {
            starts = lines.map(\.stringRange.location)
            ends = lines.map { NSMaxRange($0.stringRange) }
            rects = lines.map(\.rect)
        }

        var count: Int {
            starts.count
        }

        func lines(touching range: NSRange) -> Range<Int> {
            guard range.location != NSNotFound, range.location >= 0, !starts.isEmpty else { return 0 ..< 0 }
            let lowerBound = range.location, upperBound = range.length > 0 ? NSMaxRange(range) : range.location + 1
            let first = partitionPoint(ends.count) { ends[$0] > lowerBound }
            let last = partitionPoint(starts.count) { starts[$0] >= upperBound }
            return first < last ? first ..< last : 0 ..< 0
        }

        @MainActor
        func strip(of lines: Range<Int>, in layout: TextLabel.Layout) -> CGRect {
            guard !lines.isEmpty, lines.lowerBound >= 0, lines.upperBound <= count else { return .null }
            let first = layout.viewRect(fromLayoutRect: rects[lines.lowerBound])
            let last = layout.viewRect(fromLayoutRect: rects[lines.upperBound - 1])
            let top = lines.lowerBound > 0
                ? min(first.minY, last.minY, (layout.viewRect(fromLayoutRect: rects[lines.lowerBound - 1]).maxY + first.minY) / 2)
                : min(first.minY, last.minY) - first.height / 2
            let bottom = lines.upperBound < count
                ? max(first.maxY, last.maxY, (last.maxY + layout.viewRect(fromLayoutRect: rects[lines.upperBound]).minY) / 2)
                : max(first.maxY, last.maxY) + last.height / 2
            let minX = min(0, first.minX, last.minX), maxX = max(layout.containerSize.width, first.maxX, last.maxX)
            return CGRect(x: minX, y: top, width: maxX - minX, height: bottom - top)
        }
    }

#endif
