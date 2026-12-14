//
//  Created by Lakr233 & Helixform on 2025/2/18.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreGraphics
import CoreText
import Foundation
import QuartzCore

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

private struct RegionKey: Hashable {
    let kind: TextLabel.HighlightRegion.Kind
    let location: Int
}

private struct LineMetrics {
    var ascent: CGFloat
    var descent: CGFloat
    var leading: CGFloat
    var width: CGFloat
    var trailingWhitespaceWidth: CGFloat
    var minX: CGFloat

    /// Line box in CoreText layout space (lower-left origin); leading sits below descent, zero on the last line.
    func rect(at origin: CGPoint, includingLeading: Bool = true) -> CGRect {
        let trailingGap = includingLeading ? leading : 0
        return CGRect(x: origin.x + minX, y: origin.y - descent - trailingGap, width: width, height: ascent + descent + trailingGap)
    }

    /// `rect(at:includingLeading:)` with hanging trailing whitespace trimmed to the container edge.
    func clippedRect(at origin: CGPoint, containerWidth: CGFloat, includingLeading: Bool = true) -> CGRect {
        let box = rect(at: origin, includingLeading: includingLeading)
        let minX = max(box.minX, min(0, origin.x))
        let maxX = min(box.maxX, max(containerWidth, origin.x + width - trailingWhitespaceWidth))
        return CGRect(x: minX, y: box.minY, width: max(maxX - minX, 0), height: box.height)
    }
}

private extension CGRect {
    func clippedHorizontally(to box: CGRect) -> CGRect {
        let clippedMinX = Swift.min(Swift.max(minX, box.minX), box.maxX)
        let clippedMaxX = Swift.max(Swift.min(maxX, box.maxX), clippedMinX)
        return CGRect(x: clippedMinX, y: minY, width: clippedMaxX - clippedMinX, height: height)
    }
}

private extension ClosedRange<CGFloat> {
    func union(_ other: Self) -> Self {
        Swift.min(lowerBound, other.lowerBound) ... Swift.max(upperBound, other.upperBound)
    }
}

private enum SelectionGeometry { case caretOffsets, caretEdges, glyphs }

private struct HighlightRegionTemplate: @unchecked Sendable {
    let kind: TextLabel.HighlightRegion.Kind
    let attributes: [NSAttributedString.Key: Any]
    let stringRange: NSRange
    var rects: [CGRect]
}

private struct CachedHighlightTemplates: @unchecked Sendable {
    let containerWidth: CGFloat
    let templates: [HighlightRegionTemplate]
}

private final class HighlightTemplateCache: @unchecked Sendable {
    var entry: CachedHighlightTemplates?
}

private struct FrameFill: @unchecked Sendable {
    var lines: [CTLine]
    var lineOrigins: [CGPoint]
    var lineMetrics: [LineMetrics]
    var pathSize: CGSize
    var measuredSize: CGSize
    var unbrokenWidth: CGFloat
    var isComplete: Bool
    var hasSoftWrap: Bool = false
    var lineBoxesAreOrdered: Bool = true
    var linePasses: [Int] = []
    var passLengths: [Int: Int] = [:]
    var highlightCache = HighlightTemplateCache()

    static var empty: FrameFill {
        FrameFill(lines: [], lineOrigins: [], lineMetrics: [], pathSize: .zero, measuredSize: .zero, unbrokenWidth: 0, isComplete: false)
    }
}

private struct TailPass {
    var lines: [CTLine]
    var origins: [CGPoint]
    var metrics: [LineMetrics]
    var isComplete: Bool
}

private struct TypesettingSource {
    let string: NSAttributedString
    let fills: [FrameFill]
    let attachmentMetrics: [AttachmentMetrics]
    let usesFrameDerivedMeasurement: Bool
}

private struct AttachmentMetrics: Equatable, Sendable {
    var location: Int
    var size: CGSize
    var descent: CGFloat?
}

private struct PassContext {
    let attributedString: NSAttributedString
    let typesetString: NSAttributedString
    let usesFrameDerivedMeasurement: Bool
}

private struct ImmutableTypesetting: @unchecked Sendable {
    let typesetString: NSAttributedString
    let framesetter: CTFramesetter?
    let passFramesetters: [NSRange: CTFramesetter]
    let fill: FrameFill?
    let suggestedSizeCache: (input: CGSize, output: CGSize)?
    let suggestedSizeHistory: [(input: CGSize, output: CGSize)]
    let naturalSizeCache: CGSize?
    let naturalUnbrokenWidth: CGFloat?
    let attachmentMetrics: [AttachmentMetrics]
    let hasAttachmentAttribute: Bool
    let hasHighlightAttributes: Bool?
    let hasLineDrawingActions: Bool?
    let usesFrameDerivedMeasurement: Bool?
    let runDelegateLocations: [Int]?
}

public extension TextLabel {
    /// One laid-out glyph run in CoreText layout space (lower-left origin).
    @MainActor
    struct LayoutRun {
        public let lineIndex: Int
        public let attributes: [NSAttributedString.Key: Any]
        public let stringRange: NSRange
        /// The run's typographic box.
        public let rect: CGRect
        /// The line's typographic box (excluding leading, with hanging whitespace clipped).
        public let lineRect: CGRect
    }

    /// One laid-out line in CoreText layout space (lower-left origin).
    @MainActor
    struct LayoutLine {
        /// Zero-based line index from top to bottom.
        public let index: Int
        /// The UTF-16 range covered by this line.
        public let stringRange: NSRange
        /// The line's typographic box (excluding leading, with hanging whitespace clipped).
        public let rect: CGRect
        /// Baseline origin passed to `CTLineDraw`.
        public let baselineOrigin: CGPoint
        /// The typeset `CTLine` shared with the layout.
        public let line: CTLine
    }
}

extension TextLabel {
    /// Measures, lays out, and draws an attributed string with CoreText.
    @MainActor
    open class Layout: NSObject {
        /// An immutable snapshot of the string the layout was created with.
        open private(set) var attributedString: NSAttributedString

        /// Link and attachment highlight regions populated by `updateHighlightRegions()`.
        open var highlightRegions: [TextLabel.HighlightRegion] {
            _highlightRegions
        }

        /// Optional custom renderer for each line; `nil` draws with `CTLineDraw`.
        public final var lineRenderer: TextLabel.LineRenderer?

        package var drawingReach: CGFloat = 0

        /// The layout container size; zero or `.greatestFiniteMagnitude` leaves a dimension unconstrained.
        open var containerSize: CGSize {
            didSet {
                guard containerSize != oldValue else { return }
                generateLayout()
            }
        }

        private let typesetString: NSAttributedString
        private var cachedFramesetter: CTFramesetter?
        private var framesetter: CTFramesetter {
            Self.cached(&cachedFramesetter) { CTFramesetterCreateWithAttributedString(typesetString) }
        }

        private(set) var passFramesetters: [NSRange: CTFramesetter] = [:]
        private var typesettingSource: TypesettingSource?
        private var attachmentMetrics: [AttachmentMetrics] = []
        private var hasAttachmentAttribute = false
        private var adoptedFill: FrameFill?
        private(set) var reusedLineCount = 0
        var retainedTextLength: Int {
            adoptedFill?.passLengths.values.reduce(0, +) ?? 0
        }

        static var cloningSource: TextLabel.Layout?
        static var preparedSource: TextLabel.PreparedLayout?

        private var lines: [CTLine] = []
        private var lineOrigins: [CGPoint] = []
        private var lineMetrics: [LineMetrics] = []
        private(set) var lineBoxesAreOrdered = true
        private var _highlightRegions: [TextLabel.HighlightRegion] = []
        private var suggestedSizeCache: (input: CGSize, output: CGSize)?
        private var suggestedSizeHistory: [(input: CGSize, output: CGSize)] = []
        private var naturalSizeCache: CGSize?
        private var naturalUnbrokenWidth: CGFloat?
        private var measurementFill: FrameFill?

        private(set) var generation: Int
        private static var lastGeneration = 0

        private var _hasLineDrawingActions: Bool?
        private var hasLineDrawingActions: Bool {
            Self.cached(&_hasLineDrawingActions) { Self.attributedStringHasLineDrawingActions(attributedString) }
        }

        private var _hasHighlightAttributes: Bool?
        private var hasHighlightAttributes: Bool {
            Self.cached(&_hasHighlightAttributes) { hasAttachmentAttribute || Self.containsAttribute(.link, in: attributedString) { _ in true } }
        }

        private var _usesFrameDerivedMeasurement: Bool?
        private var usesFrameDerivedMeasurement: Bool {
            Self.cached(&_usesFrameDerivedMeasurement) { Self.frameDerivedMeasurementIsSafe(in: attributedString) }
        }

        @inline(__always)
        private nonisolated static func cached<T>(_ slot: inout T?, compute: () -> T) -> T {
            if let existing = slot {
                return existing
            }
            let value = compute()
            slot = value
            return value
        }

        private static let suggestedSizeHistoryLimit = 4
        private nonisolated static let maxLayoutDimension: CGFloat = 1_000_000
        private nonisolated static let maxLayoutHeight: CGFloat = 100_000_000

        private nonisolated(unsafe) static let linkRunKey = NSAttributedString.Key.link.rawValue as CFString
        private nonisolated(unsafe) static let attachmentRunKey = NSAttributedString.Key.litextAttachment.rawValue as CFString
        private static let lineDrawingRunKey = NSAttributedString.Key.litextLineDrawingAction.rawValue as CFString

        /// Creates a layout from an immutable snapshot of `attributedString`.
        public init(attributedString: NSAttributedString) {
            let adopted: (NSAttributedString, ImmutableTypesetting)? =
                if let source = Self.cloningSource, source.attributedString === attributedString {
                    (source.attributedString, source.immutableTypesetting)
                } else if let prepared = Self.preparedSource, prepared.attributedString === attributedString {
                    (prepared.attributedString, prepared.typesetting)
                } else {
                    nil
                }
            if let (sharedString, artifact) = adopted {
                self.attributedString = sharedString
                typesetString = artifact.typesetString
                containerSize = .zero
                generation = Self.makeGeneration()
                hasAttachmentAttribute = artifact.hasAttachmentAttribute
                super.init()
                adoptImmutableTypesetting(artifact)
                return
            }
            let snapshot = attributedString.copy() as! NSAttributedString
            self.attributedString = snapshot
            typesetString = Self.typesettingString(for: snapshot)
            containerSize = .zero
            let synced = Self.syncAttachmentRunMetrics(in: snapshot)
            attachmentMetrics = synced.metrics
            hasAttachmentAttribute = synced.hasAttachmentAttribute
            generation = Self.makeGeneration()
            super.init()
        }

        /// Creates a layout from typesetting prepared ahead of time, on or off the main thread.
        public convenience init(prepared: TextLabel.PreparedLayout) {
            Self.preparedSource = prepared
            defer { Self.preparedSource = nil }
            self.init(attributedString: prepared.attributedString)
        }

        /// Adopts immutable CoreText typesetting and caches from `source` when text and attachment metrics match.
        public final func adoptTypesetting(from source: TextLabel.Layout) {
            guard source !== self,
                  source.attributedString === attributedString || source.attributedString.isEqual(to: attributedString)
            else { return }
            adoptImmutableTypesetting(source.immutableTypesetting)
        }

        /// Adopts immutable CoreText typesetting and caches from `prepared` when text and attachment metrics match.
        public final func adoptPreparedLayout(_ prepared: TextLabel.PreparedLayout) {
            guard prepared.attributedString === attributedString || prepared.attributedString.isEqual(to: attributedString)
            else { return }
            adoptImmutableTypesetting(prepared.typesetting)
        }

        private var immutableTypesetting: ImmutableTypesetting {
            ImmutableTypesetting(
                typesetString: typesetString, framesetter: cachedFramesetter, passFramesetters: passFramesetters,
                fill: measurementFill ?? adoptedFill, suggestedSizeCache: suggestedSizeCache, suggestedSizeHistory: suggestedSizeHistory,
                naturalSizeCache: naturalSizeCache, naturalUnbrokenWidth: naturalUnbrokenWidth, attachmentMetrics: attachmentMetrics,
                hasAttachmentAttribute: hasAttachmentAttribute, hasHighlightAttributes: _hasHighlightAttributes,
                hasLineDrawingActions: _hasLineDrawingActions, usesFrameDerivedMeasurement: _usesFrameDerivedMeasurement, runDelegateLocations: _runDelegateLocations,
            )
        }

        private func adoptImmutableTypesetting(_ source: ImmutableTypesetting) {
            _hasLineDrawingActions = source.hasLineDrawingActions
            _hasHighlightAttributes = source.hasHighlightAttributes
            _usesFrameDerivedMeasurement = source.usesFrameDerivedMeasurement
            _runDelegateLocations = source.runDelegateLocations
            hasAttachmentAttribute = source.hasAttachmentAttribute

            if source.hasAttachmentAttribute {
                let synced = Self.syncAttachmentRunMetrics(in: attributedString)
                attachmentMetrics = synced.metrics
                guard synced.metrics == source.attachmentMetrics else { return }
            } else {
                attachmentMetrics = []
            }

            cachedFramesetter = cachedFramesetter ?? source.framesetter
            if passFramesetters.isEmpty, !source.passFramesetters.isEmpty {
                passFramesetters = source.passFramesetters
            }
            measurementFill = measurementFill ?? source.fill
            suggestedSizeCache = suggestedSizeCache ?? source.suggestedSizeCache
            if suggestedSizeHistory.isEmpty, !source.suggestedSizeHistory.isEmpty {
                suggestedSizeHistory = source.suggestedSizeHistory
            }
            if naturalSizeCache == nil {
                naturalSizeCache = source.naturalSizeCache
                naturalUnbrokenWidth = source.naturalUnbrokenWidth
            }
        }

        var hasReusableTypesetting: Bool {
            cachedFramesetter != nil || !passFramesetters.isEmpty || measurementFill != nil || adoptedFill != nil
        }

        /// Clears all caches, rebuilds the framesetter, and regenerates layout for `containerSize`.
        open func invalidateLayout() {
            suggestedSizeCache = nil
            suggestedSizeHistory.removeAll()
            naturalSizeCache = nil
            naturalUnbrokenWidth = nil
            measurementFill = nil
            adoptedFill = nil
            typesettingSource = nil
            // CoreText caches run-delegate metrics per framesetter, so re-syncing requires a fresh framesetter.
            let synced = Self.syncAttachmentRunMetrics(in: attributedString)
            attachmentMetrics = synced.metrics
            hasAttachmentAttribute = synced.hasAttachmentAttribute
            cachedFramesetter = nil
            passFramesetters.removeAll()
            generateLayout()
        }

        /// Reuses unchanged leading paragraphs from `previous` when typesetting this layout.
        public final func reuseTypesetting(from previous: TextLabel.Layout) {
            guard previous !== self else { return }
            let fills = [previous.adoptedFill, previous.measurementFill].compactMap(\.self).filter(\.isComplete)
            guard !fills.isEmpty else {
                typesettingSource = previous.typesettingSource
                return
            }
            typesettingSource = TypesettingSource(
                string: previous.attributedString,
                fills: fills,
                attachmentMetrics: previous.attachmentMetrics,
                usesFrameDerivedMeasurement: previous.usesFrameDerivedMeasurement,
            )
        }

        private static func syncAttachmentRunMetrics(in string: NSAttributedString) -> (metrics: [AttachmentMetrics], hasAttachmentAttribute: Bool) {
            guard string.length > 0 else { return ([], false) }
            var metrics: [AttachmentMetrics] = []
            var hasAttachmentAttribute = false
            string.enumerateAttribute(.litextAttachment, in: NSRange(location: 0, length: string.length), options: []) { value, range, _ in
                guard let value else { return }
                hasAttachmentAttribute = true
                guard let attachment = value as? TextLabel.Attachment else { return }
                let synced = attachment.syncRunMetrics()
                metrics.append(AttachmentMetrics(location: range.location, size: synced.size, descent: synced.descent))
            }
            return (metrics, hasAttachmentAttribute)
        }

        fileprivate nonisolated static func snapshotAttachmentRunMetrics(in string: NSAttributedString) -> (metrics: [AttachmentMetrics], hasAttachmentAttribute: Bool) {
            guard string.length > 0 else { return ([], false) }
            var metrics: [AttachmentMetrics] = []
            var hasAttachmentAttribute = false
            string.enumerateAttribute(.litextAttachment, in: NSRange(location: 0, length: string.length), options: []) { value, range, _ in
                guard let value else { return }
                hasAttachmentAttribute = true
                guard let attachment = value as? TextLabel.Attachment else { return }
                metrics.append(AttachmentMetrics(location: range.location, size: attachment.runMetrics.size, descent: attachment.runMetrics.descent))
            }
            return (metrics, hasAttachmentAttribute)
        }

        /// Returns the size needed to fit the text within `size` (zero or `.greatestFiniteMagnitude` is unconstrained).
        open func sizeThatFits(_ size: CGSize) -> CGSize {
            guard size.isValidLayoutSize else { return .zero }
            if let suggestedSizeCache, suggestedSizeCache.input == size {
                return suggestedSizeCache.output
            }
            if let remembered = suggestedSizeHistory.first(where: { $0.input == size }) {
                suggestedSizeCache = remembered
                return remembered.output
            }
            if size.height >= Self.maxLayoutHeight,
               let compatible = suggestedSizeHistory.first(where: {
                   $0.input.width == size.width && $0.input.height >= Self.maxLayoutHeight && $0.output.height < Self.maxLayoutDimension
               })
            {
                rememberSuggestedSize(input: size, output: compatible.output)
                return compatible.output
            }
            if let naturalSizeCache, (naturalUnbrokenWidth ?? naturalSizeCache.width) <= size.width, naturalSizeCache.height <= size.height {
                rememberSuggestedSize(input: size, output: naturalSizeCache)
                return naturalSizeCache
            }

            var measuredFill: FrameFill?
            if usesFrameDerivedMeasurement {
                let constraint = CGSize(width: size.width > 0 ? size.width : Self.maxLayoutDimension, height: size.height > 0 ? size.height : Self.maxLayoutDimension)
                let fill = makeFrameFill(constraint: constraint, clampsToMaxLayoutDimension: true)
                let widthWasClamped = size.width <= 0 || size.width > Self.maxLayoutDimension
                // Fall back to CTFramesetter if content overflowed or soft-wrapped against the clamped width.
                if fill.isComplete, !widthWasClamped || fill.measuredSize.width < Self.maxLayoutDimension / 2 {
                    measuredFill = fill
                }
            }

            let suggestedSize: CGSize
            if let measuredFill {
                measurementFill = measuredFill
                suggestedSize = measuredFill.measuredSize
                if !measuredFill.hasSoftWrap, naturalSizeCache == nil {
                    naturalSizeCache = measuredFill.measuredSize
                    naturalUnbrokenWidth = measuredFill.unbrokenWidth
                }
            } else {
                suggestedSize = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: 0), nil, size, nil)
            }
            if size.width == CGFloat.greatestFiniteMagnitude, size.height == CGFloat.greatestFiniteMagnitude {
                naturalSizeCache = suggestedSize
                naturalUnbrokenWidth = measuredFill?.unbrokenWidth
            }
            rememberSuggestedSize(input: size, output: suggestedSize)
            return suggestedSize
        }

        private func rememberSuggestedSize(input: CGSize, output: CGSize) {
            suggestedSizeCache = (input: input, output: output)
            suggestedSizeHistory.removeAll { $0.input == input }
            suggestedSizeHistory.insert((input: input, output: output), at: 0)
            if suggestedSizeHistory.count > Self.suggestedSizeHistoryLimit {
                suggestedSizeHistory.removeLast()
            }
        }

        /// Draws all laid-out lines into `context` (top-left origin).
        open func draw(in context: CGContext) {
            draw(in: context, visibleRect: nil)
        }

        /// Draws laid-out lines intersecting `visibleRect` (top-left origin), or all lines when `nil`.
        open func draw(in context: CGContext, visibleRect: CGRect?) {
            guard containerSize.isValidLayoutSize, !lines.isEmpty else { return }
            let textLineIndices = lineIndices(intersecting: visibleRect)
            guard !textLineIndices.isEmpty else { return }

            context.saveGState()
            context.setAllowsAntialiasing(true)
            context.textMatrix = .identity
            context.translateBy(x: 0, y: anchorHeight)
            context.scaleBy(x: 1, y: -1)
            for index in textLineIndices {
                context.textPosition = lineOrigins[index]
                draw(line: lines[index], at: index, in: context)
            }
            processLineDrawingActions(in: context, lineIndices: textLineIndices)
            context.restoreGState()
        }

        /// Draws a single line at the current `context.textPosition` in CoreText coordinates.
        open func draw(line: CTLine, at index: Int, in context: CGContext) {
            guard let lineRenderer else {
                CTLineDraw(line, context)
                return
            }
            let textPosition = context.textPosition
            lineRenderer.drawBackground(of: line, at: index, in: context, layout: self)
            context.textPosition = textPosition
            lineRenderer.drawGlyphs(of: line, at: index, in: context, layout: self)
        }

        /// Returns the number of laid-out lines intersecting `rect` (top-left origin), or all lines when `nil`.
        open func visibleLineCount(in rect: CGRect?) -> Int {
            lineIndices(intersecting: rect).count
        }

        /// Returns laid-out glyph runs carrying `key`, with rects in CoreText layout space.
        open func layoutRuns(matching key: NSAttributedString.Key) -> [TextLabel.LayoutRun] {
            var result: [TextLabel.LayoutRun] = []
            enumerateRuns(inLines: 0 ..< lines.count, carrying: key.rawValue as CFString) { lineIndex, _, lineOrigin, glyphRun in
                let attributes = CTRunGetAttributes(glyphRun) as? [NSAttributedString.Key: Any] ?? [:]
                let lineRect = lineMetrics[lineIndex].clippedRect(at: lineOrigin, containerWidth: containerSize.width, includingLeading: false)
                result.append(TextLabel.LayoutRun(lineIndex: lineIndex, attributes: attributes, stringRange: NSRange(CTRunGetStringRange(glyphRun)), rect: Self.runBoundingRect(glyphRun, lineOrigin: lineOrigin), lineRect: lineRect))
            }
            return result
        }

        /// The laid-out lines from top to bottom in CoreText layout space.
        open var layoutLines: [TextLabel.LayoutLine] {
            lines.indices.map { i in
                TextLabel.LayoutLine(index: i, stringRange: NSRange(CTLineGetStringRange(lines[i])), rect: lineMetrics[i].clippedRect(at: lineOrigins[i], containerWidth: containerSize.width, includingLeading: false), baselineOrigin: lineOrigins[i], line: lines[i])
            }
        }

        private func processLineDrawingActions(in context: CGContext, lineIndices: Range<Int>) {
            guard hasLineDrawingActions else { return }
            var invokedLineIndex = -1
            var invokedActions: [ObjectIdentifier] = []
            enumerateRuns(inLines: lineIndices, carrying: Self.lineDrawingRunKey) { lineIndex, line, lineOrigin, glyphRun in
                guard let action = Self.runAttributeValue(glyphRun, Self.lineDrawingRunKey) as? TextLabel.LineDrawingAction else { return }
                if lineIndex != invokedLineIndex {
                    invokedLineIndex = lineIndex
                    invokedActions.removeAll(keepingCapacity: true)
                }
                let actionID = ObjectIdentifier(action)
                guard !invokedActions.contains(actionID) else { return }
                invokedActions.append(actionID)
                context.saveGState()
                action.action(context, line, lineOrigin)
                context.restoreGState()
            }
        }

        private func enumerateRuns(inLines lineIndices: Range<Int>, carrying key: CFString, _ body: (Int, CTLine, CGPoint, CTRun) -> Void) {
            for lineIndex in lineIndices {
                let line = lines[lineIndex]
                let glyphRuns = CTLineGetGlyphRuns(line)
                for runIndex in 0 ..< CFArrayGetCount(glyphRuns) {
                    let glyphRun = unsafeBitCast(CFArrayGetValueAtIndex(glyphRuns, runIndex), to: CTRun.self)
                    guard Self.runAttributeValue(glyphRun, key) != nil else { continue }
                    body(lineIndex, line, lineOrigins[lineIndex], glyphRun)
                }
            }
        }

        /// Rebuilds `highlightRegions` from the laid-out lines.
        open func updateHighlightRegions() {
            guard hasHighlightAttributes, let fill = adoptedFill else {
                _highlightRegions = []
                return
            }
            let containerWidth = containerSize.width
            let templates: [HighlightRegionTemplate]
            if let cached = fill.highlightCache.entry, cached.containerWidth == containerWidth {
                templates = cached.templates
            } else {
                templates = Self.extractHighlightTemplates(from: fill, attributedString: attributedString, hasAttachmentAttribute: hasAttachmentAttribute, containerWidth: containerWidth)
                fill.highlightCache.entry = CachedHighlightTemplates(containerWidth: containerWidth, templates: templates)
            }
            let offsetY = anchorHeight - fill.pathSize.height
            _highlightRegions = templates.map { template in
                let region = TextLabel.HighlightRegion(kind: template.kind, attributes: template.attributes, stringRange: template.stringRange)
                for rect in template.rects {
                    region.addRect(offsetY == 0 ? rect : rect.offsetBy(dx: 0, dy: offsetY))
                }
                return region
            }
        }

        /// Returns rects covering `range` in CoreText layout space (lower-left origin).
        open func rects(for range: NSRange) -> [CGRect] {
            var rects: [CGRect] = []
            enumerateTextRects(in: range) { rects.append($0) }
            return rects
        }

        /// Invokes `block` with each layout-space rect covering `range`, in line order.
        open func enumerateTextRects(in range: NSRange, using block: (CGRect) -> Void) {
            guard let range = NSRange.sanitized(range, within: attributedString.length) else { return }
            let rangeEnd = range.location + range.length
            for i in Self.firstLineIndex(endingAfter: range.location, in: lines) ..< lines.count {
                let line = lines[i]
                let lineRange = CTLineGetStringRange(line)
                let lineStart = lineRange.location
                let lineEnd = lineStart + lineRange.length
                if lineStart >= rangeEnd {
                    break
                }
                let overlapStart = max(lineStart, range.location)
                let overlapEnd = min(lineEnd, rangeEnd)
                guard overlapStart < overlapEnd else { continue }

                let lineOrigin = lineOrigins[i]
                let lineBox = lineMetrics[i].clippedRect(at: lineOrigin, containerWidth: containerSize.width)
                for extent in horizontalExtents(of: line, width: lineMetrics[i].width, overlapStart: overlapStart, overlapEnd: overlapEnd, lineStart: lineStart, lineEnd: lineEnd) {
                    block(CGRect(x: lineOrigin.x + extent.lowerBound, y: lineBox.minY, width: extent.upperBound - extent.lowerBound, height: lineBox.height).clippedHorizontally(to: lineBox))
                }
            }
        }

        private nonisolated static func firstLineIndex(endingAfter index: Int, in lines: [CTLine]) -> Int {
            partitionPoint(lines.count) {
                let range = CTLineGetStringRange(lines[$0])
                return range.location + range.length > index
            }
        }

        private func horizontalExtents(of line: CTLine, width: CGFloat, overlapStart: CFIndex, overlapEnd: CFIndex, lineStart: CFIndex, lineEnd: CFIndex) -> [ClosedRange<CGFloat>] {
            let glyphRuns = CTLineGetGlyphRuns(line) as NSArray
            let extents: [ClosedRange<CGFloat>]
            switch selectionGeometry(of: glyphRuns, lineStart: lineStart) {
            case .caretOffsets:
                let startOffset = overlapStart > lineStart ? CTLineGetOffsetForStringIndex(line, overlapStart, nil) : 0
                let endOffset = overlapEnd < lineEnd ? CTLineGetOffsetForStringIndex(line, overlapEnd, nil) : width
                return [startOffset ... max(startOffset, endOffset)]
            case .caretEdges:
                extents = caretEdgeExtents(of: line, glyphRuns: glyphRuns, overlapStart: overlapStart, overlapEnd: overlapEnd, lineStart: lineStart)
            case .glyphs:
                extents = Self.glyphExtents(of: glyphRuns, overlapStart: overlapStart, overlapEnd: overlapEnd)
            }

            var merged: [ClosedRange<CGFloat>] = []
            for extent in extents.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                if let last = merged.last, extent.lowerBound <= last.upperBound + 0.5 {
                    merged[merged.count - 1] = last.lowerBound ... max(last.upperBound, extent.upperBound)
                } else {
                    merged.append(extent)
                }
            }
            return merged
        }

        private func caretEdgeExtents(of line: CTLine, glyphRuns: NSArray, overlapStart: CFIndex, overlapEnd: CFIndex, lineStart: CFIndex) -> [ClosedRange<CGFloat>] {
            let edges = Self.caretEdges(of: line)
            let string = attributedString.string as NSString
            let start = max(string.rangeOfComposedCharacterSequence(at: overlapStart).location, lineStart)
            var extents: [ClosedRange<CGFloat>] = []
            findComposedCharacter(from: start, upTo: overlapEnd, clampEnd: false) { range in
                if let extent = Self.union(of: edges, in: range) {
                    extents.append(extent)
                } else {
                    extents += Self.glyphExtents(of: glyphRuns, overlapStart: range.lowerBound, overlapEnd: range.upperBound)
                }
                return false
            }
            return extents
        }

        private static func caretEdges(of line: CTLine) -> [CFIndex: ClosedRange<CGFloat>] {
            var edges: [CFIndex: ClosedRange<CGFloat>] = [:]
            CTLineEnumerateCaretOffsets(line) { offset, index, _, _ in
                let x = CGFloat(offset)
                edges[index] = edges[index]?.union(x ... x) ?? (x ... x)
            }
            return edges
        }

        private static func union(of edges: [CFIndex: ClosedRange<CGFloat>], in indices: Range<CFIndex>) -> ClosedRange<CGFloat>? {
            indices.reduce(nil) { acc, index in
                guard let edge = edges[index] else { return acc }
                return acc?.union(edge) ?? edge
            }
        }

        private static func runGlyphData(_ run: CTRun) -> (indices: [CFIndex], positions: [CGPoint], advances: [CGSize])? {
            let glyphCount = CTRunGetGlyphCount(run)
            guard glyphCount > 0 else { return nil }
            let allGlyphs = CFRange(location: 0, length: 0)
            var indices = [CFIndex](repeating: 0, count: glyphCount)
            var positions = [CGPoint](repeating: .zero, count: glyphCount)
            var advances = [CGSize](repeating: .zero, count: glyphCount)
            CTRunGetStringIndices(run, allGlyphs, &indices)
            CTRunGetPositions(run, allGlyphs, &positions)
            CTRunGetAdvances(run, allGlyphs, &advances)
            return (indices, positions, advances)
        }

        private static func glyphExtents(of glyphRuns: NSArray, overlapStart: CFIndex, overlapEnd: CFIndex) -> [ClosedRange<CGFloat>] {
            var extents: [ClosedRange<CGFloat>] = []
            for runIndex in 0 ..< glyphRuns.count {
                let glyphRun = glyphRuns[runIndex] as! CTRun
                let runRange = CTRunGetStringRange(glyphRun)
                guard runRange.location < overlapEnd, runRange.location + runRange.length > overlapStart,
                      let (stringIndices, positions, advances) = runGlyphData(glyphRun)
                else { continue }
                let clusterStarts = Array(Set(stringIndices)).sorted()
                let runEnd = runRange.location + runRange.length
                for glyphIndex in 0 ..< stringIndices.count {
                    let clusterStart = stringIndices[glyphIndex]
                    let next = partitionPoint(clusterStarts.count) { clusterStarts[$0] > clusterStart }
                    let clusterEnd = next < clusterStarts.count ? clusterStarts[next] : runEnd
                    guard clusterStart < overlapEnd, clusterEnd > overlapStart else { continue }
                    let minX = positions[glyphIndex].x
                    let maxX = minX + advances[glyphIndex].width
                    extents.append(min(minX, maxX) ... max(minX, maxX))
                }
            }
            return extents
        }

        private func selectionGeometry(of glyphRuns: NSArray, lineStart: CFIndex) -> SelectionGeometry {
            if lineStart < attributedString.length,
               (attributedString.attribute(.paragraphStyle, at: lineStart, effectiveRange: nil) as? NSParagraphStyle)?.alignment == .justified
            {
                return .glyphs
            }
            return Self.runsAreVisuallyOrdered(glyphRuns) ? .caretOffsets : .caretEdges
        }

        private static func runsAreVisuallyOrdered(_ glyphRuns: NSArray) -> Bool {
            var previousEnd = 0
            for runIndex in 0 ..< glyphRuns.count {
                let glyphRun = glyphRuns[runIndex] as! CTRun
                guard !CTRunGetStatus(glyphRun).contains(.rightToLeft) else { return false }
                let runRange = CTRunGetStringRange(glyphRun)
                guard runRange.location >= previousEnd else { return false }
                previousEnd = runRange.location + runRange.length
            }
            return true
        }

        // MARK: - Private Methods

        private static func makeGeneration() -> Int {
            lastGeneration += 1
            return lastGeneration
        }

        private func generateLayout() {
            lines = []
            lineOrigins = []
            lineMetrics = []
            guard containerSize.isValidLayoutSize else {
                adopt(.empty)
                return
            }
            if adoptExistingFillIfMatching() {
                return
            }
            let naturalHeight = sizeThatFits(CGSize(width: containerSize.width, height: Self.maxLayoutHeight)).height
            if adoptExistingFillIfMatching() {
                return
            }

            let pathHeight = naturalHeight <= Self.maxLayoutDimension ? Self.maxLayoutDimension : Self.maxLayoutHeight
            var fill = makeFrameFill(constraint: CGSize(width: layoutPathWidth, height: pathHeight), clampsToMaxLayoutDimension: false)
            // Negative descent from small maximumLineHeight can overflow the shorter path; retry at maxLayoutHeight.
            if !fill.isComplete, pathHeight < Self.maxLayoutHeight {
                fill = makeFrameFill(constraint: CGSize(width: layoutPathWidth, height: Self.maxLayoutHeight), clampsToMaxLayoutDimension: false)
            }
            adopt(fill)
        }

        private var layoutPathWidth: CGFloat {
            containerSize.width > 0 ? containerSize.width : Self.maxLayoutDimension
        }

        private func adoptExistingFillIfMatching() -> Bool {
            for fill in [adoptedFill, measurementFill].compactMap(\.self) where fillMatchesContainer(fill) {
                adopt(fill)
                return true
            }
            return false
        }

        private func fillMatchesContainer(_ fill: FrameFill) -> Bool {
            guard fill.isComplete, anchorHeight <= fill.pathSize.height else { return false }
            if fill.pathSize.width == layoutPathWidth {
                return true
            }
            return !fill.hasSoftWrap && usesFrameDerivedMeasurement && fill.unbrokenWidth <= layoutPathWidth
        }

        private func adopt(_ fill: FrameFill) {
            generation = Self.makeGeneration()
            adoptedFill = fill
            if fill.isComplete {
                typesettingSource = nil
            }
            lines = fill.lines
            lineMetrics = fill.lineMetrics
            let offsetY = anchorHeight - fill.pathSize.height
            lineOrigins = offsetY == 0 ? fill.lineOrigins : fill.lineOrigins.map { CGPoint(x: $0.x, y: $0.y + offsetY) }
            lineBoxesAreOrdered = offsetY.isFinite && fill.lineBoxesAreOrdered
        }

        private var passContext: PassContext {
            PassContext(attributedString: attributedString, typesetString: typesetString, usesFrameDerivedMeasurement: usesFrameDerivedMeasurement)
        }

        private func makeFrameFill(constraint: CGSize, clampsToMaxLayoutDimension: Bool) -> FrameFill {
            let pathSize = clampsToMaxLayoutDimension
                ? CGSize(width: min(constraint.width, Self.maxLayoutDimension), height: min(constraint.height, Self.maxLayoutDimension))
                : constraint
            let cached = adoptedFill?.pathSize == pathSize ? adoptedFill : measurementFill?.pathSize == pathSize ? measurementFill : nil
            if let fill = cached ?? makeFillReusingSource(pathSize: pathSize) {
                return fill
            }
            let context = passContext
            if typesetsInPasses,
               let fill = Self.makeFillInPasses(pathSize: pathSize, context: context, runDelegateLocations: runDelegateLocations, passPolicy: passPolicy, passFramesetters: &passFramesetters)
            {
                return fill
            }
            return Self.makeDirectFrameFill(framesetter: framesetter, context: context, pathSize: pathSize)
        }

        private nonisolated static func typesetFrame(framesetter: CTFramesetter, range: CFRange, pathSize: CGSize) -> (lines: [CTLine], origins: [CGPoint], visibleEnd: Int) {
            let path = CGPath(rect: CGRect(origin: .zero, size: pathSize), transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, range, path, nil)
            let frameLines = (CTFrameGetLines(frame) as? [CTLine]) ?? []
            var origins = [CGPoint](repeating: .zero, count: frameLines.count)
            if !frameLines.isEmpty {
                CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            }
            let visible = CTFrameGetVisibleStringRange(frame)
            return (frameLines, origins, visible.location + visible.length)
        }

        private nonisolated static func collectLineMetrics(for lines: [CTLine], usesFrameDerivedMeasurement: Bool) -> [LineMetrics] {
            lines.indices.map { lineMetrics(of: lines[$0], isLastLine: $0 == lines.count - 1, usesFrameDerivedMeasurement: usesFrameDerivedMeasurement) }
        }

        private nonisolated static func makeDirectFrameFill(framesetter: CTFramesetter, context: PassContext, pathSize: CGSize) -> FrameFill {
            let (frameLines, origins, visibleEnd) = typesetFrame(framesetter: framesetter, range: CFRange(location: 0, length: 0), pathSize: pathSize)
            let metrics = collectLineMetrics(for: frameLines, usesFrameDerivedMeasurement: context.usesFrameDerivedMeasurement)
            let pass = makeTypesettingPass()
            let length = context.attributedString.length
            return assembleFill(lines: frameLines, origins: origins, metrics: metrics, pathSize: pathSize, isComplete: visibleEnd >= length, text: context.attributedString.string as NSString, linePasses: [Int](repeating: pass, count: frameLines.count), passLengths: [pass: length])
        }

        private nonisolated static func lineMetrics(of line: CTLine, isLastLine: Bool, usesFrameDerivedMeasurement: Bool) -> LineMetrics {
            var (ascent, descent, leading): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            let trailingWhitespace = CGFloat(CTLineGetTrailingWhitespaceWidth(line))
            // RTL lines hang trailing whitespace to the left of the origin.
            let minX = trailingWhitespace > 0 && !usesFrameDerivedMeasurement ? CTLineGetBoundsWithOptions(line, []).minX : 0
            return LineMetrics(ascent: ascent, descent: descent, leading: isLastLine ? 0 : leading, width: width, trailingWhitespaceWidth: trailingWhitespace, minX: minX)
        }

        private nonisolated static func assembleFill(lines: [CTLine], origins: [CGPoint], metrics: [LineMetrics], pathSize: CGSize, isComplete: Bool, text: NSString, linePasses: [Int], passLengths: [Int: Int]) -> FrameFill {
            var maxLineTrailingX: CGFloat = 0
            var maxLineEndX: CGFloat = 0
            var minLineY = pathSize.height
            let textLength = text.length
            var hasSoftWrap = !isComplete
            var lineBoxesAreOrdered = true
            var previousBox: CGRect?
            let lastIndex = lines.count - 1
            for index in 0 ..< lines.count {
                let metric = metrics[index]
                let origin = origins[index]
                maxLineTrailingX = max(maxLineTrailingX, origin.x + metric.width - metric.trailingWhitespaceWidth)
                maxLineEndX = max(maxLineEndX, origin.x + metric.width)
                minLineY = min(minLineY, origin.y - metric.descent)
                if lineBoxesAreOrdered {
                    let box = metric.rect(at: origin)
                    if let previous = previousBox {
                        if !(box.minY <= previous.minY && box.midY <= previous.midY && box.maxY <= previous.maxY) {
                            lineBoxesAreOrdered = false
                        }
                    } else if box.minY.isNaN || box.midY.isNaN || box.maxY.isNaN {
                        lineBoxesAreOrdered = false
                    }
                    previousBox = box
                }
                if !hasSoftWrap, index < lastIndex {
                    let lineRange = CTLineGetStringRange(lines[index])
                    let lineEnd = lineRange.location + lineRange.length
                    if lineEnd <= 0 || lineEnd > textLength || !isHardLineBreak(text.character(at: lineEnd - 1)) {
                        hasSoftWrap = true
                    }
                }
            }
            // Mirror CTFramesetterSuggestFrameSizeWithConstraints: exact width, ceiling height.
            let measuredSize: CGSize = lines.isEmpty ? .zero : CGSize(width: maxLineTrailingX, height: ceil(pathSize.height - minLineY))
            return FrameFill(lines: lines, lineOrigins: origins, lineMetrics: metrics, pathSize: pathSize, measuredSize: measuredSize, unbrokenWidth: maxLineEndX, isComplete: isComplete, hasSoftWrap: hasSoftWrap, lineBoxesAreOrdered: lineBoxesAreOrdered, linePasses: linePasses, passLengths: passLengths)
        }

        @inline(__always)
        private nonisolated static func isHardLineBreak(_ codeUnit: unichar) -> Bool {
            codeUnit == 0x0A || codeUnit == 0x0D || codeUnit == 0x85 || codeUnit == 0x2028 || codeUnit == 0x2029
        }

        private nonisolated static let typesettingPassLock = NSLock()
        private nonisolated(unsafe) static var lastTypesettingPass = 0

        private nonisolated static func makeTypesettingPass() -> Int {
            typesettingPassLock.lock()
            defer { typesettingPassLock.unlock() }
            lastTypesettingPass += 1
            return lastTypesettingPass
        }

        // MARK: - Reusing an earlier layout's lines

        private static let retainedTextLimit = 4

        private func makeFillReusingSource(pathSize: CGSize) -> FrameFill? {
            guard let source = typesettingSource,
                  let previous = source.fills.first(where: { $0.pathSize == pathSize }),
                  source.usesFrameDerivedMeasurement == usesFrameDerivedMeasurement
            else { return nil }
            let text = attributedString.string as NSString
            let previousText = source.string.string as NSString
            let length = text.length
            guard length > 0, previousText.length > 0,
                  (previousText.length > Self.longStringLength) == (length > Self.longStringLength)
            else { return nil }

            var firstChange = Self.commonPrefixLength(previousText, text)
            firstChange = Self.firstAttributeChange(source.string, attributedString, upTo: firstChange)
            firstChange = Self.firstMetricsChange(source.attachmentMetrics, attachmentMetrics, upTo: firstChange)
            guard let changedStart = Self.paragraphStart(in: text, containing: firstChange), changedStart > 0 else { return nil }
            var anchorStart = Self.paragraphStart(in: text, endingAt: changedStart)
            guard anchorStart > 0 else { return nil }

            let previousLines = previous.lines
            var reusedCount = Self.firstLineIndex(endingAfter: anchorStart, in: previousLines)
            guard reusedCount > 0, reusedCount < previousLines.count,
                  CTLineGetStringRange(previousLines[reusedCount]).location == anchorStart
            else { return nil }
            if typesetsInPasses {
                (reusedCount, anchorStart) = anchorFoldingShortPasses(in: previous, reusedCount: reusedCount, anchorStart: anchorStart, length: length)
            }

            let pass = Self.makeTypesettingPass()
            var passLengths = [pass: length]
            for index in 0 ..< reusedCount {
                let reusedPass = previous.linePasses[index]
                if passLengths[reusedPass] == nil {
                    passLengths[reusedPass] = previous.passLengths[reusedPass] ?? 0
                }
            }
            guard passLengths.values.reduce(0, +) <= retainedTextAllowance,
                  let tail = Self.typesetTail(from: anchorStart, to: length, anchorLine: previousLines[reusedCount], anchorOrigin: previous.lineOrigins[reusedCount], pathSize: pathSize, context: passContext, passFramesetters: &passFramesetters, keepsFramesetter: false)
            else { return nil }

            reusedLineCount = reusedCount
            var linePasses = Array(previous.linePasses[0 ..< reusedCount])
            linePasses.append(contentsOf: repeatElement(pass, count: tail.lines.count))
            return Self.assembleFill(lines: previousLines[0 ..< reusedCount] + tail.lines, origins: previous.lineOrigins[0 ..< reusedCount] + tail.origins, metrics: previous.lineMetrics[0 ..< reusedCount] + tail.metrics, pathSize: pathSize, isComplete: tail.isComplete, text: text, linePasses: linePasses, passLengths: passLengths)
        }

        private nonisolated static func typesetTail(
            from anchorStart: Int, to end: Int, anchorLine: CTLine, anchorOrigin: CGPoint,
            pathSize: CGSize, context: PassContext, passFramesetters: inout [NSRange: CTFramesetter], keepsFramesetter: Bool,
        ) -> TailPass? {
            let tailRange = NSRange(location: anchorStart, length: end - anchorStart)
            let framesetter = tailFramesetter(for: tailRange, context: context, passFramesetters: &passFramesetters, keepsFramesetter: keepsFramesetter)
            let (tailLines, tailOrigins, visibleEnd) = typesetFrame(framesetter: framesetter, range: CFRange(location: tailRange.location, length: tailRange.length), pathSize: pathSize)
            guard let firstTailLine = tailLines.first,
                  NSEqualRanges(NSRange(CTLineGetStringRange(firstTailLine)), NSRange(CTLineGetStringRange(anchorLine))),
                  tailOrigins[0].x == anchorOrigin.x
            else { return nil }

            var origins: [CGPoint] = []
            var metrics: [LineMetrics] = []
            origins.reserveCapacity(tailLines.count)
            metrics.reserveCapacity(tailLines.count)
            let shift = anchorOrigin.y - tailOrigins[0].y
            for index in 0 ..< tailLines.count {
                let metric = lineMetrics(of: tailLines[index], isLastLine: index == tailLines.count - 1, usesFrameDerivedMeasurement: context.usesFrameDerivedMeasurement)
                let origin = CGPoint(x: tailOrigins[index].x, y: tailOrigins[index].y + shift)
                guard origin.y - metric.descent >= 0 else { return nil }
                origins.append(origin)
                metrics.append(metric)
            }
            return TailPass(lines: tailLines, origins: origins, metrics: metrics, isComplete: visibleEnd >= end)
        }

        private nonisolated static func tailFramesetter(for tailRange: NSRange, context: PassContext, passFramesetters: inout [NSRange: CTFramesetter], keepsFramesetter: Bool) -> CTFramesetter {
            if let kept = passFramesetters[tailRange] {
                return kept
            }
            let text = context.attributedString.string as NSString
            // Keep the separator before the anchor so it starts its own paragraph.
            let placeholder = String(repeating: " ", count: tailRange.location - 1) + text.substring(with: NSRange(location: tailRange.location - 1, length: 1))
            let tailString = NSMutableAttributedString(string: placeholder)
            tailString.append(context.typesetString.attributedSubstring(from: tailRange))
            if text.length > longStringLength {
                padToLongString(tailString)
            }
            let framesetter = CTFramesetterCreateWithAttributedString(tailString)
            if keepsFramesetter {
                passFramesetters[tailRange] = framesetter
            }
            return framesetter
        }

        // MARK: - Typesetting in passes

        var passPolicy = PassPolicy()
        var typesettingPassCount: Int {
            Set(adoptedFill?.linePasses ?? []).count
        }

        private var _runDelegateLocations: [Int]?
        private var runDelegateLocations: [Int] {
            Self.cached(&_runDelegateLocations) { Self.computeRunDelegateLocations(in: typesetString) }
        }

        private nonisolated static func computeRunDelegateLocations(in string: NSAttributedString) -> [Int] {
            var locations: [Int] = []
            guard string.length > 0 else { return locations }
            string.enumerateAttribute(runDelegateKey, in: NSRange(location: 0, length: string.length), options: [.longestEffectiveRangeNotRequired]) { value, range, _ in
                if value != nil {
                    locations.append(range.location)
                }
            }
            return locations
        }

        private nonisolated static let runDelegateKey = NSAttributedString.Key(kCTRunDelegateAttributeName as String)

        private var typesetsInPasses: Bool {
            let length = attributedString.length
            guard length > Self.longStringLength else { return false }
            return Self.shouldTypesetInPasses(length: length, delegateCount: runDelegateLocations.count, policy: passPolicy)
        }

        private nonisolated static func shouldTypesetInPasses(length: Int, delegateCount: Int, policy: PassPolicy) -> Bool {
            delegateCount > 1 && delegateCount * length >= 2 * policy.workPerPass
        }

        /// Past this UTF-16 length CoreText switches line-breaking paths; passes pad past it to match whole-string breaks.
        private nonisolated static let longStringLength = 10240

        private nonisolated static func padToLongString(_ string: NSMutableAttributedString) {
            let padding = 2 * longStringLength - string.length
            guard padding > 0 else { return }
            string.append(NSAttributedString(string: "\n" + String(repeating: " ", count: padding)))
        }

        private var workPerPass: Int {
            Self.workPerPass(length: attributedString.length, delegateCount: runDelegateLocations.count, policy: passPolicy)
        }

        private nonisolated static func workPerPass(length: Int, delegateCount: Int, policy: PassPolicy) -> Int {
            let passes = max(1, policy.maximumPasses)
            let whole = Double(delegateCount) * Double(length)
            return max(policy.workPerPass, Int((whole / Double(passes * passes)).rounded(.up)))
        }

        private func runDelegateCount(in range: Range<Int>) -> Int {
            let locations = runDelegateLocations
            let lower = Self.partitionPoint(locations.count) { locations[$0] >= range.lowerBound }
            let upper = Self.partitionPoint(locations.count) { locations[$0] >= range.upperBound }
            return upper - lower
        }

        private func isWholePass(_ range: Range<Int>) -> Bool {
            runDelegateCount(in: range) * range.count >= workPerPass
        }

        private nonisolated static func passEnd(from start: Int, in text: NSString, locations: [Int], work: Int, minimumPassLength: Int) -> Int {
            let length = text.length
            var index = partitionPoint(locations.count) { locations[$0] >= start }
            var count = 0
            var target = length
            while index < locations.count {
                count += 1
                if count * (locations[index] - start + 1) >= work {
                    target = locations[index]
                    break
                }
                index += 1
            }
            guard target < length else { return length }
            let end = paragraphEnd(in: text, after: target)
            return length - end < minimumPassLength ? length : end
        }

        private nonisolated static func makeFillInPasses(
            pathSize: CGSize, context: PassContext, runDelegateLocations: [Int],
            passPolicy: PassPolicy, passFramesetters: inout [NSRange: CTFramesetter],
        ) -> FrameFill? {
            let text = context.attributedString.string as NSString
            let length = text.length
            let work = workPerPass(length: length, delegateCount: runDelegateLocations.count, policy: passPolicy)
            var end = passEnd(from: 0, in: text, locations: runDelegateLocations, work: work, minimumPassLength: passPolicy.minimumPassLength)
            // The first pass needs a paragraph before its last one for the next pass to anchor on.
            if end < length, paragraphStart(in: text, endingAt: end) == 0 {
                end = paragraphEnd(in: text, after: end)
            }
            guard end < length else { return nil }

            let headRange = NSRange(location: 0, length: end)
            let headFramesetter = passFramesetters[headRange] ?? {
                let head = NSMutableAttributedString(attributedString: context.typesetString.attributedSubstring(from: headRange))
                padToLongString(head)
                let created = CTFramesetterCreateWithAttributedString(head)
                passFramesetters[headRange] = created
                return created
            }()
            let headResult = typesetFrame(framesetter: headFramesetter, range: CFRange(location: 0, length: end), pathSize: pathSize)
            var lines = headResult.lines
            guard !lines.isEmpty, headResult.visibleEnd >= end else { return nil }
            var origins = headResult.origins
            var metrics = collectLineMetrics(for: lines, usesFrameDerivedMeasurement: context.usesFrameDerivedMeasurement)
            var pass = makeTypesettingPass()
            var linePasses = [Int](repeating: pass, count: lines.count)
            var passLengths = [pass: end]
            var isComplete = true

            while end < length {
                let anchorStart = paragraphStart(in: text, endingAt: end)
                guard anchorStart > 0 else { return nil }
                let kept = firstLineIndex(endingAfter: anchorStart, in: lines)
                guard kept > 0, kept < lines.count, CTLineGetStringRange(lines[kept]).location == anchorStart else { return nil }
                let nextEnd = passEnd(from: end, in: text, locations: runDelegateLocations, work: work, minimumPassLength: passPolicy.minimumPassLength)
                guard let tail = typesetTail(from: anchorStart, to: nextEnd, anchorLine: lines[kept], anchorOrigin: origins[kept], pathSize: pathSize, context: context, passFramesetters: &passFramesetters, keepsFramesetter: true),
                      tail.isComplete || nextEnd == length
                else { return nil }
                pass = makeTypesettingPass()
                lines.replaceSubrange(kept..., with: tail.lines)
                origins.replaceSubrange(kept..., with: tail.origins)
                metrics.replaceSubrange(kept..., with: tail.metrics)
                linePasses.replaceSubrange(kept..., with: repeatElement(pass, count: tail.lines.count))
                passLengths[pass] = nextEnd
                isComplete = tail.isComplete
                end = nextEnd
            }
            return assembleFill(lines: lines, origins: origins, metrics: metrics, pathSize: pathSize, isComplete: isComplete, text: text, linePasses: linePasses, passLengths: passLengths)
        }

        private func anchorFoldingShortPasses(in previous: FrameFill, reusedCount: Int, anchorStart: Int, length: Int) -> (reusedCount: Int, anchorStart: Int) {
            let passes = previous.linePasses
            guard passes.count == previous.lines.count else { return (reusedCount, anchorStart) }
            var count = reusedCount
            var start = anchorStart
            while count > 0 {
                let pass = passes[count - 1]
                let first = Self.partitionPoint(count) { passes[$0] >= pass }
                guard first > 0 else { break }
                let passStart = CTLineGetStringRange(previous.lines[first]).location
                guard passStart > 0, start - passStart < 2 * (length - start), !isWholePass(passStart ..< start) else { break }
                count = first
                start = passStart
            }
            return (count, start)
        }

        private var retainedTextAllowance: Int {
            let length = attributedString.length
            guard typesetsInPasses else { return Self.retainedTextLimit * length }
            return (Self.retainedTextLimit + 2 * max(1, passPolicy.maximumPasses)) * length
        }

        private nonisolated static func paragraphStart(in text: NSString, endingAt end: Int) -> Int {
            var separator = end - 1
            if end >= 2, text.character(at: end - 1) == 0x0A, text.character(at: end - 2) == 0x0D {
                separator = end - 2
            }
            guard separator > 0 else { return 0 }
            return paragraphStart(in: text, containing: separator) ?? 0
        }

        private nonisolated static func paragraphEnd(in text: NSString, after offset: Int) -> Int {
            let length = text.length
            var index = max(0, offset)
            while index < length {
                switch text.character(at: index) {
                case 0x0D:
                    return (index + 1 < length && text.character(at: index + 1) == 0x0A) ? index + 2 : index + 1
                case 0x0A, 0x85, 0x2029:
                    return index + 1
                default:
                    index += 1
                }
            }
            return length
        }

        private nonisolated static func paragraphStart(in text: NSString, containing offset: Int) -> Int? {
            let length = text.length
            if offset > 0, offset < length, text.character(at: offset - 1) == 0x0D, text.character(at: offset) == 0x0A {
                return nil
            }
            var index = min(offset, length) - 1
            while index >= 0 {
                switch text.character(at: index) {
                case 0x0A, 0x0D, 0x85, 0x2029:
                    return (index + 1 < length && text.character(at: index) == 0x0D && text.character(at: index + 1) == 0x0A) ? index + 2 : index + 1
                default:
                    index -= 1
                }
            }
            return 0
        }

        private static func firstMetricsChange(_ lhs: [AttachmentMetrics], _ rhs: [AttachmentMetrics], upTo limit: Int) -> Int {
            for (left, right) in zip(lhs, rhs) {
                let location = min(left.location, right.location)
                guard location < limit else { return limit }
                if left != right {
                    return location
                }
            }
            let next = lhs.count > rhs.count ? lhs[rhs.count] : rhs.count > lhs.count ? rhs[lhs.count] : nil
            return min(next?.location ?? limit, limit)
        }

        private static func firstAttributeChange(_ lhs: NSAttributedString, _ rhs: NSAttributedString, upTo limit: Int) -> Int {
            let limit = min(limit, lhs.length, rhs.length)
            var location = 0
            while location < limit {
                var lhsRange = NSRange()
                var rhsRange = NSRange()
                let lhsAttributes = lhs.attributes(at: location, effectiveRange: &lhsRange) as NSDictionary
                let rhsAttributes = rhs.attributes(at: location, effectiveRange: &rhsRange) as NSDictionary
                guard lhsAttributes === rhsAttributes || lhsAttributes.isEqual(rhsAttributes) else { return location }
                location = min(NSMaxRange(lhsRange), NSMaxRange(rhsRange))
            }
            return limit
        }

        private static func commonPrefixLength(_ lhs: NSString, _ rhs: NSString) -> Int {
            let limit = min(lhs.length, rhs.length)
            guard limit > 0 else { return 0 }
            if let left = CFStringGetCharactersPtr(lhs as CFString), let right = CFStringGetCharactersPtr(rhs as CFString) {
                var index = 0
                while index < limit, left[index] == right[index] {
                    index += 1
                }
                return index
            }
            let chunkLength = 512
            return withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunkLength) { left in
                withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunkLength) { right in
                    var start = 0
                    while start < limit {
                        let count = min(chunkLength, limit - start)
                        let range = NSRange(location: start, length: count)
                        lhs.getCharacters(left.baseAddress!, range: range)
                        rhs.getCharacters(right.baseAddress!, range: range)
                        if memcmp(left.baseAddress!, right.baseAddress!, count * MemoryLayout<unichar>.stride) != 0 {
                            var offset = 0
                            while left[offset] == right[offset] {
                                offset += 1
                            }
                            return start + offset
                        }
                        start += count
                    }
                    return limit
                }
            }
        }

        nonisolated static func frameDerivedMeasurementIsSafe(in string: NSAttributedString) -> Bool {
            guard string.length > 0 else { return true }
            // Unsafe whenever line x-origins scale with path width (non-left/natural alignment, RTL, negative tailIndent).
            let hasUnsafeParagraphStyle = containsAttribute(.paragraphStyle, in: string) { value in
                guard let style = value as? NSParagraphStyle else { return false }
                let alignmentIsSafe = style.alignment == .left || style.alignment == .natural
                return !alignmentIsSafe || style.baseWritingDirection == .rightToLeft || style.tailIndent < 0
            }
            return !hasUnsafeParagraphStyle && !containsRightToLeftContent(in: string)
        }

        private nonisolated static func containsRightToLeftContent(in string: NSAttributedString) -> Bool {
            let nsString = string.string as NSString
            let length = nsString.length
            guard length > 0 else { return false }
            let cfString = nsString as CFString
            if CFStringGetCStringPtr(cfString, CFStringBuiltInEncodings.ASCII.rawValue) != nil {
                return false
            }
            if let characters = CFStringGetCharactersPtr(cfString) {
                return bufferContainsRightToLeft(characters, count: length)
            }
            let chunkLength = 512
            return withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunkLength) { buffer in
                var start = 0
                while start < length {
                    let count = min(chunkLength, length - start)
                    nsString.getCharacters(buffer.baseAddress!, range: NSRange(location: start, length: count))
                    if bufferContainsRightToLeft(buffer.baseAddress!, count: count) {
                        return true
                    }
                    // Overlap by 1 when ending on an RTL high surrogate so surrogate pairs stay intact.
                    start += (start + count < length && isRTLHighSurrogate(buffer[count - 1])) ? count - 1 : count
                }
                return false
            }
        }

        @inline(__always)
        private nonisolated static func isRTLHighSurrogate(_ unit: unichar) -> Bool {
            unit == 0xD802 || unit == 0xD803 || unit == 0xD83A || unit == 0xD83B
        }

        private nonisolated static func bufferContainsRightToLeft(_ buffer: UnsafePointer<unichar>, count: Int) -> Bool {
            for index in 0 ..< count {
                let unit = buffer[index]
                if unit < 0x0590 {
                    continue
                }
                if unit <= 0x08FF {
                    return true
                }
                if unit >= 0x200F, unit <= 0x2067 {
                    if unit == 0x200F || unit == 0x202B || unit == 0x202E || unit == 0x2067 {
                        return true
                    }
                    continue
                }
                if unit < 0xD800 {
                    continue
                }
                if isRTLHighSurrogate(unit), index + 1 < count, (buffer[index + 1] & 0xFC00) == 0xDC00 {
                    return true
                }
                if (unit >= 0xFB1D && unit <= 0xFDFF) || (unit >= 0xFE70 && unit <= 0xFEFF) {
                    return true
                }
            }
            return false
        }

        private func lineIndices(intersecting visibleRect: CGRect?) -> Range<Int> {
            guard !lines.isEmpty else { return 0 ..< 0 }
            guard let visibleRect, !visibleRect.isNull else { return 0 ..< lines.count }
            let hits = lineIndices(intersectingLayoutRect: layoutRect(fromViewRect: visibleRect))
            guard !hits.isEmpty else { return 0 ..< 0 }
            // Include one neighbour line on each side so glyph ink overhanging typographic bounds isn't clipped.
            return max(0, hits.lowerBound - 1) ..< min(lines.count, hits.upperBound + 1)
        }

        func lineIndices(intersectingLayoutRect rect: CGRect) -> Range<Int> {
            guard lineBoxesAreOrdered, !rect.minY.isNaN, !rect.maxY.isNaN else {
                return linearLineIndices(intersectingLayoutRect: rect)
            }
            let firstBelow = Self.partitionPoint(lines.count) { lineBox(at: $0).maxY < rect.minY }
            let first = Self.partitionPoint(lines.count) { lineBox(at: $0).minY <= rect.maxY }
            return first < firstBelow ? first ..< firstBelow : 0 ..< 0
        }

        func linearLineIndices(intersectingLayoutRect rect: CGRect) -> Range<Int> {
            var first = lines.count
            var lastExclusive = 0
            for index in 0 ..< lines.count {
                let box = lineBox(at: index)
                if box.minY > rect.maxY {
                    continue
                }
                if box.maxY < rect.minY {
                    break
                }
                if index < first {
                    first = index
                }
                lastExclusive = index + 1
            }
            return first < lastExclusive ? first ..< lastExclusive : 0 ..< 0
        }

        func lineBox(at index: Int) -> CGRect {
            lineMetrics[index].rect(at: lineOrigins[index])
        }

        private nonisolated static func partitionPoint(_ count: Int, where predicate: (Int) -> Bool) -> Int {
            var low = 0
            var high = count
            while low < high {
                let mid = (low + high) / 2
                if predicate(mid) {
                    high = mid
                } else {
                    low = mid + 1
                }
            }
            return low
        }

        private nonisolated static func extractHighlightTemplates(
            from fill: FrameFill,
            attributedString: NSAttributedString,
            hasAttachmentAttribute: Bool,
            containerWidth: CGFloat,
        ) -> [HighlightRegionTemplate] {
            let lines = fill.lines
            let lineOrigins = fill.lineOrigins
            let lineMetrics = fill.lineMetrics
            guard !lines.isEmpty else { return [] }

            var lastLinkRange = NSRange(location: NSNotFound, length: 0)
            var lastAttachmentRange = NSRange(location: NSNotFound, length: 0)
            let rangeOfAllText = NSRange(location: 0, length: attributedString.length)
            var indexByKey: [RegionKey: Int] = [:]
            var templates: [HighlightRegionTemplate] = []

            func appendRegion(kind: TextLabel.HighlightRegion.Kind, glyphRun: CTRun, bridgedAttributes: inout [NSAttributedString.Key: Any]?, stringRange: NSRange, rect: CGRect) {
                let key = RegionKey(kind: kind, location: stringRange.location)
                if let existingIndex = indexByKey[key] {
                    templates[existingIndex].rects.append(rect)
                } else {
                    let attributes = bridgedAttributes ?? {
                        let bridged = CTRunGetAttributes(glyphRun) as? [NSAttributedString.Key: Any] ?? [:]
                        bridgedAttributes = bridged
                        return bridged
                    }()
                    indexByKey[key] = templates.count
                    templates.append(HighlightRegionTemplate(kind: kind, attributes: attributes, stringRange: stringRange, rects: [rect]))
                }
            }

            for lineIndex in 0 ..< lines.count {
                let glyphRuns = CTLineGetGlyphRuns(lines[lineIndex])
                var cachedLineBox: CGRect?
                let lineOrigin = lineOrigins[lineIndex]
                for runIndex in 0 ..< CFArrayGetCount(glyphRuns) {
                    let glyphRun = unsafeBitCast(CFArrayGetValueAtIndex(glyphRuns, runIndex), to: CTRun.self)
                    let hasLink = runAttributeValue(glyphRun, linkRunKey) != nil
                    let hasAttachment = hasAttachmentAttribute && runAttributeValue(glyphRun, attachmentRunKey) != nil
                    guard hasLink || hasAttachment else { continue }

                    let lineBox = cachedLineBox ?? {
                        let box = lineMetrics[lineIndex].clippedRect(at: lineOrigin, containerWidth: containerWidth)
                        cachedLineBox = box
                        return box
                    }()
                    let location = CTRunGetStringRange(glyphRun).location
                    let runBounds = runBoundingRect(glyphRun, lineOrigin: lineOrigin).clippedHorizontally(to: lineBox)
                    var bridgedAttributes: [NSAttributedString.Key: Any]?

                    if hasLink {
                        let range = resolvedEffectiveRange(for: .link, in: attributedString, at: location, fullRange: rangeOfAllText, cached: &lastLinkRange)
                        appendRegion(kind: .link, glyphRun: glyphRun, bridgedAttributes: &bridgedAttributes, stringRange: range, rect: runBounds)
                    }
                    if hasAttachment {
                        let range = resolvedEffectiveRange(for: .litextAttachment, in: attributedString, at: location, fullRange: rangeOfAllText, cached: &lastAttachmentRange)
                        appendRegion(kind: .attachment, glyphRun: glyphRun, bridgedAttributes: &bridgedAttributes, stringRange: range, rect: runBounds)
                    }
                }
            }
            return templates
        }

        private nonisolated static func resolvedEffectiveRange(
            for key: NSAttributedString.Key,
            in attributedString: NSAttributedString,
            at location: Int,
            fullRange: NSRange,
            cached: inout NSRange,
        ) -> NSRange {
            if cached.location != NSNotFound, cached.contains(location) {
                return cached
            }
            var effectiveRange = NSRange()
            _ = attributedString.attribute(key, at: location, longestEffectiveRange: &effectiveRange, in: fullRange)
            cached = effectiveRange
            return effectiveRange
        }

        @inline(__always)
        private nonisolated static func runAttributeValue(_ run: CTRun, _ key: CFString) -> AnyObject? {
            guard let value = CFDictionaryGetValue(CTRunGetAttributes(run), Unmanaged.passUnretained(key).toOpaque()) else { return nil }
            return Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue()
        }

        fileprivate nonisolated static func containsAttribute(_ key: NSAttributedString.Key, in string: NSAttributedString, where predicate: (Any) -> Bool) -> Bool {
            guard string.length > 0 else { return false }
            var found = false
            string.enumerateAttribute(key, in: NSRange(location: 0, length: string.length), options: []) { value, _, stop in
                if let value, predicate(value) {
                    found = true
                    stop.pointee = true
                }
            }
            return found
        }

        fileprivate nonisolated static func attributedStringHasLineDrawingActions(_ string: NSAttributedString) -> Bool {
            containsAttribute(.litextLineDrawingAction, in: string) { $0 is TextLabel.LineDrawingAction }
        }

        private nonisolated static func runBoundingRect(_ glyphRun: CTRun, lineOrigin: CGPoint) -> CGRect {
            var (ascent, descent): (CGFloat, CGFloat) = (0, 0)
            let allGlyphs = CFRange(location: 0, length: 0)
            let width = CGFloat(CTRunGetTypographicBounds(glyphRun, allGlyphs, &ascent, &descent, nil))
            let glyphCount = CTRunGetGlyphCount(glyphRun)
            func minimumX(_ positions: UnsafePointer<CGPoint>) -> CGFloat {
                var minimum = positions[0].x
                for index in 1 ..< glyphCount where positions[index].x < minimum {
                    minimum = positions[index].x
                }
                return minimum
            }
            var minX: CGFloat = 0
            if glyphCount > 0 {
                if let positions = CTRunGetPositionsPtr(glyphRun) {
                    minX = minimumX(positions)
                } else {
                    minX = withUnsafeTemporaryAllocation(of: CGPoint.self, capacity: glyphCount) { buffer in
                        CTRunGetPositions(glyphRun, allGlyphs, buffer.baseAddress!)
                        return minimumX(buffer.baseAddress!)
                    }
                }
            }
            return CGRect(x: lineOrigin.x + minX, y: lineOrigin.y - descent, width: width, height: ascent + descent)
        }

        // MARK: - Coordinate Conversion

        private var anchorHeight: CGFloat {
            let height = containerSize.height
            guard !height.isNaN else { return 0 }
            return min(max(height, -Self.maxLayoutHeight), Self.maxLayoutHeight)
        }

        /// Converts a rect from CoreText layout space (lower-left origin) to top-left view space.
        public func viewRect(fromLayoutRect rect: CGRect) -> CGRect {
            CGRect(x: rect.origin.x, y: anchorHeight - rect.origin.y - rect.size.height, width: rect.size.width, height: rect.size.height)
        }

        /// Converts a rect from top-left view space to CoreText layout space.
        public func layoutRect(fromViewRect rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: anchorHeight - rect.maxY, width: rect.width, height: rect.height)
        }

        /// Converts a point from top-left view space to CoreText layout space.
        public func layoutPoint(fromViewPoint point: CGPoint) -> CGPoint {
            CGPoint(x: point.x, y: anchorHeight - point.y)
        }

        // MARK: - Text Index Helpers

        /// Caret index nearest to `point` (layout space) on its containing line, end of text below the last line, or `nil` elsewhere.
        open func textIndex(at point: CGPoint) -> Int? {
            if let index = lineIndex(containingLayoutY: point.y) {
                return caretIndex(at: point, lineIndex: index)
            }
            guard !lines.isEmpty, point.y < lineOrigins[lines.count - 1].y else { return nil }
            let range = CTLineGetStringRange(lines[lines.count - 1])
            return range.location + range.length
        }

        /// Caret index nearest to `point` (layout space) on the containing or nearest line, or `nil` if empty.
        open func nearestTextIndex(at point: CGPoint) -> Int? {
            guard let index = lineIndex(containingLayoutY: point.y) ?? nearestLineIndex(toLayoutY: point.y) else { return nil }
            return caretIndex(at: point, lineIndex: index)
        }

        /// Index of the character under `point` (layout space) on the nearest line, or `nil` if empty.
        open func characterIndex(at point: CGPoint) -> Int? {
            guard let lineIndex = lineIndex(containingLayoutY: point.y) ?? nearestLineIndex(toLayoutY: point.y) else { return nil }
            let line = lines[lineIndex]
            let lineOffset = point.x - lineOrigins[lineIndex].x
            let lineRange = CTLineGetStringRange(line)
            let index: Int? = switch selectionGeometry(of: CTLineGetGlyphRuns(line) as NSArray, lineStart: lineRange.location) {
            case .caretOffsets:
                characterStart(atCaretOffset: lineOffset, in: line)
            case .caretEdges:
                characterStart(atCaretEdgeOffset: lineOffset, in: line) ?? Self.clusterStart(atLineOffset: lineOffset, in: line)
            case .glyphs:
                Self.clusterStart(atLineOffset: lineOffset, in: line)
            }
            if let index {
                return index
            }
            return min(caretIndex(at: point, lineIndex: lineIndex), lineRange.location + max(lineRange.length - 1, 0))
        }

        func caretRect(at caretIndex: Int, onLineOf characterIndex: Int) -> CGRect? {
            guard !lines.isEmpty else { return nil }
            let lineIndex = min(Self.firstLineIndex(endingAfter: characterIndex, in: lines), lines.count - 1)
            let line = lines[lineIndex]
            let lineRange = CTLineGetStringRange(line)
            let clampedIndex = min(max(caretIndex, lineRange.location), lineRange.location + lineRange.length)
            let offset = CTLineGetOffsetForStringIndex(line, clampedIndex, nil)
            let lineOrigin = lineOrigins[lineIndex]
            let lineBox = lineMetrics[lineIndex].clippedRect(at: lineOrigin, containerWidth: containerSize.width)
            return CGRect(x: lineOrigin.x + offset, y: lineBox.minY, width: 0, height: lineBox.height).clippedHorizontally(to: lineBox)
        }

        func baselineOrigin(at index: Int) -> CGPoint? {
            guard !lines.isEmpty else { return nil }
            let lineIndex = min(Self.firstLineIndex(endingAfter: index, in: lines), lines.count - 1)
            let lineOrigin = lineOrigins[lineIndex]
            return CGPoint(x: lineOrigin.x + CTLineGetOffsetForStringIndex(lines[lineIndex], index, nil), y: lineOrigin.y)
        }

        // MARK: - Private Text Index Helpers

        func nearestLineIndex(toLayoutY y: CGFloat) -> Int? {
            guard !lines.isEmpty else { return nil }
            if y > lineOrigins[0].y {
                return 0
            }
            let lastIndex = lines.count - 1
            if y < lineOrigins[lastIndex].y {
                return lastIndex
            }
            guard lineBoxesAreOrdered, !y.isNaN else { return linearNearestLineIndex(toLayoutY: y) }
            let firstAtOrBelow = Self.partitionPoint(lines.count) { lineBox(at: $0).midY <= y }
            guard firstAtOrBelow > 0 else { return firstAtOrBelow }
            let lastAbove = firstAtOrBelow - 1
            let distanceAbove = lineBox(at: lastAbove).midY - y
            if firstAtOrBelow < lines.count, y - lineBox(at: firstAtOrBelow).midY < distanceAbove {
                return firstAtOrBelow
            }
            return Self.partitionPoint(lastAbove) { lineBox(at: $0).midY - y <= distanceAbove }
        }

        func linearNearestLineIndex(toLayoutY y: CGFloat) -> Int? {
            guard !lines.isEmpty else { return nil }
            var closestLineIndex = 0
            var minDistance = CGFloat.greatestFiniteMagnitude
            for index in 0 ..< lines.count {
                let distance = abs(y - lineBox(at: index).midY)
                if distance < minDistance {
                    minDistance = distance
                    closestLineIndex = index
                }
            }
            return closestLineIndex
        }

        func lineIndex(containingLayoutY y: CGFloat) -> Int? {
            guard lineBoxesAreOrdered else { return linearLineIndex(containingLayoutY: y) }
            let index = Self.partitionPoint(lines.count) { lineBox(at: $0).minY <= y }
            guard index < lines.count, lineBox(at: index).maxY >= y else { return nil }
            return index
        }

        func linearLineIndex(containingLayoutY y: CGFloat) -> Int? {
            for index in 0 ..< lines.count {
                let box = lineBox(at: index)
                if y >= box.minY, y <= box.maxY {
                    return index
                }
            }
            return nil
        }

        @discardableResult
        private func findComposedCharacter(from start: Int, upTo end: Int, clampEnd: Bool = true, where predicate: (Range<Int>) -> Bool) -> Int? {
            let string = attributedString.string as NSString
            var index = start
            while index < end {
                let rawNext = NSMaxRange(string.rangeOfComposedCharacterSequence(at: index))
                let next = clampEnd ? min(rawNext, end) : rawNext
                if predicate(index ..< next) {
                    return index
                }
                index = next
            }
            return nil
        }

        private func characterStart(atCaretOffset x: CGFloat, in line: CTLine) -> Int? {
            let lineRange = CTLineGetStringRange(line)
            let lineEnd = lineRange.location + lineRange.length
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            guard x >= 0, x < width else { return nil }
            var startOffset: CGFloat = 0
            return findComposedCharacter(from: lineRange.location, upTo: lineEnd) { range in
                let endOffset = range.upperBound < lineEnd ? CTLineGetOffsetForStringIndex(line, range.upperBound, nil) : width
                if x >= startOffset, x < endOffset {
                    return true
                }
                startOffset = endOffset
                return false
            }
        }

        private func characterStart(atCaretEdgeOffset x: CGFloat, in line: CTLine) -> Int? {
            let lineRange = CTLineGetStringRange(line)
            let edges = Self.caretEdges(of: line)
            return findComposedCharacter(from: lineRange.location, upTo: lineRange.location + lineRange.length) { range in
                guard let extent = Self.union(of: edges, in: range) else { return false }
                return x >= extent.lowerBound && x < extent.upperBound
            }
        }

        private static func clusterStart(atLineOffset x: CGFloat, in line: CTLine) -> Int? {
            let glyphRuns = CTLineGetGlyphRuns(line) as NSArray
            for runIndex in 0 ..< glyphRuns.count {
                guard let (indices, positions, advances) = runGlyphData(glyphRuns[runIndex] as! CTRun) else { continue }
                for glyphIndex in 0 ..< indices.count {
                    let minX = positions[glyphIndex].x
                    let maxX = minX + advances[glyphIndex].width
                    if x >= min(minX, maxX), x < max(minX, maxX) {
                        return indices[glyphIndex]
                    }
                }
            }
            return nil
        }

        private func caretIndex(at point: CGPoint, lineIndex: Int) -> Int {
            let line = lines[lineIndex]
            let index = CTLineGetStringIndexForPosition(line, CGPoint(x: point.x - lineOrigins[lineIndex].x, y: 0))
            let range = CTLineGetStringRange(line)
            return index == kCFNotFound ? range.location + range.length : index
        }
    }
}

extension TextLabel.Layout {
    struct PassPolicy: Sendable {
        var workPerPass = 100_000
        var minimumPassLength = 1024
        var maximumPasses = 12
    }

    fileprivate nonisolated static func prepareArtifacts(for attributedString: NSAttributedString, fittingWidth width: CGFloat?) -> TextLabel.PreparedLayout {
        let snapshot = attributedString.copy() as! NSAttributedString
        let typesetString = typesettingString(for: snapshot)
        let attachmentSnapshot = snapshotAttachmentRunMetrics(in: snapshot)
        let usesFrameDerivedMeasurement = frameDerivedMeasurementIsSafe(in: snapshot)
        let hasHighlightAttributes = attachmentSnapshot.hasAttachmentAttribute || containsAttribute(.link, in: snapshot) { _ in true }
        let hasLineDrawingActions = attributedStringHasLineDrawingActions(snapshot)
        let context = PassContext(attributedString: snapshot, typesetString: typesetString, usesFrameDerivedMeasurement: usesFrameDerivedMeasurement)

        let policy = PassPolicy()
        let runDelegateLocations: [Int]? = snapshot.length > longStringLength ? computeRunDelegateLocations(in: typesetString) : nil
        let typesetsInPasses = shouldTypesetInPasses(length: snapshot.length, delegateCount: runDelegateLocations?.count ?? 0, policy: policy)

        var framesetter: CTFramesetter?
        func resolveFramesetter() -> CTFramesetter {
            cached(&framesetter) { CTFramesetterCreateWithAttributedString(typesetString) }
        }

        var passFramesetters: [NSRange: CTFramesetter] = [:]
        var measurementFill: FrameFill?
        var adoptedFill: FrameFill?
        var suggestedSizeEntry: (input: CGSize, output: CGSize)?
        var naturalSizeCache: CGSize?
        var naturalUnbrokenWidth: CGFloat?
        var measuredWidth: CGFloat?
        var measuredSize: CGSize?

        func makeFill(pathSize: CGSize) -> FrameFill {
            if typesetsInPasses, let locations = runDelegateLocations,
               let passFill = makeFillInPasses(pathSize: pathSize, context: context, runDelegateLocations: locations, passPolicy: policy, passFramesetters: &passFramesetters)
            {
                return passFill
            }
            return makeDirectFrameFill(framesetter: resolveFramesetter(), context: context, pathSize: pathSize)
        }

        if let width, width.isValidLayoutDimension {
            measuredWidth = width
            let querySize = CGSize(width: width, height: .greatestFiniteMagnitude)
            let pathWidth = width > 0 ? width : maxLayoutDimension
            let widthWasClamped = width <= 0 || width > maxLayoutDimension

            if usesFrameDerivedMeasurement {
                let fill = makeFill(pathSize: CGSize(width: min(pathWidth, maxLayoutDimension), height: maxLayoutDimension))
                if fill.isComplete, !widthWasClamped || fill.measuredSize.width < maxLayoutDimension / 2 {
                    measurementFill = fill
                    measuredSize = fill.measuredSize
                    if !fill.hasSoftWrap {
                        naturalSizeCache = fill.measuredSize
                        naturalUnbrokenWidth = fill.unbrokenWidth
                    }
                }
            }
            if measuredSize == nil {
                let suggested = CTFramesetterSuggestFrameSizeWithConstraints(resolveFramesetter(), CFRange(location: 0, length: 0), nil, querySize, nil)
                measuredSize = suggested
                if !usesFrameDerivedMeasurement || !widthWasClamped {
                    let pathHeight = suggested.height <= maxLayoutDimension ? maxLayoutDimension : maxLayoutHeight
                    var fullFill = makeFill(pathSize: CGSize(width: pathWidth, height: pathHeight))
                    if !fullFill.isComplete, pathHeight < maxLayoutHeight {
                        fullFill = makeFill(pathSize: CGSize(width: pathWidth, height: maxLayoutHeight))
                    }
                    adoptedFill = fullFill
                }
            }

            if let size = measuredSize {
                suggestedSizeEntry = (input: querySize, output: size)
                if width == .greatestFiniteMagnitude {
                    naturalSizeCache = size
                    naturalUnbrokenWidth = measurementFill?.unbrokenWidth
                }
            }
            if hasHighlightAttributes, let fill = measurementFill ?? adoptedFill, fill.isComplete {
                let containerWidth = width > 0 ? width : fill.pathSize.width
                let templates = extractHighlightTemplates(from: fill, attributedString: snapshot, hasAttachmentAttribute: attachmentSnapshot.hasAttachmentAttribute, containerWidth: containerWidth)
                fill.highlightCache.entry = CachedHighlightTemplates(containerWidth: containerWidth, templates: templates)
            }
        } else if !typesetsInPasses {
            _ = resolveFramesetter()
        }

        let typesetting = ImmutableTypesetting(
            typesetString: typesetString, framesetter: framesetter, passFramesetters: passFramesetters,
            fill: measurementFill ?? adoptedFill, suggestedSizeCache: suggestedSizeEntry, suggestedSizeHistory: suggestedSizeEntry.map { [$0] } ?? [],
            naturalSizeCache: naturalSizeCache, naturalUnbrokenWidth: naturalUnbrokenWidth, attachmentMetrics: attachmentSnapshot.metrics,
            hasAttachmentAttribute: attachmentSnapshot.hasAttachmentAttribute, hasHighlightAttributes: hasHighlightAttributes,
            hasLineDrawingActions: hasLineDrawingActions, usesFrameDerivedMeasurement: usesFrameDerivedMeasurement, runDelegateLocations: runDelegateLocations,
        )
        return TextLabel.PreparedLayout(attributedString: snapshot, measuredWidth: measuredWidth, measuredSize: measuredSize, typesetting: typesetting)
    }
}

public extension TextLabel {
    /// Immutable, thread-safe CoreText typesetting computed ahead of time, on or off the main thread.
    final class PreparedLayout: @unchecked Sendable {
        /// An immutable snapshot of the attributed string that was prepared.
        public let attributedString: NSAttributedString
        /// The width the text was measured and laid out for, or `nil` when none was supplied.
        public let measuredWidth: CGFloat?
        /// The size measured at ``measuredWidth`` with unconstrained height, or `nil` when ``measuredWidth`` is `nil`.
        public let measuredSize: CGSize?

        fileprivate let typesetting: ImmutableTypesetting

        fileprivate init(attributedString: NSAttributedString, measuredWidth: CGFloat?, measuredSize: CGSize?, typesetting: ImmutableTypesetting) {
            self.attributedString = attributedString
            self.measuredWidth = measuredWidth
            self.measuredSize = measuredSize
            self.typesetting = typesetting
        }

        /// Prepares CoreText typesetting for `attributedString` on any thread.
        public static func prepare(attributedString: NSAttributedString, fittingWidth width: CGFloat? = nil) -> TextLabel.PreparedLayout {
            TextLabel.Layout.prepareArtifacts(for: attributedString, fittingWidth: width)
        }
    }
}
