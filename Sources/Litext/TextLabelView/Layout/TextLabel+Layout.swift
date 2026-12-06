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
    /// The width of the whitespace at the line's logical end, which CoreText lets
    /// hang past the edge of the container rather than wrapping it.
    var trailingWhitespaceWidth: CGFloat
    /// Where the typographic box starts relative to the line origin: zero, or
    /// minus the hanging whitespace on a right-to-left line, whose trailing
    /// whitespace sits to the left of the origin.
    var minX: CGFloat

    /// The line's box in CoreText layout space (lower-left origin).
    ///
    /// CoreText places the first baseline `ascent` below the top of the path and
    /// spaces each following line by `descent + leading` below the previous one,
    /// so a line's leading belongs below its descent. Every consumer — selection
    /// rects, hit testing, draw culling — shares this box so they agree.
    ///
    /// The last line has no line below it, and the measured size stops at its
    /// descent, so its `leading` is stored as zero to keep its box inside the text.
    func rect(at origin: CGPoint, includingLeading: Bool = true) -> CGRect {
        let trailingGap = includingLeading ? leading : 0
        return CGRect(
            x: origin.x + minX,
            y: origin.y - descent - trailingGap,
            width: width,
            height: ascent + descent + trailingGap,
        )
    }

    /// `rect(at:includingLeading:)` with whitespace hanging past the container cut
    /// off at its edge, so selection and highlight rects stay inside the view.
    /// Glyphs that cannot fit — a single cluster wider than the container — are
    /// never cut.
    func clippedRect(at origin: CGPoint, containerWidth: CGFloat, includingLeading: Bool = true) -> CGRect {
        let box = rect(at: origin, includingLeading: includingLeading)
        let visibleMaxX = origin.x + width - trailingWhitespaceWidth
        let minX = max(box.minX, min(0, origin.x))
        let maxX = min(box.maxX, max(containerWidth, visibleMaxX))
        return CGRect(x: minX, y: box.minY, width: max(maxX - minX, 0), height: box.height)
    }
}

private extension CGRect {
    /// This rect narrowed to the horizontal extent of `box`; empty, at the nearer
    /// edge, when it lies entirely outside.
    func clippedHorizontally(to box: CGRect) -> CGRect {
        let clippedMinX = Swift.min(Swift.max(minX, box.minX), box.maxX)
        let clippedMaxX = Swift.max(Swift.min(maxX, box.maxX), clippedMinX)
        return CGRect(x: clippedMinX, y: minY, width: clippedMaxX - clippedMinX, height: height)
    }
}

/// How a line's characters are measured, by `rects(for:)` and
/// `TextLabel.Layout.characterIndex(at:)` alike.
private enum SelectionGeometry {
    /// One span between two caret offsets: the line reads left to right in
    /// logical order. Caret offsets split ligatures between their characters.
    case caretOffsets
    /// Each character between its own caret edges: a bidirectional line.
    case caretEdges
    /// Each cluster by the advance of its glyphs: a justified line, whose caret
    /// offsets CoreText reports without the space justification adds between
    /// glyphs.
    case glyphs
}

private struct LineHit {
    var line: CTLine
    var origin: CGPoint
}

/// Immutable highlight region geometry extracted in a `FrameFill`'s own coordinate space
/// (before shifting `y` by `anchorHeight - fill.pathSize.height`).
private struct HighlightRegionTemplate: @unchecked Sendable {
    let kind: TextLabel.HighlightRegion.Kind
    let attributes: [NSAttributedString.Key: Any]
    let stringRange: NSRange
    let rects: [CGRect]
}

private struct CachedHighlightTemplates: @unchecked Sendable {
    let containerWidth: CGFloat
    let templates: [HighlightRegionTemplate]
}

/// Shared per-`FrameFill` cache populated either during background preparation (before the
/// `PreparedLayout` is published) or on the main actor.
private final class HighlightTemplateCache: @unchecked Sendable {
    var entry: CachedHighlightTemplates?
}

private struct FrameFill: @unchecked Sendable {
    var lines: [CTLine]
    var lineOrigins: [CGPoint]
    var lineMetrics: [LineMetrics]
    var pathSize: CGSize
    var measuredSize: CGSize
    /// The widest line including its trailing whitespace: a path at least this
    /// wide breaks none of these lines.
    var unbrokenWidth: CGFloat
    var isComplete: Bool
    /// Whether any non-final line broke without a hard line break character.
    var hasSoftWrap: Bool = false
    /// Whether the line boxes descend in order (preserved under vertical origin shifts).
    var lineBoxesAreOrdered: Bool = true
    /// For each line, the typesetting pass that made it.
    var linePasses: [Int] = []
    /// The length of the string each pass in `linePasses` typeset. A line keeps that
    /// whole string alive, so a fill whose lines come from many passes holds more
    /// text than it shows.
    var passLengths: [Int: Int] = [:]
    /// Cached highlight region templates in this fill's coordinate space.
    var highlightCache = HighlightTemplateCache()
}

/// The lines one typesetting pass laid out, placed after the lines before its anchor.
/// See `TextLabel.Layout.typesetTail`.
private struct TailPass {
    var lines: [CTLine]
    var origins: [CGPoint]
    var metrics: [LineMetrics]
    /// Whether the pass typeset everything up to its end.
    var isComplete: Bool
}

/// What a layout typeset, kept by the next layout of an edited string so it can
/// reuse the lines before the edit. See `TextLabel.Layout.reuseTypesetting(from:)`.
private struct TypesettingSource {
    let string: NSAttributedString
    /// Complete fills of `string`, each for its own path size.
    let fills: [FrameFill]
    let attachmentMetrics: [AttachmentMetrics]
    let usesFrameDerivedMeasurement: Bool
}

/// The metrics an attachment's run delegate reported when its text was typeset.
private struct AttachmentMetrics: Equatable, Sendable {
    var location: Int
    var size: CGSize
    var descent: CGFloat?
}

public extension TextLabel {
    /// One laid-out glyph run, as `TextLabel.Layout.layoutRuns(matching:)` reports it.
    @MainActor
    struct LayoutRun {
        public let lineIndex: Int
        public let attributes: [NSAttributedString.Key: Any]
        public let stringRange: NSRange
        /// The run's typographic box: its advance width by the ascent and descent
        /// of its font (or of its attachment's run delegate).
        public let rect: CGRect
        /// The line's typographic box, from the bottom of its descent to the top of
        /// its ascent. The line's leading, which sits below the descent, is excluded,
        /// and trailing whitespace hanging past the container is cut off at its edge.
        public let lineRect: CGRect
    }

    /// One laid-out line, as `TextLabel.Layout.layoutLines` reports it.
    ///
    /// Geometry is in CoreText layout space (lower-left origin). Convert it with
    /// `viewRect(fromLayoutRect:)` before comparing it with view coordinates.
    @MainActor
    struct LayoutLine {
        /// The line's position among the laid-out lines, starting at zero.
        public let index: Int
        /// The characters the line shows, including any trailing whitespace and
        /// line break it ends with.
        public let stringRange: NSRange
        /// The line's typographic box, from the bottom of its descent to the top of
        /// its ascent, matching `LayoutRun.lineRect`: the leading below the descent
        /// is excluded, and trailing whitespace hanging past the container is cut
        /// off at its edge.
        public let rect: CGRect
        /// Where the line's baseline starts, the point CoreText draws the line from.
        public let baselineOrigin: CGPoint
        /// The typeset line itself, shared with the layout that drew it.
        ///
        /// Read glyph runs, positions and string indices from it to draw or animate
        /// the line yourself without typesetting the text again. Treat it as
        /// read-only and use it on the main actor, like the layout it came from.
        public let line: CTLine
    }
}

extension TextLabel {
    /// Measures, lays out and draws an attributed string with CoreText.
    ///
    /// `TextLabelView` and the SwiftUI `TextLabel` build one for each string they
    /// show; a layout can also be used on its own to measure or render text into a
    /// `CGContext`. Geometry it returns is in CoreText layout space (lower-left
    /// origin, flipped against `containerSize.height`); convert it with
    /// `viewRect(fromLayoutRect:)`.
    ///
    /// Subclasses that override a method should call `super`: the base
    /// implementations keep the measurement caches, the laid-out lines and the
    /// highlight regions in step. Typesetting is the expensive part, so it runs only
    /// when `containerSize` changes or `invalidateLayout()` is called; queries read
    /// the stored lines.
    ///
    /// Lookups by position (hit testing, draw culling) find their line by binary
    /// search, so they cost about the same on a long document as on a short one. A
    /// layout whose line boxes overlap out of order, which mixed font sizes under a
    /// small `lineHeightMultiple` can produce, falls back to scanning the lines and
    /// returns the same answers.
    @MainActor
    open class Layout: NSObject {
        /// An immutable snapshot of the string the layout was created with.
        open private(set) var attributedString: NSAttributedString

        /// The link and attachment regions of the laid-out text, in no particular
        /// order. Filled by `updateHighlightRegions()`; empty until it runs.
        ///
        /// Reading it is free: the array is built once per layout pass.
        open var highlightRegions: [TextLabel.HighlightRegion] {
            _highlightRegionsArray
        }

        /// Draws each line: its background, then its glyphs. `nil`, the default, draws
        /// each line with `CTLineDraw` alone.
        ///
        /// A `TextLabelView` sets it to its own `lineRenderer` on every layout it shows.
        /// Changing it changes only how the lines are drawn, never where; redraw the view
        /// that shows the layout afterwards.
        public final var lineRenderer: TextLabel.LineRenderer?

        /// How far outside the rect being drawn a line may lie and still be drawn, in
        /// points. Zero except while a tiled label draws a tile: ink a line leaves
        /// outside its own box belongs in the tile next to it as well, so a tile draws
        /// its neighbours' lines too, clipped to itself. A subclass that narrows what
        /// it draws to the context's clip widens the clip by this.
        package var drawingReach: CGFloat = 0

        /// The size the text is laid out in; zero or `.greatestFiniteMagnitude`
        /// leaves a dimension unconstrained. Text is anchored to the top.
        ///
        /// - Important: Performance-sensitive. Assigning a different size
        ///   typesets the text again, unless a `sizeThatFits(_:)` call at the same
        ///   width already did. Assigning an equal size does nothing.
        open var containerSize: CGSize {
            didSet {
                guard containerSize != oldValue else { return }
                generateLayout()
            }
        }

        /// `attributedString` as CoreText typesets it, with bare object replacement
        /// characters made to take no width; see `typesettingString(for:)`.
        private let typesetString: NSAttributedString

        /// Built the first time the whole string is typeset. A layout that reuses an
        /// earlier layout's lines never builds one: creating it costs about as much as
        /// typesetting the whole string.
        private var cachedFramesetter: CTFramesetter?
        private var framesetter: CTFramesetter {
            if let cachedFramesetter {
                return cachedFramesetter
            }
            let framesetter = CTFramesetterCreateWithAttributedString(typesetString)
            cachedFramesetter = framesetter
            return framesetter
        }

        /// The framesetters of the passes a long string is typeset in, by the range
        /// each lays out; see `makeFillInPasses(pathSize:)`. A pass covers the same
        /// range at every width, and building its string and its framesetter costs
        /// more than breaking its lines, so a layout typeset again at another width,
        /// as on every step of a resize, builds neither. The lines of the current
        /// fill keep the same framesetters alive, so holding them here holds nothing
        /// more.
        private var passFramesetters: [NSRange: CTFramesetter] = [:]

        /// What the layout of the previous string typeset; see `reuseTypesetting(from:)`.
        private var typesettingSource: TypesettingSource?
        private var attachmentMetrics: [AttachmentMetrics] = []
        private var hasAttachmentAttribute = false
        /// The fill the current lines came from, before its origins were moved into the
        /// container.
        private var adoptedFill: FrameFill?
        /// How many lines the last fill took from the source, for tests.
        private(set) var reusedLineCount = 0
        /// How much text the current lines keep alive, for tests.
        var retainedTextLength: Int {
            adoptedFill?.passLengths.values.reduce(0, +) ?? 0
        }

        /// Scoped source used when `TextLabelView` creates a layout through
        /// `makeTextLayout(_:)` from a pre-built layout or `PreparedLayout`.
        static var cloningSource: TextLabel.Layout?
        static var preparedSource: TextLabel.PreparedLayout?

        private var lines: [CTLine]?
        private var lineOrigins: [CGPoint]?
        private var lineMetrics: [LineMetrics]?
        /// Whether the line boxes descend in order: every box's bottom, middle and
        /// top lie at or below the previous box's. Line lookups binary-search
        /// when they do. Mixed font sizes squeezed by a small `lineHeightMultiple`
        /// can overlap boxes out of order, and those layouts keep the linear scan,
        /// so a lookup returns the same line either way.
        private(set) var lineBoxesAreOrdered = true
        private var _highlightRegions: [RegionKey: TextLabel.HighlightRegion]
        private var _highlightRegionsArray: [TextLabel.HighlightRegion] = []
        private var suggestedSizeCache: (input: CGSize, output: CGSize)?
        private var suggestedSizeHistory: [(input: CGSize, output: CGSize)] = []
        private var naturalSizeCache: CGSize?
        /// The narrowest width that keeps the natural line breaks. The measured width
        /// leaves out trailing whitespace, and CoreText wraps whitespace it does not
        /// let hang, such as a tab, so a width between the two can still break a line.
        private var naturalUnbrokenWidth: CGFloat?
        private var measurementFill: FrameFill?

        /// Changes whenever the laid-out lines change. Values are unique across
        /// layouts, so a stamp taken from one layout never matches another.
        private(set) var generation: Int
        private static var lastGeneration = 0

        private var _hasLineDrawingActions: Bool?
        private var hasLineDrawingActions: Bool {
            if let cached = _hasLineDrawingActions {
                return cached
            }
            let value = Self.attributedStringHasLineDrawingActions(attributedString)
            _hasLineDrawingActions = value
            return value
        }

        private var _hasHighlightAttributes: Bool?
        private var hasHighlightAttributes: Bool {
            if let cached = _hasHighlightAttributes {
                return cached
            }
            let value = hasAttachmentAttribute
                || Self.containsAttribute(.link, in: attributedString) { _ in true }
            _hasHighlightAttributes = value
            return value
        }

        private var _usesFrameDerivedMeasurement: Bool?
        private var usesFrameDerivedMeasurement: Bool {
            if let cached = _usesFrameDerivedMeasurement {
                return cached
            }
            let value = Self.frameDerivedMeasurementIsSafe(in: attributedString)
            _usesFrameDerivedMeasurement = value
            return value
        }

        /// Hosts that probe several candidate widths — self-sizing cells, multi-pass
        /// constraint solving, split-view drags — alternate between a few sizes, so a
        /// single-entry cache misses on every query and re-runs the framesetter.
        private static let suggestedSizeHistoryLimit = 4

        /// CoreText positions lines from the top of the layout path, so an
        /// unconstrained measurement only needs a path comfortably taller than any
        /// real container while keeping line origins in a precise double range.
        private nonisolated static let maxLayoutDimension: CGFloat = 1_000_000

        /// The tallest path the final layout grows to. Text taller than
        /// `maxLayoutDimension` (about 50,000 lines of body text) is common in long
        /// documents and would lose every line past that height, so the final
        /// layout allows far more while staying in a precise double range.
        private nonisolated static let maxLayoutHeight: CGFloat = 100_000_000

        private nonisolated(unsafe) static let linkRunKey = NSAttributedString.Key.link.rawValue as CFString
        private nonisolated(unsafe) static let attachmentRunKey = NSAttributedString.Key.litextAttachment.rawValue as CFString
        private static let lineDrawingRunKey = NSAttributedString.Key.litextLineDrawingAction.rawValue as CFString

        public init(attributedString: NSAttributedString) {
            if let source = Self.cloningSource, source.attributedString === attributedString {
                self.attributedString = source.attributedString
                typesetString = source.typesetString
                containerSize = .zero
                _highlightRegions = [:]
                generation = Self.makeGeneration()
                hasAttachmentAttribute = source.hasAttachmentAttribute
                super.init()
                adoptImmutableTypesetting(from: source)
                return
            }
            if let prepared = Self.preparedSource, prepared.attributedString === attributedString {
                self.attributedString = prepared.attributedString
                typesetString = prepared.typesetString
                containerSize = .zero
                _highlightRegions = [:]
                generation = Self.makeGeneration()
                hasAttachmentAttribute = prepared.hasAttachmentAttribute
                super.init()
                adoptImmutableTypesetting(from: prepared)
                return
            }
            // The framesetter works from its own snapshot of the string, and CTRun
            // ranges index that snapshot. Keeping the caller's (possibly mutable)
            // object would let later edits desynchronize attribute lookups and the
            // lazily computed flags from the laid-out runs. Copying an immutable
            // string only retains it.
            let snapshot = attributedString.copy() as! NSAttributedString
            self.attributedString = snapshot
            typesetString = Self.typesettingString(for: snapshot)
            containerSize = .zero
            let synced = Self.syncAttachmentRunMetrics(in: snapshot)
            attachmentMetrics = synced.metrics
            hasAttachmentAttribute = synced.hasAttachmentAttribute
            _highlightRegions = [:]
            generation = Self.makeGeneration()
            super.init()
        }

        /// Creates a layout from typesetting prepared ahead of time, on or off the main
        /// thread.
        ///
        /// The new layout owns its own `containerSize`, `lineRenderer` and
        /// `highlightRegions`, and adopts the prepared framesetter, measurement cache
        /// and laid-out lines without re-running CoreText.
        public convenience init(prepared: TextLabel.PreparedLayout) {
            Self.preparedSource = prepared
            defer { Self.preparedSource = nil }
            self.init(attributedString: prepared.attributedString)
        }

        /// Adopts the immutable CoreText framesetter, laid-out lines and measurement
        /// caches from `source` when both layouts represent equal text and unchanged
        /// attachment metrics.
        ///
        /// The two layouts stay independent: changing `containerSize`, `lineRenderer`
        /// or `highlightRegions` on either never affects the other. Call this before
        /// measuring or laying out this layout.
        public final func adoptTypesetting(from source: TextLabel.Layout) {
            guard source !== self,
                  source.attributedString === attributedString
                  || source.attributedString.isEqual(to: attributedString)
            else { return }
            adoptImmutableTypesetting(from: source)
        }

        /// Adopts the immutable CoreText framesetter, laid-out lines and measurement
        /// caches from `prepared` when it represents equal text and unchanged
        /// attachment metrics.
        public final func adoptPreparedLayout(_ prepared: TextLabel.PreparedLayout) {
            guard prepared.attributedString === attributedString
                || prepared.attributedString.isEqual(to: attributedString)
            else { return }
            adoptImmutableTypesetting(from: prepared)
        }

        private func adoptImmutableTypesetting(from source: TextLabel.Layout) {
            _hasLineDrawingActions = source._hasLineDrawingActions
            _hasHighlightAttributes = source._hasHighlightAttributes
            _usesFrameDerivedMeasurement = source._usesFrameDerivedMeasurement
            _runDelegateLocations = source._runDelegateLocations
            hasAttachmentAttribute = source.hasAttachmentAttribute

            if source.hasAttachmentAttribute {
                let synced = Self.syncAttachmentRunMetrics(in: attributedString)
                attachmentMetrics = synced.metrics
                guard synced.metrics == source.attachmentMetrics else { return }
            } else {
                attachmentMetrics = []
            }

            if cachedFramesetter == nil {
                cachedFramesetter = source.cachedFramesetter
            }
            if passFramesetters.isEmpty, !source.passFramesetters.isEmpty {
                passFramesetters = source.passFramesetters
            }
            if measurementFill == nil {
                measurementFill = source.measurementFill ?? source.adoptedFill
            }
            if suggestedSizeCache == nil {
                suggestedSizeCache = source.suggestedSizeCache
            }
            if suggestedSizeHistory.isEmpty, !source.suggestedSizeHistory.isEmpty {
                suggestedSizeHistory = source.suggestedSizeHistory
            }
            if naturalSizeCache == nil {
                naturalSizeCache = source.naturalSizeCache
                naturalUnbrokenWidth = source.naturalUnbrokenWidth
            }
        }

        private func adoptImmutableTypesetting(from prepared: TextLabel.PreparedLayout) {
            _hasLineDrawingActions = prepared.hasLineDrawingActions
            _hasHighlightAttributes = prepared.hasHighlightAttributes
            _usesFrameDerivedMeasurement = prepared.usesFrameDerivedMeasurement
            _runDelegateLocations = prepared.runDelegateLocations
            hasAttachmentAttribute = prepared.hasAttachmentAttribute

            if prepared.hasAttachmentAttribute {
                let synced = Self.syncAttachmentRunMetrics(in: attributedString)
                attachmentMetrics = synced.metrics
                guard synced.metrics == prepared.attachmentMetrics else { return }
            } else {
                attachmentMetrics = []
            }

            if cachedFramesetter == nil {
                cachedFramesetter = prepared.framesetter
            }
            if passFramesetters.isEmpty, !prepared.passFramesetters.isEmpty {
                passFramesetters = prepared.passFramesetters
            }
            if measurementFill == nil {
                measurementFill = prepared.measurementFill ?? prepared.adoptedFill
            }
            if suggestedSizeCache == nil, let entry = prepared.suggestedSizeEntry {
                suggestedSizeCache = entry
                if suggestedSizeHistory.isEmpty {
                    suggestedSizeHistory = [entry]
                }
            }
            if naturalSizeCache == nil {
                naturalSizeCache = prepared.naturalSizeCache
                naturalUnbrokenWidth = prepared.naturalUnbrokenWidth
            }
        }

        var hasReusableTypesetting: Bool {
            cachedFramesetter != nil || !passFramesetters.isEmpty || measurementFill != nil || adoptedFill != nil
        }

        /// Regenerates CoreText lines for the current `containerSize`.
        ///
        /// `containerSize` already triggers layout regeneration when assigned. Call this only after
        /// external state referenced by run delegates or custom drawing callbacks changes.
        ///
        /// - Important: Performance-sensitive. This drops every measurement cache,
        ///   rebuilds the framesetter and typesets the whole string again.
        open func invalidateLayout() {
            suggestedSizeCache = nil
            suggestedSizeHistory.removeAll()
            naturalSizeCache = nil
            naturalUnbrokenWidth = nil
            measurementFill = nil
            adoptedFill = nil
            // Lines typeset for an earlier string read their attachments' old metrics.
            typesettingSource = nil
            // CoreText caches the typographic bounds it obtained from a run delegate inside
            // the framesetter, and never asks again for the lifetime of that framesetter.
            // Rebuilding lines from the existing one would pick up an attachment's new width
            // while keeping its old line height, so the framesetter is rebuilt too — this is
            // the only way a changed run delegate is observed.
            let synced = Self.syncAttachmentRunMetrics(in: attributedString)
            attachmentMetrics = synced.metrics
            hasAttachmentAttribute = synced.hasAttachmentAttribute
            cachedFramesetter = nil
            passFramesetters.removeAll()
            generateLayout()
        }

        /// Lets this layout reuse what `previous` typeset, so an edit typesets only the
        /// paragraphs it changed.
        ///
        /// `TextLabelView` calls it for every new string, with the layout of the string it
        /// replaces. Lines are reused up to the paragraph before the first changed one,
        /// and only when the text up to that change, its attributes and the metrics of its
        /// attachments are all unchanged; the result is the same as typesetting the whole
        /// string. A streamed document, which only grows at its end, then costs about one
        /// paragraph per update instead of the whole text.
        ///
        /// Call it before this layout is first measured or laid out. `invalidateLayout()`
        /// forgets it.
        ///
        /// - Important: Performance-sensitive. Holding on costs nothing until this layout
        ///   typesets: then the two strings are compared up to the change, character by
        ///   character and attribute run by attribute run.
        public final func reuseTypesetting(from previous: TextLabel.Layout) {
            guard previous !== self else { return }
            let fills = [previous.adoptedFill, previous.measurementFill]
                .compactMap(\.self)
                .filter(\.isComplete)
            guard !fills.isEmpty else {
                // The previous layout never typeset; what it could have reused still applies.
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

        /// Pushes each attachment's current `size` into the metrics its run delegate
        /// reports, so a subclass that computes `size` is measured with today's value.
        /// Returns the metrics in text order and whether any `.litextAttachment`
        /// attribute appeared in `string`.
        private static func syncAttachmentRunMetrics(
            in string: NSAttributedString,
        ) -> (metrics: [AttachmentMetrics], hasAttachmentAttribute: Bool) {
            guard string.length > 0 else { return ([], false) }
            var metrics: [AttachmentMetrics] = []
            var hasAttachmentAttribute = false
            string.enumerateAttribute(
                .litextAttachment,
                in: NSRange(location: 0, length: string.length),
                options: [],
            ) { value, range, _ in
                guard let value else { return }
                hasAttachmentAttribute = true
                guard let attachment = value as? TextLabel.Attachment else { return }
                let synced = attachment.syncRunMetrics()
                metrics.append(AttachmentMetrics(
                    location: range.location,
                    size: synced.size,
                    descent: synced.descent,
                ))
            }
            return (metrics, hasAttachmentAttribute)
        }

        /// Reads each attachment's current run-delegate metrics box without hopping to
        /// the main actor, for background preparation.
        fileprivate nonisolated static func snapshotAttachmentRunMetrics(
            in string: NSAttributedString,
        ) -> (metrics: [AttachmentMetrics], hasAttachmentAttribute: Bool) {
            guard string.length > 0 else { return ([], false) }
            var metrics: [AttachmentMetrics] = []
            var hasAttachmentAttribute = false
            string.enumerateAttribute(
                .litextAttachment,
                in: NSRange(location: 0, length: string.length),
                options: [],
            ) { value, range, _ in
                guard let value else { return }
                hasAttachmentAttribute = true
                guard let attachment = value as? TextLabel.Attachment else { return }
                metrics.append(AttachmentMetrics(
                    location: range.location,
                    size: attachment.runMetrics.size,
                    descent: attachment.runMetrics.descent,
                ))
            }
            return (metrics, hasAttachmentAttribute)
        }

        /// The size the text needs within `size`. Zero or `.greatestFiniteMagnitude`
        /// leaves a dimension unconstrained; a proposal with a NaN, negative or
        /// infinite dimension is invalid and measures as `.zero`.
        ///
        /// - Important: Performance-sensitive. The last few proposals are cached,
        ///   and a proposal the unconstrained size already fits is answered without
        ///   typesetting; any other proposal runs CoreText over the whole string.
        ///   Hosts that probe many widths should reuse a few rather than vary them
        ///   continuously.
        open func sizeThatFits(_ size: CGSize) -> CGSize {
            guard size.isValidLayoutSize else { return .zero }
            if let suggestedSizeCache, suggestedSizeCache.input == size {
                return suggestedSizeCache.output
            }
            if let remembered = suggestedSizeHistory.first(where: { $0.input == size }) {
                suggestedSizeCache = remembered
                return remembered.output
            }
            // Proposals at the same width whose height is effectively unbounded
            // (`.greatestFiniteMagnitude` vs `maxLayoutHeight`) yield identical sizes
            // whenever the measured height fits comfortably below `maxLayoutDimension`.
            if size.height >= Self.maxLayoutHeight,
               let compatible = suggestedSizeHistory.first(where: {
                   $0.input.width == size.width
                       && $0.input.height >= Self.maxLayoutHeight
                       && $0.output.height < Self.maxLayoutDimension
               })
            {
                rememberSuggestedSize(input: size, output: compatible.output)
                return compatible.output
            }

            // Fast path: once the unconstrained (natural) size is known, any constraint
            // that already fits it cannot change line breaking, so the framesetter pass
            // can be skipped for those queries.
            if let naturalSizeCache,
               (naturalUnbrokenWidth ?? naturalSizeCache.width) <= size.width,
               naturalSizeCache.height <= size.height
            {
                rememberSuggestedSize(input: size, output: naturalSizeCache)
                return naturalSizeCache
            }

            var measuredFill: FrameFill?
            if usesFrameDerivedMeasurement {
                // Measuring through an actual frame lets `generateLayout()` adopt the
                // laid-out lines directly instead of running a second framesetter pass.
                // The framesetter treats non-positive dimensions as unconstrained;
                // mirror that before building the frame.
                let constraint = CGSize(
                    width: size.width > 0 ? size.width : Self.maxLayoutDimension,
                    height: size.height > 0 ? size.height : Self.maxLayoutDimension,
                )
                let fill = makeFrameFill(constraint: constraint, clampsToMaxLayoutDimension: true)

                // Content that hits the maxLayoutDimension cap (dropped lines, or a
                // line soft-wrapped by the clamped path width — such a wrap always
                // leaves a line wider than half the path) cannot be trusted and is
                // measured by the framesetter below instead.
                let widthWasClamped = size.width <= 0 || size.width > Self.maxLayoutDimension
                if fill.isComplete,
                   !widthWasClamped || fill.measuredSize.width < Self.maxLayoutDimension / 2
                {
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
                suggestedSize = CTFramesetterSuggestFrameSizeWithConstraints(
                    framesetter,
                    CFRange(location: 0, length: 0),
                    nil,
                    size,
                    nil,
                )
            }
            if size.width == CGFloat.greatestFiniteMagnitude, size.height == CGFloat.greatestFiniteMagnitude {
                naturalSizeCache = suggestedSize
                naturalUnbrokenWidth = measuredFill?.unbrokenWidth
            }
            rememberSuggestedSize(input: size, output: suggestedSize)
            return suggestedSize
        }

        /// Records a measurement in both the most-recent slot and the small history
        /// consulted when a host alternates between candidate widths.
        private func rememberSuggestedSize(input: CGSize, output: CGSize) {
            suggestedSizeCache = (input: input, output: output)
            suggestedSizeHistory.removeAll { $0.input == input }
            suggestedSizeHistory.insert((input: input, output: output), at: 0)
            if suggestedSizeHistory.count > Self.suggestedSizeHistoryLimit {
                suggestedSizeHistory.removeLast()
            }
        }

        /// Draws every laid-out line into `context`, which uses a top-left origin
        /// like a view's drawing context. Same as `draw(in:visibleRect:)` with `nil`.
        open func draw(in context: CGContext) {
            draw(in: context, visibleRect: nil)
        }

        /// Draws the laid-out text, restricted to the lines intersecting `visibleRect`.
        ///
        /// The rect uses a top-left origin in the same space as `containerSize`, matching the
        /// dirty rect handed to a view's `draw(_:)`. Passing `nil` draws every line.
        ///
        /// - Important: Performance-sensitive: this runs on every display pass.
        ///   Pass the dirty rect so long text draws only the lines in view, found
        ///   by binary search.
        open func draw(in context: CGContext, visibleRect: CGRect?) {
            guard containerSize.isValidLayoutSize,
                  let lines,
                  let lineOrigins,
                  !lines.isEmpty
            else { return }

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

        /// Draws one laid-out line at the text position already set on `context`.
        ///
        /// Called by `draw(in:visibleRect:)` for every visible line, with the context
        /// flipped into CoreText's coordinate space. The default hands the line to
        /// `lineRenderer`, background first, or calls `CTLineDraw` when there is none.
        /// Override to draw a line's glyph runs yourself — with per-run alpha, say — or
        /// set a `lineRenderer` to change how lines look without a layout subclass.
        ///
        /// - Important: Performance-sensitive: this runs for every visible line on
        ///   every display pass. Avoid allocating or measuring text here.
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

        /// The number of laid-out lines intersecting `rect`; `nil` counts every line.
        /// `rect` uses a top-left origin, like `draw(in:visibleRect:)`.
        open func visibleLineCount(in rect: CGRect?) -> Int {
            lineIndices(intersecting: rect).count
        }

        /// Returns laid-out glyph runs that carry `key`.
        ///
        /// Rects are in the same CoreText layout space returned by `rects(for:)`:
        /// lower-left origin, before a `TextLabelView` converts them to view space.
        ///
        /// - Important: Performance-sensitive. Each call walks every glyph run of
        ///   every line and builds a new array; cache the result for the current
        ///   layout instead of calling it per frame or per touch.
        open func layoutRuns(matching key: NSAttributedString.Key) -> [TextLabel.LayoutRun] {
            guard let lines, let lineMetrics else { return [] }

            var result = [TextLabel.LayoutRun]()
            enumerateRuns(
                inLines: 0 ..< lines.count,
                carrying: key.rawValue as CFString,
            ) { lineIndex, _, lineOrigin, glyphRun in
                let attributes = CTRunGetAttributes(glyphRun) as? [NSAttributedString.Key: Any] ?? [:]
                result.append(TextLabel.LayoutRun(
                    lineIndex: lineIndex,
                    attributes: attributes,
                    stringRange: NSRange(CTRunGetStringRange(glyphRun)),
                    rect: Self.runBoundingRect(glyphRun, lineOrigin: lineOrigin),
                    lineRect: lineMetrics[lineIndex].clippedRect(
                        at: lineOrigin,
                        containerWidth: containerSize.width,
                        includingLeading: false,
                    ),
                ))
            }
            return result
        }

        /// The laid-out lines, top to bottom; empty before `containerSize` is set or
        /// when there is no text.
        ///
        /// Use it to count lines, find where a line breaks, or align with the first
        /// or last baseline. Geometry is in layout space.
        ///
        /// - Important: Performance-sensitive. Each read builds a new array with one
        ///   entry per line, without typesetting; read it once per layout rather
        ///   than per frame on very long text.
        open var layoutLines: [TextLabel.LayoutLine] {
            guard let lines, let lineOrigins, let lineMetrics else { return [] }
            return lines.indices.map { index in
                TextLabel.LayoutLine(
                    index: index,
                    stringRange: NSRange(CTLineGetStringRange(lines[index])),
                    rect: lineMetrics[index].clippedRect(
                        at: lineOrigins[index],
                        containerWidth: containerSize.width,
                        includingLeading: false,
                    ),
                    baselineOrigin: lineOrigins[index],
                    line: lines[index],
                )
            }
        }

        private func processLineDrawingActions(in context: CGContext, lineIndices: Range<Int>) {
            guard hasLineDrawingActions, let lines, let lineOrigins else { return }

            // An action is line-scoped, but CoreText splits a line into several runs
            // wherever attributes or fonts change. Each action runs once per line.
            var invokedActions: [ObjectIdentifier] = []
            for lineIndex in lineIndices {
                let line = lines[lineIndex]
                let glyphRuns = CTLineGetGlyphRuns(line)
                let runCount = CFArrayGetCount(glyphRuns)
                invokedActions.removeAll(keepingCapacity: true)
                for runIndex in 0 ..< runCount {
                    let glyphRun = unsafeBitCast(CFArrayGetValueAtIndex(glyphRuns, runIndex), to: CTRun.self)
                    guard let action = Self.runAttributeValue(glyphRun, Self.lineDrawingRunKey)
                        as? TextLabel.LineDrawingAction
                    else { continue }
                    let actionID = ObjectIdentifier(action)
                    guard !invokedActions.contains(actionID) else { continue }
                    invokedActions.append(actionID)

                    context.saveGState()
                    action.action(context, line, lineOrigins[lineIndex])
                    context.restoreGState()
                }
            }
        }

        /// Calls `body` for every glyph run in `lineIndices` that carries `key`,
        /// in line order and then in the line's run order.
        ///
        /// Runs are pre-filtered through `runAttributeValue`, so attribute
        /// dictionaries are only bridged into Swift for runs the caller wants.
        private func enumerateRuns(
            inLines lineIndices: Range<Int>,
            carrying key: CFString,
            _ body: (_ lineIndex: Int, _ line: CTLine, _ lineOrigin: CGPoint, _ run: CTRun) -> Void,
        ) {
            guard let lines, let lineOrigins else { return }

            for lineIndex in lineIndices {
                let line = lines[lineIndex]
                let glyphRuns = CTLineGetGlyphRuns(line)
                let runCount = CFArrayGetCount(glyphRuns)
                for runIndex in 0 ..< runCount {
                    let glyphRun = unsafeBitCast(CFArrayGetValueAtIndex(glyphRuns, runIndex), to: CTRun.self)
                    guard Self.runAttributeValue(glyphRun, key) != nil else { continue }
                    body(lineIndex, line, lineOrigins[lineIndex], glyphRun)
                }
            }
        }

        /// Rebuilds `highlightRegions` from the laid-out lines. `TextLabelView` calls
        /// it after each layout pass that changed the lines; call it yourself after
        /// setting `containerSize` on a layout you use on its own.
        ///
        /// - Important: Performance-sensitive. Text with links or attachments is
        ///   walked run by run; text with neither returns at once.
        open func updateHighlightRegions() {
            _highlightRegions.removeAll()
            // Extraction walks every glyph run of every line. Text carrying neither
            // links nor attachments can never produce a region, so the walk is skipped
            // rather than repeated on each layout pass.
            guard hasHighlightAttributes, let fill = adoptedFill else {
                _highlightRegionsArray = []
                return
            }
            let containerWidth = containerSize.width
            let templates: [HighlightRegionTemplate]
            if let cached = fill.highlightCache.entry, cached.containerWidth == containerWidth {
                templates = cached.templates
            } else {
                templates = Self.extractHighlightTemplates(
                    from: fill,
                    attributedString: attributedString,
                    hasAttachmentAttribute: hasAttachmentAttribute,
                    containerWidth: containerWidth,
                )
                fill.highlightCache.entry = CachedHighlightTemplates(
                    containerWidth: containerWidth,
                    templates: templates,
                )
            }
            let offsetY = anchorHeight - fill.pathSize.height
            materializeHighlightRegions(from: templates, offsetY: offsetY)
        }

        private func materializeHighlightRegions(
            from templates: [HighlightRegionTemplate],
            offsetY: CGFloat,
        ) {
            guard !templates.isEmpty else {
                _highlightRegionsArray = []
                return
            }
            var regions = [TextLabel.HighlightRegion]()
            regions.reserveCapacity(templates.count)
            for template in templates {
                let region = TextLabel.HighlightRegion(
                    kind: template.kind,
                    attributes: template.attributes,
                    stringRange: template.stringRange,
                )
                if offsetY == 0 {
                    for rect in template.rects {
                        region.addRect(rect)
                    }
                } else {
                    for rect in template.rects {
                        region.addRect(CGRect(
                            x: rect.origin.x,
                            y: rect.origin.y + offsetY,
                            width: rect.size.width,
                            height: rect.size.height,
                        ))
                    }
                }
                _highlightRegions[RegionKey(kind: template.kind, location: template.stringRange.location)] = region
                regions.append(region)
            }
            _highlightRegionsArray = regions
        }

        /// The rects covering `range`, in CoreText layout space (lower-left origin).
        /// Use `viewRect(fromLayoutRect:)` to convert them to view space.
        ///
        /// A line gives one rect for the part of `range` it shows, or several on a
        /// bidirectional line. Lines outside `range` are skipped by a binary search,
        /// so the cost grows with the lines `range` covers, not the whole text.
        open func rects(for range: NSRange) -> [CGRect] {
            var rects = [CGRect]()
            enumerateTextRects(in: range) { rect in
                rects.append(rect)
            }
            return rects
        }

        /// Calls `block` with each rect `rects(for:)` would return, in line order,
        /// without collecting them into an array.
        open func enumerateTextRects(in range: NSRange, using block: (CGRect) -> Void) {
            guard let range = NSRange.sanitized(range, within: attributedString.length),
                  let lines,
                  let lineOrigins,
                  let lineMetrics
            else { return }

            let rangeEnd = range.location + range.length
            for i in Self.firstLineIndex(endingAfter: range.location, in: lines) ..< lines.count {
                let line = lines[i]
                let lineRange = CTLineGetStringRange(line)

                let lineStart = lineRange.location
                let lineEnd = lineStart + lineRange.length
                // Frame lines cover the string in order, so no later line can overlap.
                if lineStart >= rangeEnd {
                    break
                }
                let overlapStart = max(lineStart, range.location)
                let overlapEnd = min(lineEnd, rangeEnd)

                if overlapStart >= overlapEnd {
                    continue
                }

                let lineOrigin = lineOrigins[i]
                let lineBox = lineMetrics[i].clippedRect(at: lineOrigin, containerWidth: containerSize.width)
                for extent in horizontalExtents(
                    of: line,
                    width: lineMetrics[i].width,
                    overlapStart: overlapStart,
                    overlapEnd: overlapEnd,
                    lineStart: lineStart,
                    lineEnd: lineEnd,
                ) {
                    block(CGRect(
                        x: lineOrigin.x + extent.lowerBound,
                        y: lineBox.minY,
                        width: extent.upperBound - extent.lowerBound,
                        height: lineBox.height,
                    ).clippedHorizontally(to: lineBox))
                }
            }
        }

        /// The index of the first line whose string range ends after `index`, or
        /// `lines.count` if none does. Frame lines hold consecutive, ascending string
        /// ranges, so the lines before it cannot contain `index` or anything later.
        private nonisolated static func firstLineIndex(endingAfter index: Int, in lines: [CTLine]) -> Int {
            var low = 0
            var high = lines.count
            while low < high {
                let mid = (low + high) / 2
                let lineRange = CTLineGetStringRange(lines[mid])
                if lineRange.location + lineRange.length > index {
                    high = mid
                } else {
                    low = mid + 1
                }
            }
            return low
        }

        /// The x-extents, relative to the line origin and in visual order, covered
        /// by the characters in `overlapStart ..< overlapEnd`.
        ///
        /// Lines whose runs are all left-to-right in logical order map the range
        /// to one span between two caret offsets. Bidirectional lines can show a
        /// logically contiguous range as several visual segments, so those are
        /// measured character by character between caret edges, and justified
        /// lines glyph by glyph (see `SelectionGeometry`).
        private func horizontalExtents(
            of line: CTLine,
            width: CGFloat,
            overlapStart: CFIndex,
            overlapEnd: CFIndex,
            lineStart: CFIndex,
            lineEnd: CFIndex,
        ) -> [ClosedRange<CGFloat>] {
            let glyphRuns = CTLineGetGlyphRuns(line) as NSArray
            let extents: [ClosedRange<CGFloat>]
            switch selectionGeometry(of: glyphRuns, lineStart: lineStart) {
            case .caretOffsets:
                let startOffset = overlapStart > lineStart
                    ? CTLineGetOffsetForStringIndex(line, overlapStart, nil)
                    : 0
                let endOffset = overlapEnd < lineEnd
                    ? CTLineGetOffsetForStringIndex(line, overlapEnd, nil)
                    : width
                return [startOffset ... max(startOffset, endOffset)]
            case .caretEdges:
                extents = caretEdgeExtents(
                    of: line,
                    glyphRuns: glyphRuns,
                    overlapStart: overlapStart,
                    overlapEnd: overlapEnd,
                    lineStart: lineStart,
                )
            case .glyphs:
                extents = Self.glyphExtents(of: glyphRuns, overlapStart: overlapStart, overlapEnd: overlapEnd)
            }

            // Characters that touch visually share one rect.
            var merged = [ClosedRange<CGFloat>]()
            for extent in extents.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                if let last = merged.last, extent.lowerBound <= last.upperBound + 0.5 {
                    merged[merged.count - 1] = last.lowerBound ... max(last.upperBound, extent.upperBound)
                } else {
                    merged.append(extent)
                }
            }
            return merged
        }

        /// Each composed character's extent between its caret edges, relative to the
        /// line origin.
        ///
        /// Caret edges partition a bidirectional line without gaps or overlaps, split
        /// ligatures between their characters, and keep kerning and marks with negative
        /// advances from pushing one character's box into its neighbour's. A character
        /// CoreText reports no caret edge for falls back to the glyph that draws it.
        private func caretEdgeExtents(
            of line: CTLine,
            glyphRuns: NSArray,
            overlapStart: CFIndex,
            overlapEnd: CFIndex,
            lineStart: CFIndex,
        ) -> [ClosedRange<CGFloat>] {
            let edges = Self.caretEdges(of: line)
            let string = attributedString.string as NSString
            var extents = [ClosedRange<CGFloat>]()
            var index = max(string.rangeOfComposedCharacterSequence(at: overlapStart).location, lineStart)
            while index < overlapEnd {
                let characterEnd = NSMaxRange(string.rangeOfComposedCharacterSequence(at: index))
                if let extent = Self.union(of: edges, in: index ..< characterEnd) {
                    extents.append(extent)
                } else {
                    extents += Self.glyphExtents(of: glyphRuns, overlapStart: index, overlapEnd: characterEnd)
                }
                index = characterEnd
            }
            return extents
        }

        /// The caret offsets CoreText reports for each string index of `line`, as the
        /// span between the smallest and the largest.
        private static func caretEdges(of line: CTLine) -> [CFIndex: ClosedRange<CGFloat>] {
            var edges = [CFIndex: ClosedRange<CGFloat>]()
            CTLineEnumerateCaretOffsets(line) { offset, index, _, _ in
                let offset = CGFloat(offset)
                if let edge = edges[index] {
                    edges[index] = min(edge.lowerBound, offset) ... max(edge.upperBound, offset)
                } else {
                    edges[index] = offset ... offset
                }
            }
            return edges
        }

        private static func union(
            of edges: [CFIndex: ClosedRange<CGFloat>],
            in indices: Range<CFIndex>,
        ) -> ClosedRange<CGFloat>? {
            var result: ClosedRange<CGFloat>?
            for index in indices {
                guard let edge = edges[index] else { continue }
                result = result.map { min($0.lowerBound, edge.lowerBound) ... max($0.upperBound, edge.upperBound) } ?? edge
            }
            return result
        }

        /// The advance boxes of the glyphs drawing `overlapStart ..< overlapEnd`.
        ///
        /// A glyph stands for its whole cluster: a surrogate pair, a ZWJ sequence or
        /// a ligature has characters with no glyph of their own, and those are
        /// covered by the glyph that draws them.
        private static func glyphExtents(
            of glyphRuns: NSArray,
            overlapStart: CFIndex,
            overlapEnd: CFIndex,
        ) -> [ClosedRange<CGFloat>] {
            var extents = [ClosedRange<CGFloat>]()
            for runIndex in 0 ..< glyphRuns.count {
                let glyphRun = glyphRuns[runIndex] as! CTRun
                let runRange = CTRunGetStringRange(glyphRun)
                guard runRange.location < overlapEnd,
                      runRange.location + runRange.length > overlapStart
                else { continue }

                let glyphCount = CTRunGetGlyphCount(glyphRun)
                guard glyphCount > 0 else { continue }
                var stringIndices = [CFIndex](repeating: 0, count: glyphCount)
                var positions = [CGPoint](repeating: .zero, count: glyphCount)
                var advances = [CGSize](repeating: .zero, count: glyphCount)
                let allGlyphs = CFRange(location: 0, length: 0)
                CTRunGetStringIndices(glyphRun, allGlyphs, &stringIndices)
                CTRunGetPositions(glyphRun, allGlyphs, &positions)
                CTRunGetAdvances(glyphRun, allGlyphs, &advances)

                let clusterStarts = Array(Set(stringIndices)).sorted()
                let runEnd = runRange.location + runRange.length
                for glyphIndex in 0 ..< glyphCount {
                    let clusterStart = stringIndices[glyphIndex]
                    let clusterEnd = clusterEnd(startingAt: clusterStart, in: clusterStarts) ?? runEnd
                    guard clusterStart < overlapEnd, clusterEnd > overlapStart else { continue }
                    let minX = positions[glyphIndex].x
                    let maxX = minX + advances[glyphIndex].width
                    extents.append(min(minX, maxX) ... max(minX, maxX))
                }
            }
            return extents
        }

        /// The first cluster start after `start` in the sorted `clusterStarts`,
        /// which is where the cluster beginning at `start` ends; `nil` for the last one.
        private static func clusterEnd(startingAt start: CFIndex, in clusterStarts: [CFIndex]) -> CFIndex? {
            var low = 0
            var high = clusterStarts.count
            while low < high {
                let mid = (low + high) / 2
                if clusterStarts[mid] > start {
                    high = mid
                } else {
                    low = mid + 1
                }
            }
            return low < clusterStarts.count ? clusterStarts[low] : nil
        }

        private func selectionGeometry(of glyphRuns: NSArray, lineStart: CFIndex) -> SelectionGeometry {
            if lineStart < attributedString.length,
               let style = attributedString.attribute(.paragraphStyle, at: lineStart, effectiveRange: nil)
               as? NSParagraphStyle,
               style.alignment == .justified
            {
                return .glyphs
            }
            return Self.runsAreVisuallyOrdered(glyphRuns) ? .caretOffsets : .caretEdges
        }

        /// Whether logical order matches visual order across `glyphRuns`: every run
        /// is left-to-right and each starts after the previous one in the string.
        private static func runsAreVisuallyOrdered(_ glyphRuns: NSArray) -> Bool {
            var previousEnd = 0
            for runIndex in 0 ..< glyphRuns.count {
                let glyphRun = glyphRuns[runIndex] as! CTRun
                if CTRunGetStatus(glyphRun).contains(.rightToLeft) {
                    return false
                }
                let runRange = CTRunGetStringRange(glyphRun)
                if runRange.location < previousEnd {
                    return false
                }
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
            lines = nil
            lineOrigins = nil
            lineMetrics = nil

            // An invalid container (NaN, negative or infinite) holds no text. Skip
            // CoreText entirely: a NaN width, for one, fits no line, yet fails every
            // comparison, so the path width would read it as unconstrained, and
            // measuring it can hand it to the framesetter, which walks the whole path
            // looking for a line that fits: about a second for a 1e8-point one.
            guard containerSize.isValidLayoutSize else {
                adopt(FrameFill(
                    lines: [],
                    lineOrigins: [],
                    lineMetrics: [],
                    pathSize: .zero,
                    measuredSize: .zero,
                    unbrokenWidth: 0,
                    isComplete: false,
                ))
                return
            }

            // A measurement or earlier layout pass over the same width (or an
            // unwrapped fill that already fits) laid out every line; reuse it and
            // translate the origins into the container's height.
            if adoptExistingFillIfMatching() {
                return
            }

            // Measuring at this width may lay out a frame; adopting it avoids
            // typesetting the same text a second time. Measurement frames stop at
            // `maxLayoutDimension`; taller text falls back to the framesetter,
            // which still reports its full height here.
            let naturalHeight = sizeThatFits(CGSize(
                width: containerSize.width,
                height: Self.maxLayoutHeight,
            )).height
            if adoptExistingFillIfMatching() {
                return
            }

            // CoreText fills a frame only as far as its path allows and silently
            // discards the lines beyond it. A host whose height trails its content
            // — a resize, a pending measurement — would lose the tail of the text
            // along with every attachment and run living there, so the path is as
            // tall as a measurement's. Text stays anchored to the top of
            // `containerSize`, so lines past the container simply fall outside the
            // view and are clipped rather than lost. Using the measurement's path
            // height also makes the line origins bit-identical to an adopted
            // measurement, whichever of the two produced the lines. Only text
            // taller than a measurement frame holds gets the taller path.
            let pathHeight = naturalHeight <= Self.maxLayoutDimension
                ? Self.maxLayoutDimension
                : Self.maxLayoutHeight
            var fill = makeFrameFill(
                constraint: CGSize(width: layoutPathWidth, height: pathHeight),
                clampsToMaxLayoutDimension: false,
            )
            // CoreText can need more height than it measures: a maximum line height
            // below the font's gives lines a negative descent, and the measured
            // height then stops above the last baseline, which the frame requires.
            // Text measured just under the shorter path can still overflow it, so
            // rather than lose its last line, lay out once more in the tallest path.
            if !fill.isComplete, pathHeight < Self.maxLayoutHeight {
                fill = makeFrameFill(
                    constraint: CGSize(width: layoutPathWidth, height: Self.maxLayoutHeight),
                    clampsToMaxLayoutDimension: false,
                )
            }
            adopt(fill)
        }

        /// The path width lines are broken at. Like `sizeThatFits(_:)` and the
        /// framesetter, a zero width means unconstrained, so a container sized to
        /// text that measures zero wide (whitespace only) keeps the lines that
        /// measurement counted. A negative width never gets here: it is invalid
        /// and lays out nothing.
        private var layoutPathWidth: CGFloat {
            containerSize.width > 0 ? containerSize.width : Self.maxLayoutDimension
        }

        private func adoptExistingFillIfMatching() -> Bool {
            if let fill = adoptedFill, fillMatchesContainer(fill) {
                adopt(fill)
                return true
            }
            if let fill = measurementFill, fillMatchesContainer(fill) {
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
            // A fill that never soft-wrapped breaks no lines at any width that fits its
            // widest line (including trailing whitespace), and left/natural LTR x-origins
            // do not depend on the container width.
            return !fill.hasSoftWrap
                && usesFrameDerivedMeasurement
                && fill.unbrokenWidth <= layoutPathWidth
        }

        /// Takes a fill's lines and moves its origins into the current container,
        /// keeping the first line anchored to the top of `containerSize`.
        private func adopt(_ fill: FrameFill) {
            generation = Self.makeGeneration()
            adoptedFill = fill
            if fill.isComplete {
                // The lines are typeset; the previous string is no longer needed.
                typesettingSource = nil
            }
            lines = fill.lines
            lineMetrics = fill.lineMetrics

            let offsetY = anchorHeight - fill.pathSize.height
            if offsetY == 0 {
                lineOrigins = fill.lineOrigins
            } else {
                lineOrigins = fill.lineOrigins.map {
                    CGPoint(x: $0.x, y: $0.y + offsetY)
                }
            }
            lineBoxesAreOrdered = offsetY.isFinite && fill.lineBoxesAreOrdered
        }

        private func makeFrameFill(constraint: CGSize, clampsToMaxLayoutDimension: Bool) -> FrameFill {
            var pathSize = constraint
            if clampsToMaxLayoutDimension {
                pathSize.width = min(pathSize.width, Self.maxLayoutDimension)
                pathSize.height = min(pathSize.height, Self.maxLayoutDimension)
            }
            // Proposals that differ only above `maxLayoutDimension` — a label's
            // measurement and the layout pass that follows it — clamp to the same
            // path, and that path breaks the lines exactly as before.
            if let fill = adoptedFill, fill.pathSize == pathSize {
                return fill
            }
            if let fill = measurementFill, fill.pathSize == pathSize {
                return fill
            }
            if let fill = makeFillReusingSource(pathSize: pathSize) {
                return fill
            }
            if let fill = makeFillInPasses(pathSize: pathSize) {
                return fill
            }
            return Self.makeDirectFrameFill(
                framesetter: framesetter,
                attributedString: attributedString,
                pathSize: pathSize,
                usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
            )
        }

        private nonisolated static func makeDirectFrameFill(
            framesetter: CTFramesetter,
            attributedString: NSAttributedString,
            pathSize: CGSize,
            usesFrameDerivedMeasurement: Bool,
        ) -> FrameFill {
            let containerPath = CGPath(
                rect: CGRect(origin: .zero, size: pathSize),
                transform: nil,
            )
            let ctFrame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: 0, length: 0),
                containerPath,
                nil,
            )

            let frameLines = (CTFrameGetLines(ctFrame) as? [CTLine]) ?? []
            var origins = [CGPoint](repeating: .zero, count: frameLines.count)
            if !frameLines.isEmpty {
                CTFrameGetLineOrigins(ctFrame, CFRange(location: 0, length: 0), &origins)
            }
            var metrics = [LineMetrics]()
            metrics.reserveCapacity(frameLines.count)
            for index in 0 ..< frameLines.count {
                metrics.append(lineMetrics(
                    of: frameLines[index],
                    isLastLine: index == frameLines.count - 1,
                    usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
                ))
            }

            let visibleRange = CTFrameGetVisibleStringRange(ctFrame)
            let pass = makeTypesettingPass()
            return assembleFill(
                lines: frameLines,
                origins: origins,
                metrics: metrics,
                pathSize: pathSize,
                isComplete: visibleRange.location + visibleRange.length >= attributedString.length,
                text: attributedString.string as NSString,
                linePasses: [Int](repeating: pass, count: frameLines.count),
                passLengths: [pass: attributedString.length],
            )
        }

        private func lineMetrics(of line: CTLine, isLastLine: Bool) -> LineMetrics {
            Self.lineMetrics(
                of: line,
                isLastLine: isLastLine,
                usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
            )
        }

        private nonisolated static func lineMetrics(
            of line: CTLine,
            isLastLine: Bool,
            usesFrameDerivedMeasurement: Bool,
        ) -> LineMetrics {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            let trailingWhitespace = CGFloat(CTLineGetTrailingWhitespaceWidth(line))
            // A right-to-left line hangs its trailing whitespace to the left of
            // the origin; the typographic bounds report where it went. Text that
            // can contain such a line never uses frame-derived measurement.
            let minX = trailingWhitespace > 0 && !usesFrameDerivedMeasurement
                ? CTLineGetBoundsWithOptions(line, []).minX
                : 0
            return LineMetrics(
                ascent: ascent,
                descent: descent,
                leading: isLastLine ? 0 : leading,
                width: width,
                trailingWhitespaceWidth: trailingWhitespace,
                minX: minX,
            )
        }

        private func assembleFill(
            lines: [CTLine],
            origins: [CGPoint],
            metrics: [LineMetrics],
            pathSize: CGSize,
            isComplete: Bool,
            linePasses: [Int],
            passLengths: [Int: Int],
        ) -> FrameFill {
            Self.assembleFill(
                lines: lines,
                origins: origins,
                metrics: metrics,
                pathSize: pathSize,
                isComplete: isComplete,
                text: attributedString.string as NSString,
                linePasses: linePasses,
                passLengths: passLengths,
            )
        }

        private nonisolated static func assembleFill(
            lines: [CTLine],
            origins: [CGPoint],
            metrics: [LineMetrics],
            pathSize: CGSize,
            isComplete: Bool,
            text: NSString,
            linePasses: [Int],
            passLengths: [Int: Int],
        ) -> FrameFill {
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

            // CTFramesetterSuggestFrameSizeWithConstraints reports the exact used
            // width but rounds the height up to a whole point; mirror both so
            // callers observe identical sizes on either measurement path.
            let measuredSize: CGSize = lines.isEmpty
                ? .zero
                : CGSize(width: maxLineTrailingX, height: ceil(pathSize.height - minLineY))

            return FrameFill(
                lines: lines,
                lineOrigins: origins,
                lineMetrics: metrics,
                pathSize: pathSize,
                measuredSize: measuredSize,
                unbrokenWidth: maxLineEndX,
                isComplete: isComplete,
                hasSoftWrap: hasSoftWrap,
                lineBoxesAreOrdered: lineBoxesAreOrdered,
                linePasses: linePasses,
                passLengths: passLengths,
            )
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

        /// How much text the lines of a fill may keep alive, in multiples of the string's
        /// length. Every typesetting pass a fill's lines come from keeps its whole string
        /// alive; past this, the string is typeset again from scratch and lets go of them.
        /// Text typeset in passes may keep more; see `retainedTextAllowance`.
        private static let retainedTextLimit = 4

        /// Builds a fill from the lines the source laid out at `pathSize` before the first
        /// changed paragraph, typesetting only the rest. `nil` when the source cannot be
        /// reused, and the caller typesets the whole string.
        ///
        /// The lines are reused up to the paragraph before the changed one, the anchor. The
        /// anchor is typeset again with everything after it; see `typesetTail`. Text that
        /// is typeset in passes may move the anchor further back; see
        /// `anchorFoldingShortPasses`.
        ///
        /// - Important: Performance-sensitive. Runs for every measurement and layout of a
        ///   new string that has a source. Compares the strings up to the change, then
        ///   typesets from the anchor on.
        private func makeFillReusingSource(pathSize: CGSize) -> FrameFill? {
            guard let source = typesettingSource,
                  let previous = source.fills.first(where: { $0.pathSize == pathSize }),
                  source.usesFrameDerivedMeasurement == usesFrameDerivedMeasurement
            else { return nil }
            let text = attributedString.string as NSString
            let previousText = source.string.string as NSString
            let length = text.length
            guard length > 0, previousText.length > 0 else { return nil }
            // CoreText breaks the lines of a long string by another path, and not always
            // where it breaks a short one's, so lines typeset on one side of that length
            // are not the ones the whole string gets on the other.
            guard (previousText.length > Self.longStringLength) == (length > Self.longStringLength) else {
                return nil
            }

            // The first character whose text, attributes or attachment metrics changed.
            var firstChange = Self.commonPrefixLength(previousText, text)
            firstChange = Self.firstAttributeChange(source.string, attributedString, upTo: firstChange)
            firstChange = Self.firstMetricsChange(source.attachmentMetrics, attachmentMetrics, upTo: firstChange)
            guard let changedStart = Self.paragraphStart(in: text, containing: firstChange),
                  changedStart > 0
            else { return nil }
            var anchorStart = Self.paragraphStart(in: text, endingAt: changedStart)
            guard anchorStart > 0 else { return nil }

            let previousLines = previous.lines
            var reusedCount = Self.firstLineIndex(endingAfter: anchorStart, in: previousLines)
            guard reusedCount > 0,
                  reusedCount < previousLines.count,
                  CTLineGetStringRange(previousLines[reusedCount]).location == anchorStart
            else { return nil }
            if typesetsInPasses {
                (reusedCount, anchorStart) = anchorFoldingShortPasses(
                    in: previous,
                    reusedCount: reusedCount,
                    anchorStart: anchorStart,
                    length: length,
                )
            }

            let pass = Self.makeTypesettingPass()
            var passLengths = [pass: length]
            for index in 0 ..< reusedCount {
                let reusedPass = previous.linePasses[index]
                if passLengths[reusedPass] == nil {
                    passLengths[reusedPass] = previous.passLengths[reusedPass] ?? 0
                }
            }
            guard passLengths.values.reduce(0, +) <= retainedTextAllowance, let tail = typesetTail(
                from: anchorStart,
                to: length,
                anchorLine: previousLines[reusedCount],
                anchorOrigin: previous.lineOrigins[reusedCount],
                pathSize: pathSize,
            ) else { return nil }

            reusedLineCount = reusedCount
            var linePasses = Array(previous.linePasses[0 ..< reusedCount])
            linePasses.append(contentsOf: repeatElement(pass, count: tail.lines.count))
            return assembleFill(
                lines: previousLines[0 ..< reusedCount] + tail.lines,
                origins: previous.lineOrigins[0 ..< reusedCount] + tail.origins,
                metrics: previous.lineMetrics[0 ..< reusedCount] + tail.metrics,
                pathSize: pathSize,
                isComplete: tail.isComplete,
                linePasses: linePasses,
                passLengths: passLengths,
            )
        }

        /// Typesets `anchorStart ..< end`, to follow the lines an earlier pass laid out
        /// before the anchor. `anchorStart` begins a paragraph that pass also typeset, and
        /// `anchorLine` and `anchorOrigin` are its first line there. `nil` when the anchor
        /// does not come out as it did then, or when a line falls off the path.
        ///
        /// The pass typesets a string whose text before the anchor is spaces: the string
        /// keeps every offset, so the new lines index the layout's own string, while
        /// CoreText does no work for the text it leaves out. The anchor's first line
        /// matches the earlier one and places the new lines, and CoreText spaces every
        /// line from the one before it, so the lines are the ones typesetting the whole
        /// string gives.
        private func typesetTail(
            from anchorStart: Int,
            to end: Int,
            anchorLine: CTLine,
            anchorOrigin: CGPoint,
            pathSize: CGSize,
            keepsFramesetter: Bool = false,
        ) -> TailPass? {
            Self.typesetTail(
                from: anchorStart,
                to: end,
                anchorLine: anchorLine,
                anchorOrigin: anchorOrigin,
                pathSize: pathSize,
                attributedString: attributedString,
                typesetString: typesetString,
                usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
                passFramesetters: &passFramesetters,
                keepsFramesetter: keepsFramesetter,
            )
        }

        private nonisolated static func typesetTail(
            from anchorStart: Int,
            to end: Int,
            anchorLine: CTLine,
            anchorOrigin: CGPoint,
            pathSize: CGSize,
            attributedString: NSAttributedString,
            typesetString: NSAttributedString,
            usesFrameDerivedMeasurement: Bool,
            passFramesetters: inout [NSRange: CTFramesetter],
            keepsFramesetter: Bool,
        ) -> TailPass? {
            let tailRange = NSRange(location: anchorStart, length: end - anchorStart)
            let frame = CTFramesetterCreateFrame(
                tailFramesetter(
                    for: tailRange,
                    attributedString: attributedString,
                    typesetString: typesetString,
                    passFramesetters: &passFramesetters,
                    keepsFramesetter: keepsFramesetter,
                ),
                CFRange(location: tailRange.location, length: tailRange.length),
                CGPath(rect: CGRect(origin: .zero, size: pathSize), transform: nil),
                nil,
            )
            let tailLines = (CTFrameGetLines(frame) as? [CTLine]) ?? []
            guard let firstTailLine = tailLines.first else { return nil }
            var tailOrigins = [CGPoint](repeating: .zero, count: tailLines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &tailOrigins)
            guard NSEqualRanges(
                      NSRange(CTLineGetStringRange(firstTailLine)),
                      NSRange(CTLineGetStringRange(anchorLine)),
                  ),
                  tailOrigins[0].x == anchorOrigin.x
            else { return nil }

            var origins = [CGPoint]()
            var metrics = [LineMetrics]()
            origins.reserveCapacity(tailLines.count)
            metrics.reserveCapacity(tailLines.count)
            let shift = anchorOrigin.y - tailOrigins[0].y
            for index in 0 ..< tailLines.count {
                let metric = lineMetrics(
                    of: tailLines[index],
                    isLastLine: index == tailLines.count - 1,
                    usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
                )
                let origin = CGPoint(x: tailOrigins[index].x, y: tailOrigins[index].y + shift)
                // The whole string's frame would have dropped this line off the end of the
                // path; let typesetting it decide where the text stops.
                guard origin.y - metric.descent >= 0 else { return nil }
                origins.append(origin)
                metrics.append(metric)
            }
            let visibleRange = CTFrameGetVisibleStringRange(frame)
            return TailPass(
                lines: tailLines,
                origins: origins,
                metrics: metrics,
                isComplete: visibleRange.location + visibleRange.length >= end,
            )
        }

        /// The framesetter of the pass that lays out `tailRange`: one over a string
        /// whose text before the range is spaces. A pass of a whole typeset keeps its
        /// framesetter for the next width; a streamed edit's is used once.
        private nonisolated static func tailFramesetter(
            for tailRange: NSRange,
            attributedString: NSAttributedString,
            typesetString: NSAttributedString,
            passFramesetters: inout [NSRange: CTFramesetter],
            keepsFramesetter: Bool,
        ) -> CTFramesetter {
            if let kept = passFramesetters[tailRange] {
                return kept
            }
            let text = attributedString.string as NSString
            // The anchor keeps the separator before it, so it starts a paragraph of its own.
            let placeholder = String(repeating: " ", count: tailRange.location - 1)
                + text.substring(with: NSRange(location: tailRange.location - 1, length: 1))
            let tailString = NSMutableAttributedString(string: placeholder)
            tailString.append(typesetString.attributedSubstring(from: tailRange))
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

        /// The policy this layout typesets by. Tests lower it to typeset short strings in
        /// many passes; set it before the layout is first measured or laid out.
        var passPolicy = PassPolicy()

        /// How many typesetting passes the current lines come from, for tests.
        var typesettingPassCount: Int {
            Set(adoptedFill?.linePasses ?? []).count
        }

        private var _runDelegateLocations: [Int]?

        /// Where the run delegates of `typesetString` start, in ascending order.
        private var runDelegateLocations: [Int] {
            if let cached = _runDelegateLocations {
                return cached
            }
            let locations = Self.computeRunDelegateLocations(in: typesetString)
            _runDelegateLocations = locations
            return locations
        }

        private nonisolated static func computeRunDelegateLocations(in string: NSAttributedString) -> [Int] {
            var locations = [Int]()
            guard string.length > 0 else { return locations }
            string.enumerateAttribute(
                runDelegateKey,
                in: NSRange(location: 0, length: string.length),
                options: [.longestEffectiveRangeNotRequired],
            ) { value, range, _ in
                if value != nil {
                    locations.append(range.location)
                }
            }
            return locations
        }

        private nonisolated static let runDelegateKey = NSAttributedString.Key(kCTRunDelegateAttributeName as String)

        /// Whether one typesetter over the whole string would spend well over a pass's
        /// worth of work on its run delegates. Only a string CoreText typesets as a long
        /// one is typeset in passes; see `longStringLength`.
        private var typesetsInPasses: Bool {
            let length = attributedString.length
            guard length > Self.longStringLength else { return false }
            let delegates = runDelegateLocations.count
            return delegates > 1
                && delegates * length >= 2 * passPolicy.workPerPass
        }

        /// The longest string, in UTF-16 units, CoreText typesets the way it does a
        /// short one. Past it a typesetter breaks lines by another path, the one that
        /// is slow with run delegates, and that path does not always break a line where
        /// the short one does: the same paragraph can take another line once its string
        /// grows past this length. A pass must break lines as one typesetter over the
        /// whole string would, so each pass typesets a string at least this long.
        private nonisolated static let longStringLength = 10240

        /// Appends a paragraph of spaces after `string` if CoreText would otherwise
        /// typeset it as a short string. The paragraph lies outside the range any pass
        /// lays out. Only for a pass over part of a long string: a short string's lines
        /// must stay the ones its own typesetter breaks.
        private nonisolated static func padToLongString(_ string: NSMutableAttributedString) {
            // Well clear of the threshold, in case it is not the same everywhere.
            let padding = 2 * longStringLength - string.length
            guard padding > 0 else { return }
            string.append(NSAttributedString(string: "\n" + String(repeating: " ", count: padding)))
        }

        /// The work a pass over this string takes on: the policy's, or more once the
        /// string would otherwise need more passes than the policy allows.
        private var workPerPass: Int {
            Self.workPerPass(
                length: attributedString.length,
                delegateCount: runDelegateLocations.count,
                policy: passPolicy,
            )
        }

        private nonisolated static func workPerPass(
            length: Int,
            delegateCount: Int,
            policy: PassPolicy,
        ) -> Int {
            let passes = max(1, policy.maximumPasses)
            // Equal passes each hold the delegates and the length of the whole over
            // their number, so their work is the whole's over its square.
            let whole = Double(delegateCount) * Double(length)
            return max(policy.workPerPass, Int((whole / Double(passes * passes)).rounded(.up)))
        }

        /// The number of run delegates in `range`.
        private func runDelegateCount(in range: Range<Int>) -> Int {
            let locations = runDelegateLocations
            let lower = Self.partitionPoint(locations.count) { locations[$0] >= range.lowerBound }
            let upper = Self.partitionPoint(locations.count) { locations[$0] >= range.upperBound }
            return upper - lower
        }

        /// Whether `range` holds as much work as a pass takes on, so the pass that
        /// typeset it is left as it is.
        private func isWholePass(_ range: Range<Int>) -> Bool {
            runDelegateCount(in: range) * range.count >= workPerPass
        }

        /// Where the pass that starts at `start`, a paragraph start, ends: the paragraph
        /// break after the run delegate that fills its work, or the end of the string.
        private nonisolated static func passEnd(
            from start: Int,
            in text: NSString,
            locations: [Int],
            work: Int,
            minimumPassLength: Int,
        ) -> Int {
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

        /// Typesets the whole string in passes; see `PassPolicy`. `nil` for text one pass
        /// typesets as well, and when a pass does not line up with the one before it:
        /// the caller then typesets the string in one frame.
        ///
        /// Every pass after the first starts at the last paragraph of the pass before it,
        /// its anchor, and replaces that paragraph's lines: the last paragraph of a
        /// string is the only one whose last line CoreText and `lineMetrics` treat
        /// differently, so no line of a finished fill comes from the end of a pass
        /// except the last line of all.
        ///
        /// - Important: Performance-sensitive. This is the full typeset of a long
        ///   document with attachments: each pass costs its own text, plus a string of
        ///   spaces as long as the text before it.
        private func makeFillInPasses(pathSize: CGSize) -> FrameFill? {
            guard typesetsInPasses else { return nil }
            return Self.makeFillInPasses(
                pathSize: pathSize,
                attributedString: attributedString,
                typesetString: typesetString,
                runDelegateLocations: runDelegateLocations,
                passPolicy: passPolicy,
                usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
                passFramesetters: &passFramesetters,
            )
        }

        private nonisolated static func makeFillInPasses(
            pathSize: CGSize,
            attributedString: NSAttributedString,
            typesetString: NSAttributedString,
            runDelegateLocations: [Int],
            passPolicy: PassPolicy,
            usesFrameDerivedMeasurement: Bool,
            passFramesetters: inout [NSRange: CTFramesetter],
        ) -> FrameFill? {
            let text = attributedString.string as NSString
            let length = text.length
            let work = workPerPass(
                length: length,
                delegateCount: runDelegateLocations.count,
                policy: passPolicy,
            )
            var end = passEnd(
                from: 0,
                in: text,
                locations: runDelegateLocations,
                work: work,
                minimumPassLength: passPolicy.minimumPassLength,
            )
            // The first pass needs a paragraph before its last one for the next to anchor on.
            if end < length, paragraphStart(in: text, endingAt: end) == 0 {
                end = paragraphEnd(in: text, after: end)
            }
            guard end < length else { return nil }

            let headRange = NSRange(location: 0, length: end)
            let headFramesetter: CTFramesetter
            if let kept = passFramesetters[headRange] {
                headFramesetter = kept
            } else {
                let head = NSMutableAttributedString(attributedString: typesetString.attributedSubstring(from: headRange))
                padToLongString(head)
                headFramesetter = CTFramesetterCreateWithAttributedString(head)
                passFramesetters[headRange] = headFramesetter
            }
            let frame = CTFramesetterCreateFrame(
                headFramesetter,
                CFRange(location: 0, length: end),
                CGPath(rect: CGRect(origin: .zero, size: pathSize), transform: nil),
                nil,
            )
            var lines = (CTFrameGetLines(frame) as? [CTLine]) ?? []
            let visibleRange = CTFrameGetVisibleStringRange(frame)
            guard !lines.isEmpty, visibleRange.location + visibleRange.length >= end else { return nil }
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            var metrics = [LineMetrics]()
            metrics.reserveCapacity(lines.count)
            for index in 0 ..< lines.count {
                metrics.append(lineMetrics(
                    of: lines[index],
                    isLastLine: index == lines.count - 1,
                    usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
                ))
            }
            var pass = makeTypesettingPass()
            var linePasses = [Int](repeating: pass, count: lines.count)
            var passLengths = [pass: end]
            var isComplete = true

            while end < length {
                let anchorStart = paragraphStart(in: text, endingAt: end)
                guard anchorStart > 0 else { return nil }
                let kept = firstLineIndex(endingAfter: anchorStart, in: lines)
                guard kept > 0,
                      kept < lines.count,
                      CTLineGetStringRange(lines[kept]).location == anchorStart
                else { return nil }
                let nextEnd = passEnd(
                    from: end,
                    in: text,
                    locations: runDelegateLocations,
                    work: work,
                    minimumPassLength: passPolicy.minimumPassLength,
                )
                guard let tail = typesetTail(
                          from: anchorStart,
                          to: nextEnd,
                          anchorLine: lines[kept],
                          anchorOrigin: origins[kept],
                          pathSize: pathSize,
                          attributedString: attributedString,
                          typesetString: typesetString,
                          usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
                          passFramesetters: &passFramesetters,
                          keepsFramesetter: true,
                      ),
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
            return assembleFill(
                lines: lines,
                origins: origins,
                metrics: metrics,
                pathSize: pathSize,
                isComplete: isComplete,
                text: text,
                linePasses: linePasses,
                passLengths: passLengths,
            )
        }

        /// Moves a streamed edit's anchor back over the passes that typeset little, so
        /// the lines of a growing string come from a few passes instead of one for every
        /// edit. Returns the new count of reused lines and the anchor they end at.
        ///
        /// Every edit typesets from the paragraph before its change, and the lines it
        /// leaves keep that pass's whole string alive. An answer streamed in a thousand
        /// updates would hold a thousand strings, and the retained text limit would
        /// answer by typesetting everything again every few updates, which for text
        /// typeset in passes is the cost passes exist to avoid. So a pass is folded into
        /// the new one while it typeset less than twice what the new one will, until it
        /// holds a pass's work (`PassPolicy`). Passes then grow the way a binary counter
        /// does: each character is typeset a handful of times, and the fill ends up with
        /// about the passes typesetting the string whole would have given it.
        private func anchorFoldingShortPasses(
            in previous: FrameFill,
            reusedCount: Int,
            anchorStart: Int,
            length: Int,
        ) -> (reusedCount: Int, anchorStart: Int) {
            let passes = previous.linePasses
            guard passes.count == previous.lines.count else { return (reusedCount, anchorStart) }
            var count = reusedCount
            var start = anchorStart
            while count > 0 {
                // Passes are numbered in order and their lines stay together, so the
                // last reused pass begins at the first line carrying its number.
                let pass = passes[count - 1]
                let first = Self.partitionPoint(count) { passes[$0] >= pass }
                // The pass that begins the string has no line before it to anchor on.
                guard first > 0 else { break }
                let passStart = CTLineGetStringRange(previous.lines[first]).location
                guard passStart > 0,
                      start - passStart < 2 * (length - start),
                      !isWholePass(passStart ..< start)
                else { break }
                count = first
                start = passStart
            }
            return (count, start)
        }

        /// How much text the lines of a fill may keep alive, in UTF-16 units; see
        /// `retainedTextLimit`. Text typeset in passes keeps a string for every pass, each
        /// no longer than the whole: the allowance covers the passes a whole typeset
        /// may take, and as many again for the ones a stream left behind while the
        /// string was shorter and its passes smaller.
        private var retainedTextAllowance: Int {
            let length = attributedString.length
            guard typesetsInPasses else { return Self.retainedTextLimit * length }
            return (Self.retainedTextLimit + 2 * max(1, passPolicy.maximumPasses)) * length
        }

        /// The start of the paragraph that ends at `end`, the offset after a paragraph
        /// separator.
        private nonisolated static func paragraphStart(in text: NSString, endingAt end: Int) -> Int {
            // The separator may be a carriage return and a line feed together.
            var separator = end - 1
            if end >= 2, text.character(at: end - 1) == 0x0A, text.character(at: end - 2) == 0x0D {
                separator = end - 2
            }
            guard separator > 0 else { return 0 }
            return paragraphStart(in: text, containing: separator) ?? 0
        }

        /// The end of the paragraph that holds the character at `offset`: the offset
        /// after its separator, or the length of the text.
        private nonisolated static func paragraphEnd(in text: NSString, after offset: Int) -> Int {
            let length = text.length
            var index = max(0, offset)
            while index < length {
                switch text.character(at: index) {
                case 0x0D:
                    if index + 1 < length, text.character(at: index + 1) == 0x0A {
                        return index + 2
                    }
                    return index + 1
                case 0x0A, 0x85, 0x2029:
                    return index + 1
                default:
                    index += 1
                }
            }
            return length
        }

        /// The start of the paragraph that holds the character at `offset`, or of the
        /// paragraph `offset` ends. `nil` when `offset` falls between a carriage return
        /// and the line feed after it, which together end one paragraph.
        private nonisolated static func paragraphStart(in text: NSString, containing offset: Int) -> Int? {
            let length = text.length
            if offset > 0, offset < length, text.character(at: offset - 1) == 0x0D, text.character(at: offset) == 0x0A {
                return nil
            }
            var index = min(offset, length) - 1
            while index >= 0 {
                switch text.character(at: index) {
                case 0x0A, 0x0D, 0x85, 0x2029:
                    if index + 1 < length, text.character(at: index) == 0x0D, text.character(at: index + 1) == 0x0A {
                        return index + 2
                    }
                    return index + 1
                default:
                    index -= 1
                }
            }
            return 0
        }

        /// The location of the first attachment, before `limit`, whose metrics differ
        /// between the two lists, or `limit`.
        private static func firstMetricsChange(
            _ lhs: [AttachmentMetrics],
            _ rhs: [AttachmentMetrics],
            upTo limit: Int,
        ) -> Int {
            for (left, right) in zip(lhs, rhs) {
                let location = min(left.location, right.location)
                guard location < limit else { return limit }
                if left != right {
                    return location
                }
            }
            // One list ends first: the next attachment of the other is new.
            let next = lhs.count > rhs.count ? lhs[rhs.count] : rhs.count > lhs.count ? rhs[lhs.count] : nil
            return min(next?.location ?? limit, limit)
        }

        /// The start of the first attribute run, before `limit`, whose attributes differ
        /// between the two strings, or `limit`.
        ///
        /// - Important: Performance-sensitive. A host that builds each string from the
        ///   pieces of the last one hands over the same attribute dictionaries, which
        ///   compare by identity; others compare by value.
        private static func firstAttributeChange(_ lhs: NSAttributedString, _ rhs: NSAttributedString, upTo limit: Int) -> Int {
            let limit = min(limit, lhs.length, rhs.length)
            var location = 0
            while location < limit {
                var lhsRange = NSRange()
                var rhsRange = NSRange()
                let lhsAttributes = lhs.attributes(at: location, effectiveRange: &lhsRange) as NSDictionary
                let rhsAttributes = rhs.attributes(at: location, effectiveRange: &rhsRange) as NSDictionary
                guard lhsAttributes === rhsAttributes || lhsAttributes.isEqual(rhsAttributes) else { return location }
                // A run that ends sooner in one string leaves different attributes after it.
                location = min(NSMaxRange(lhsRange), NSMaxRange(rhsRange))
            }
            return limit
        }

        /// The number of leading UTF-16 code units the two strings share.
        private static func commonPrefixLength(_ lhs: NSString, _ rhs: NSString) -> Int {
            let limit = min(lhs.length, rhs.length)
            guard limit > 0 else { return 0 }
            if let left = CFStringGetCharactersPtr(lhs as CFString),
               let right = CFStringGetCharactersPtr(rhs as CFString)
            {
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

            // Frame-derived measurement reads the used width from line origins,
            // which only matches the framesetter's suggestion when x-origins do
            // not scale with the layout path width. Centered, right-aligned,
            // justified, or right-to-left content keeps the suggestion pass. A
            // negative tail indent narrows every line without showing up in its
            // origin or width, so the frame would under-report the width the text
            // needs to stay on one line.
            let hasUnsafeParagraphStyle = containsAttribute(.paragraphStyle, in: string) { value in
                guard let style = value as? NSParagraphStyle else { return false }
                let alignmentIsSafe = style.alignment == .left || style.alignment == .natural
                return !alignmentIsSafe
                    || style.baseWritingDirection == .rightToLeft
                    || style.tailIndent < 0
            }
            guard !hasUnsafeParagraphStyle else { return false }

            return !containsRightToLeftContent(in: string)
        }

        private nonisolated static func containsRightToLeftContent(in string: NSAttributedString) -> Bool {
            let nsString = string.string as NSString
            let length = nsString.length
            guard length > 0 else { return false }
            let cfString = nsString as CFString
            // Pure ASCII text can never contain scalars at or above U+0590.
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
                    // Overlap by 1 when a chunk ends on a high surrogate so surrogate pairs
                    // straddling a chunk boundary are still inspected intact.
                    let count = min(chunkLength, length - start)
                    nsString.getCharacters(buffer.baseAddress!, range: NSRange(location: start, length: count))
                    if bufferContainsRightToLeft(buffer.baseAddress!, count: count) {
                        return true
                    }
                    if start + count < length, isRTLHighSurrogate(buffer[count - 1]) {
                        start += count - 1
                    } else {
                        start += count
                    }
                }
                return false
            }
        }

        @inline(__always)
        private nonisolated static func isRTLHighSurrogate(_ unit: unichar) -> Bool {
            // High surrogates for U+10800...U+10FFF (0xD802, 0xD803) and
            // U+1E800...U+1EFFF (0xD83A, 0xD83B).
            unit == 0xD802 || unit == 0xD803 || unit == 0xD83A || unit == 0xD83B
        }

        private nonisolated static func bufferContainsRightToLeft(
            _ buffer: UnsafePointer<unichar>,
            count: Int,
        ) -> Bool {
            for index in 0 ..< count {
                let unit = buffer[index]
                if unit < 0x0590 {
                    continue
                }
                if unit <= 0x08FF {
                    // Hebrew, Arabic, Syriac, and neighbours
                    return true
                }
                if unit >= 0x200F, unit <= 0x2067 {
                    if unit == 0x200F || unit == 0x202B || unit == 0x202E || unit == 0x2067 {
                        return true
                    }
                    continue
                }
                if unit < 0xD800 {
                    // Common CJK, Hangul, Latin extended, symbols — fast exit
                    continue
                }
                if isRTLHighSurrogate(unit),
                   index + 1 < count,
                   (buffer[index + 1] & 0xFC00) == 0xDC00
                {
                    return true
                }
                if (unit >= 0xFB1D && unit <= 0xFDFF) || (unit >= 0xFE70 && unit <= 0xFEFF) {
                    return true
                }
            }
            return false
        }

        private func lineIndices(intersecting visibleRect: CGRect?) -> Range<Int> {
            guard let lines, !lines.isEmpty else { return 0 ..< 0 }
            guard let visibleRect, !visibleRect.isNull else { return 0 ..< lines.count }

            // Line origins live in CoreText's bottom-left space; the visible rect
            // is top-left based against the same containerSize used by draw(in:).
            let layoutRect = layoutRect(fromViewRect: visibleRect)
            let hits = lineIndices(intersectingLayoutRect: layoutRect)
            guard !hits.isEmpty else { return 0 ..< 0 }

            // Glyph ink can slightly overshoot typographic bounds; include one
            // extra line on each side so partial redraws never clip an overhang.
            return max(0, hits.lowerBound - 1) ..< min(lines.count, hits.upperBound + 1)
        }

        /// The lines whose boxes reach into `rect`'s vertical extent, in layout
        /// space, stopping at the first line wholly below it.
        func lineIndices(intersectingLayoutRect rect: CGRect) -> Range<Int> {
            guard let lineCount = lines?.count, lineBoxesAreOrdered, !rect.minY.isNaN, !rect.maxY.isNaN else {
                return linearLineIndices(intersectingLayoutRect: rect)
            }
            // Boxes descend, so the lines above `rect` and those below it each
            // form one run, found by bisection.
            let firstBelow = Self.partitionPoint(lineCount) { lineBox(at: $0).maxY < rect.minY }
            let first = Self.partitionPoint(lineCount) { lineBox(at: $0).minY <= rect.maxY }
            return first < firstBelow ? first ..< firstBelow : 0 ..< 0
        }

        /// The reference scan `lineIndices(intersectingLayoutRect:)` must agree
        /// with, and its path for boxes out of order.
        func linearLineIndices(intersectingLayoutRect rect: CGRect) -> Range<Int> {
            guard let lineCount = lines?.count else { return 0 ..< 0 }
            var first = lineCount
            var lastExclusive = 0
            for index in 0 ..< lineCount {
                let lineBox = lineBox(at: index)
                if lineBox.minY > rect.maxY {
                    continue
                }
                // Lines only descend from here on, so the remainder is offscreen.
                if lineBox.maxY < rect.minY {
                    break
                }
                if index < first {
                    first = index
                }
                lastExclusive = index + 1
            }
            return first < lastExclusive ? first ..< lastExclusive : 0 ..< 0
        }

        /// The box of line `index` in layout space, leading included: the box
        /// hit testing and draw culling share.
        func lineBox(at index: Int) -> CGRect {
            lineMetrics![index].rect(at: lineOrigins![index])
        }

        /// The first index in `0 ..< count` where `predicate` holds, or `count`.
        /// `predicate` must hold for every index after one where it holds.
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
            var kinds: [TextLabel.HighlightRegion.Kind] = []
            var attrsList: [[NSAttributedString.Key: Any]] = []
            var ranges: [NSRange] = []
            var rectLists: [[CGRect]] = []

            func appendRegion(
                kind: TextLabel.HighlightRegion.Kind,
                glyphRun: CTRun,
                bridgedAttributes: inout [NSAttributedString.Key: Any]?,
                stringRange: NSRange,
                rect: CGRect,
            ) {
                let key = RegionKey(kind: kind, location: stringRange.location)
                if let existingIndex = indexByKey[key] {
                    rectLists[existingIndex].append(rect)
                } else {
                    let attributes = bridgedAttributes ?? {
                        let bridged = CTRunGetAttributes(glyphRun) as? [NSAttributedString.Key: Any] ?? [:]
                        bridgedAttributes = bridged
                        return bridged
                    }()
                    indexByKey[key] = kinds.count
                    kinds.append(kind)
                    attrsList.append(attributes)
                    ranges.append(stringRange)
                    rectLists.append([rect])
                }
            }

            for lineIndex in 0 ..< lines.count {
                let line = lines[lineIndex]
                let glyphRuns = CTLineGetGlyphRuns(line)
                let runCount = CFArrayGetCount(glyphRuns)
                var cachedLineBox: CGRect?
                let lineOrigin = lineOrigins[lineIndex]

                for runIndex in 0 ..< runCount {
                    let glyphRun = unsafeBitCast(CFArrayGetValueAtIndex(glyphRuns, runIndex), to: CTRun.self)
                    let hasLink = runAttributeValue(glyphRun, linkRunKey) != nil
                    let hasAttachment = hasAttachmentAttribute
                        && runAttributeValue(glyphRun, attachmentRunKey) != nil
                    guard hasLink || hasAttachment else { continue }

                    let lineBox = cachedLineBox ?? {
                        let box = lineMetrics[lineIndex].clippedRect(at: lineOrigin, containerWidth: containerWidth)
                        cachedLineBox = box
                        return box
                    }()
                    let stringRange = NSRange(CTRunGetStringRange(glyphRun))
                    let runBounds = runBoundingRect(glyphRun, lineOrigin: lineOrigin).clippedHorizontally(to: lineBox)
                    var bridgedAttributes: [NSAttributedString.Key: Any]?

                    if hasLink {
                        let effectiveRange = resolvedEffectiveRange(
                            for: .link,
                            in: attributedString,
                            at: stringRange.location,
                            fullRange: rangeOfAllText,
                            cached: &lastLinkRange,
                        )
                        appendRegion(
                            kind: .link,
                            glyphRun: glyphRun,
                            bridgedAttributes: &bridgedAttributes,
                            stringRange: effectiveRange,
                            rect: runBounds,
                        )
                    }
                    if hasAttachment {
                        let effectiveRange = resolvedEffectiveRange(
                            for: .litextAttachment,
                            in: attributedString,
                            at: stringRange.location,
                            fullRange: rangeOfAllText,
                            cached: &lastAttachmentRange,
                        )
                        appendRegion(
                            kind: .attachment,
                            glyphRun: glyphRun,
                            bridgedAttributes: &bridgedAttributes,
                            stringRange: effectiveRange,
                            rect: runBounds,
                        )
                    }
                }
            }

            var result = [HighlightRegionTemplate]()
            result.reserveCapacity(kinds.count)
            for idx in 0 ..< kinds.count {
                result.append(HighlightRegionTemplate(
                    kind: kinds[idx],
                    attributes: attrsList[idx],
                    stringRange: ranges[idx],
                    rects: rectLists[idx],
                ))
            }
            return result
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
            _ = attributedString.attribute(
                key,
                at: location,
                longestEffectiveRange: &effectiveRange,
                in: fullRange,
            )
            cached = effectiveRange
            return effectiveRange
        }

        @inline(__always)
        private nonisolated static func runAttributeValue(_ run: CTRun, _ key: CFString) -> AnyObject? {
            let attributes = CTRunGetAttributes(run)
            guard let value = CFDictionaryGetValue(
                attributes,
                Unmanaged.passUnretained(key).toOpaque(),
            ) else { return nil }
            return Unmanaged<AnyObject>.fromOpaque(value).takeUnretainedValue()
        }

        private var fullRange: NSRange {
            NSRange(location: 0, length: attributedString.length)
        }

        /// Whether any value of `key` in `string` satisfies `predicate`.
        ///
        /// Enumerating one key at a time keeps CoreText's attribute dictionaries out
        /// of Swift; `enumerateAttributes` would bridge every run's full dictionary.
        fileprivate nonisolated static func containsAttribute(
            _ key: NSAttributedString.Key,
            in string: NSAttributedString,
            where predicate: (Any) -> Bool,
        ) -> Bool {
            guard string.length > 0 else { return false }

            var found = false
            string.enumerateAttribute(
                key,
                in: NSRange(location: 0, length: string.length),
                options: [],
            ) { value, _, stop in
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

        /// The run's typographic box in layout space: its advance width by its
        /// ascent and descent. Ink bounds would skip spaces, trim side bearings and
        /// vary in height from word to word; typographic bounds keep link regions
        /// uniform and give attachments exactly their run delegate's metrics.
        private nonisolated static func runBoundingRect(_ glyphRun: CTRun, lineOrigin: CGPoint) -> CGRect {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let allGlyphs = CFRange(location: 0, length: 0)
            let width = CGFloat(CTRunGetTypographicBounds(glyphRun, allGlyphs, &ascent, &descent, nil))

            // Glyphs in a right-to-left run need not be stored left to right, so the
            // run's left edge is the smallest glyph position, not the first one.
            let glyphCount = CTRunGetGlyphCount(glyphRun)
            var minX: CGFloat = 0
            if glyphCount > 0 {
                if let positions = CTRunGetPositionsPtr(glyphRun) {
                    var minimum = positions[0].x
                    for index in 1 ..< glyphCount where positions[index].x < minimum {
                        minimum = positions[index].x
                    }
                    minX = minimum
                } else {
                    minX = withUnsafeTemporaryAllocation(of: CGPoint.self, capacity: glyphCount) { buffer in
                        CTRunGetPositions(glyphRun, allGlyphs, buffer.baseAddress!)
                        var minimum = buffer[0].x
                        for index in 1 ..< glyphCount where buffer[index].x < minimum {
                            minimum = buffer[index].x
                        }
                        return minimum
                    }
                }
            }

            return CGRect(
                x: lineOrigin.x + minX,
                y: lineOrigin.y - descent,
                width: width,
                height: ascent + descent,
            )
        }

        // MARK: - Coordinate Conversion

        // Layout geometry uses CoreText's lower-left origin; views, visible rects and
        // attachment frames use a top-left origin. Both flip against
        // `anchorHeight`, the same height `draw(in:)` flips the context by and
        // lines are anchored to, so this is the only place the flip is written down.

        /// The container height the first line is anchored below: `containerSize.height`
        /// for every height a layout can fill. An infinite height would make every line
        /// origin infinite, and `.greatestFiniteMagnitude` would round them all to the
        /// same value, so heights beyond `maxLayoutHeight` in either direction are clamped
        /// to it, and a NaN height anchors the text to a zero-height container. The text
        /// still starts at the top, so view-space geometry is unaffected.
        private var anchorHeight: CGFloat {
            let height = containerSize.height
            guard !height.isNaN else { return 0 }
            return min(max(height, -Self.maxLayoutHeight), Self.maxLayoutHeight)
        }

        /// Converts a rect from layout space to top-left view space.
        ///
        /// Layout space is the lower-left-origin space of `rects(for:)`,
        /// `layoutRuns(matching:)` and `HighlightRegion.rects`. The flip uses
        /// the container's height, so it matches what `draw(in:)` paints.
        public func viewRect(fromLayoutRect rect: CGRect) -> CGRect {
            var result = rect
            result.origin.y = anchorHeight - rect.origin.y - rect.size.height
            return result
        }

        /// Converts a rect from top-left view space to layout space.
        public func layoutRect(fromViewRect rect: CGRect) -> CGRect {
            CGRect(
                x: rect.minX,
                y: anchorHeight - rect.maxY,
                width: rect.width,
                height: rect.height,
            )
        }

        /// Converts a point from top-left view space to layout space.
        public func layoutPoint(fromViewPoint point: CGPoint) -> CGPoint {
            CGPoint(x: point.x, y: anchorHeight - point.y)
        }

        // MARK: - Text Index Helpers

        /// The caret index nearest to `point` (in layout space) on the line that
        /// contains it, or the end of the text when `point` lies below the last
        /// line; `nil` above or between lines.
        ///
        /// A caret index rounds to the nearer edge of a glyph. Use
        /// `characterIndex(at:)` for the character under the point. The line is
        /// found by binary search, then the caret within it.
        open func textIndex(at point: CGPoint) -> Int? {
            guard let lines, let lineOrigins else { return nil }

            if let hit = findLineContainingPoint(point) {
                return caretIndex(at: point, in: hit)
            }

            guard !lines.isEmpty, point.y < lineOrigins[lines.count - 1].y else { return nil }
            let range = CTLineGetStringRange(lines[lines.count - 1])
            return range.location + range.length
        }

        /// The caret index nearest to `point` (in layout space), on the line
        /// containing it or else on the nearest line. `nil` only when there is no
        /// text. Selection drags use it, once per move. The line is found by binary
        /// search, then the caret within it.
        open func nearestTextIndex(at point: CGPoint) -> Int? {
            guard let hit = findLineContainingPoint(point) ?? nearestLine(to: point) else { return nil }
            return caretIndex(at: point, in: hit)
        }

        /// The index of the character under `point` on the nearest line, for word
        /// and line selection.
        ///
        /// `nearestTextIndex(at:)` returns a caret index, which rounds to the
        /// nearer edge of a glyph: the right half of a letter yields the next
        /// character. This one returns the character whose selection rect contains
        /// the point, in either direction: between caret offsets on a line that
        /// `rects(for:)` measures that way, otherwise the start of the cluster whose
        /// glyph contains the point. Away from every character it falls back to the
        /// caret index, kept on the hit line's last character.
        ///
        /// `point` is in layout space; convert a view point with
        /// `layoutPoint(fromViewPoint:)`. Returns `nil` only when there is no text.
        ///
        /// - Important: Performance-sensitive. The line is found by binary search,
        ///   but measuring within it walks its characters, so the cost grows with
        ///   the length of the line hit: keep it off per-frame paths for text with
        ///   very long lines.
        open func characterIndex(at point: CGPoint) -> Int? {
            guard let hit = findLineContainingPoint(point) ?? nearestLine(to: point) else { return nil }
            let lineOffset = point.x - hit.origin.x
            let lineStart = CTLineGetStringRange(hit.line).location
            let index: Int? = switch selectionGeometry(of: CTLineGetGlyphRuns(hit.line) as NSArray, lineStart: lineStart) {
            case .caretOffsets:
                characterStart(atCaretOffset: lineOffset, in: hit.line)
            case .caretEdges:
                characterStart(atCaretEdgeOffset: lineOffset, in: hit.line)
                    ?? Self.clusterStart(atLineOffset: lineOffset, in: hit.line)
            case .glyphs:
                Self.clusterStart(atLineOffset: lineOffset, in: hit.line)
            }
            if let index {
                return index
            }
            let lineRange = CTLineGetStringRange(hit.line)
            let lastCharacter = lineRange.location + max(lineRange.length - 1, 0)
            return min(caretIndex(at: point, in: hit), lastCharacter)
        }

        /// A zero-width rect at the caret offset of `caretIndex`, spanning the box
        /// of the line that holds `characterIndex`, in layout space.
        ///
        /// Selection handles use it when `rects(for:)` has nothing for the character
        /// they sit on, rather than jumping to the view's origin.
        func caretRect(at caretIndex: Int, onLineOf characterIndex: Int) -> CGRect? {
            guard let lines, let lineOrigins, let lineMetrics, !lines.isEmpty else { return nil }
            let lineIndex = min(Self.firstLineIndex(endingAfter: characterIndex, in: lines), lines.count - 1)
            let line = lines[lineIndex]
            let lineRange = CTLineGetStringRange(line)
            let clampedIndex = min(max(caretIndex, lineRange.location), lineRange.location + lineRange.length)
            let offset = CTLineGetOffsetForStringIndex(line, clampedIndex, nil)
            let lineOrigin = lineOrigins[lineIndex]
            let lineBox = lineMetrics[lineIndex].clippedRect(at: lineOrigin, containerWidth: containerSize.width)
            return CGRect(x: lineOrigin.x + offset, y: lineBox.minY, width: 0, height: lineBox.height)
                .clippedHorizontally(to: lineBox)
        }

        /// The point on the baseline where the character at `index` starts, in layout
        /// space. AppKit's Look Up draws its highlight over the text from there.
        func baselineOrigin(at index: Int) -> CGPoint? {
            guard let lines, let lineOrigins, !lines.isEmpty else { return nil }
            let lineIndex = min(Self.firstLineIndex(endingAfter: index, in: lines), lines.count - 1)
            let offset = CTLineGetOffsetForStringIndex(lines[lineIndex], index, nil)
            let lineOrigin = lineOrigins[lineIndex]
            return CGPoint(x: lineOrigin.x + offset, y: lineOrigin.y)
        }

        // MARK: - Private Text Index Helpers

        private func nearestLine(to point: CGPoint) -> LineHit? {
            guard let lines, let lineOrigins, let index = nearestLineIndex(toLayoutY: point.y) else { return nil }
            return LineHit(line: lines[index], origin: lineOrigins[index])
        }

        /// The line for a point between or beyond the lines: the first line when
        /// `y` is above its baseline, the last when below its baseline, and
        /// otherwise the line whose box's middle is nearest, the earlier one on a
        /// tie.
        func nearestLineIndex(toLayoutY y: CGFloat) -> Int? {
            guard let lines, let lineOrigins, !lines.isEmpty else { return nil }
            if y > lineOrigins[0].y {
                return 0
            }
            let lastIndex = lines.count - 1
            if y < lineOrigins[lastIndex].y {
                return lastIndex
            }
            guard lineBoxesAreOrdered, !y.isNaN else {
                return linearNearestLineIndex(toLayoutY: y)
            }
            // The middles descend, so the nearest is the last line whose middle is
            // above `y` or the first one at or below it.
            let firstAtOrBelow = Self.partitionPoint(lines.count) { lineBox(at: $0).midY <= y }
            guard firstAtOrBelow > 0 else { return firstAtOrBelow }
            let lastAbove = firstAtOrBelow - 1
            let distanceAbove = lineBox(at: lastAbove).midY - y
            if firstAtOrBelow < lines.count, y - lineBox(at: firstAtOrBelow).midY < distanceAbove {
                return firstAtOrBelow
            }
            // Distances shrink towards `lastAbove`. Of the lines as near as it,
            // which can differ in middle once rounded, the scan keeps the first.
            return Self.partitionPoint(lastAbove) { lineBox(at: $0).midY - y <= distanceAbove }
        }

        /// The reference scan `nearestLineIndex(toLayoutY:)` must agree with, and
        /// its path for boxes out of order. Skips the first- and last-line cases
        /// its caller handles.
        func linearNearestLineIndex(toLayoutY y: CGFloat) -> Int? {
            guard let lines, !lines.isEmpty else { return nil }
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

        private func findLineContainingPoint(_ point: CGPoint) -> LineHit? {
            guard let lines, let lineOrigins, let index = lineIndex(containingLayoutY: point.y) else { return nil }
            return LineHit(line: lines[index], origin: lineOrigins[index])
        }

        /// The first line whose box spans `y`, or `nil` when `y` falls between
        /// lines or outside them.
        func lineIndex(containingLayoutY y: CGFloat) -> Int? {
            guard let lineCount = lines?.count, lineBoxesAreOrdered else {
                return linearLineIndex(containingLayoutY: y)
            }
            // Every line before the first whose bottom reaches `y` lies above it,
            // and when that line's top stays below `y`, so do all after it.
            let index = Self.partitionPoint(lineCount) { lineBox(at: $0).minY <= y }
            guard index < lineCount, lineBox(at: index).maxY >= y else { return nil }
            return index
        }

        /// The reference scan `lineIndex(containingLayoutY:)` must agree with, and
        /// its path for boxes out of order.
        func linearLineIndex(containingLayoutY y: CGFloat) -> Int? {
            guard let lineCount = lines?.count else { return nil }
            for index in 0 ..< lineCount {
                let lineBox = lineBox(at: index)
                if y >= lineBox.minY, y <= lineBox.maxY {
                    return index
                }
            }
            return nil
        }

        /// The start of the composed character whose caret span contains `x`,
        /// measured from the line origin, or `nil` when none does. Mirrors the caret
        /// branch of `horizontalExtents`, so it agrees with `rects(for:)`.
        private func characterStart(atCaretOffset x: CGFloat, in line: CTLine) -> Int? {
            let lineRange = CTLineGetStringRange(line)
            let lineEnd = lineRange.location + lineRange.length
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            guard x >= 0, x < width else { return nil }

            let string = attributedString.string as NSString
            var index = lineRange.location
            var startOffset: CGFloat = 0
            while index < lineEnd {
                let next = min(NSMaxRange(string.rangeOfComposedCharacterSequence(at: index)), lineEnd)
                let endOffset = next < lineEnd ? CTLineGetOffsetForStringIndex(line, next, nil) : width
                if x >= startOffset, x < endOffset {
                    return index
                }
                index = next
                startOffset = endOffset
            }
            return nil
        }

        /// The start of the composed character whose caret edges enclose `x`,
        /// measured from the line origin, or `nil` when none does. Mirrors
        /// `caretEdgeExtents`, so it agrees with `rects(for:)`.
        private func characterStart(atCaretEdgeOffset x: CGFloat, in line: CTLine) -> Int? {
            let lineRange = CTLineGetStringRange(line)
            let lineEnd = lineRange.location + lineRange.length
            let edges = Self.caretEdges(of: line)
            let string = attributedString.string as NSString
            var index = lineRange.location
            while index < lineEnd {
                let characterEnd = min(NSMaxRange(string.rangeOfComposedCharacterSequence(at: index)), lineEnd)
                if let extent = Self.union(of: edges, in: index ..< characterEnd),
                   x >= extent.lowerBound, x < extent.upperBound
                {
                    return index
                }
                index = characterEnd
            }
            return nil
        }

        /// The string index of the glyph whose advance contains `x`, measured from
        /// the line origin, or `nil` when no glyph does.
        private static func clusterStart(atLineOffset x: CGFloat, in line: CTLine) -> Int? {
            let glyphRuns = CTLineGetGlyphRuns(line) as NSArray
            for runIndex in 0 ..< glyphRuns.count {
                let glyphRun = glyphRuns[runIndex] as! CTRun
                let glyphCount = CTRunGetGlyphCount(glyphRun)
                guard glyphCount > 0 else { continue }
                var stringIndices = [CFIndex](repeating: 0, count: glyphCount)
                var positions = [CGPoint](repeating: .zero, count: glyphCount)
                var advances = [CGSize](repeating: .zero, count: glyphCount)
                let allGlyphs = CFRange(location: 0, length: 0)
                CTRunGetStringIndices(glyphRun, allGlyphs, &stringIndices)
                CTRunGetPositions(glyphRun, allGlyphs, &positions)
                CTRunGetAdvances(glyphRun, allGlyphs, &advances)

                for glyphIndex in 0 ..< glyphCount {
                    let minX = positions[glyphIndex].x
                    let maxX = minX + advances[glyphIndex].width
                    if x >= min(minX, maxX), x < max(minX, maxX) {
                        return stringIndices[glyphIndex]
                    }
                }
            }
            return nil
        }

        private func caretIndex(at point: CGPoint, in hit: LineHit) -> Int {
            let lineRange = CTLineGetStringRange(hit.line)
            let linePoint = CGPoint(x: point.x - hit.origin.x, y: 0)
            let index = CTLineGetStringIndexForPosition(hit.line, linePoint)
            return index == kCFNotFound ? lineRange.location + lineRange.length : index
        }
    }
}

extension TextLabel.Layout {
    /// How text that carries run delegates is typeset in passes.
    ///
    /// A run delegate is how an attachment reserves its space. CoreText breaks a line
    /// that holds one by copying the rest of its typesetter's text, so a typesetter
    /// over a long string spends, on each such line, time in proportion to everything
    /// after it: a Markdown document of 60,000 characters with 640 attachments takes
    /// 216 ms to typeset, and 13 ms without their delegates. A typesetter whose
    /// string ends soon after the line pays little, so such text is typeset a stretch
    /// of paragraphs at a time, each by a typesetter of its own, chained the way a
    /// streamed edit is (`typesetTail`). The result is the same lines.
    struct PassPolicy: Sendable {
        /// The work one pass may take on before it ends at the next paragraph break:
        /// its run delegates times its length in UTF-16 units. Each delegate's line
        /// costs about 10 ns for every unit after it in the pass, so this keeps a
        /// pass's share of that near half a millisecond, about what starting a pass
        /// costs.
        var workPerPass = 100_000
        /// A remainder shorter than this joins the pass before it.
        var minimumPassLength = 1024
        /// The most passes a whole typeset is split into. The lines of a pass keep
        /// its whole string alive, spaces included, at about 23 bytes a unit, so
        /// every pass adds memory in proportion to the text before it: twelve passes
        /// about double what the lines of one frame hold, and typeset a document of
        /// 180,000 units in a tenth of the time. Past this, passes take on more
        /// work instead.
        var maximumPasses = 12
    }

    fileprivate nonisolated static func prepareArtifacts(
        for attributedString: NSAttributedString,
        fittingWidth width: CGFloat?,
    ) -> TextLabel.PreparedLayout {
        let snapshot = attributedString.copy() as! NSAttributedString
        let typesetString = typesettingString(for: snapshot)
        let attachmentSnapshot = snapshotAttachmentRunMetrics(in: snapshot)
        let usesFrameDerivedMeasurement = frameDerivedMeasurementIsSafe(in: snapshot)
        let hasHighlightAttributes = attachmentSnapshot.hasAttachmentAttribute
            || containsAttribute(.link, in: snapshot) { _ in true }
        let hasLineDrawingActions = attributedStringHasLineDrawingActions(snapshot)

        let policy = PassPolicy()
        var runDelegateLocations: [Int]?
        let typesetsInPasses: Bool
        if snapshot.length > longStringLength {
            let locations = computeRunDelegateLocations(in: typesetString)
            runDelegateLocations = locations
            typesetsInPasses = locations.count > 1
                && locations.count * snapshot.length >= 2 * policy.workPerPass
        } else {
            typesetsInPasses = false
        }

        var framesetter: CTFramesetter?
        func resolveFramesetter() -> CTFramesetter {
            if let existing = framesetter {
                return existing
            }
            let created = CTFramesetterCreateWithAttributedString(typesetString)
            framesetter = created
            return created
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
            if typesetsInPasses,
               let locations = runDelegateLocations,
               let passFill = makeFillInPasses(
                   pathSize: pathSize,
                   attributedString: snapshot,
                   typesetString: typesetString,
                   runDelegateLocations: locations,
                   passPolicy: policy,
                   usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
                   passFramesetters: &passFramesetters,
               )
            {
                return passFill
            }
            return makeDirectFrameFill(
                framesetter: resolveFramesetter(),
                attributedString: snapshot,
                pathSize: pathSize,
                usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
            )
        }

        if let width, width.isValidLayoutDimension {
            measuredWidth = width
            let querySize = CGSize(width: width, height: .greatestFiniteMagnitude)
            let pathWidth = width > 0 ? width : maxLayoutDimension

            if usesFrameDerivedMeasurement {
                let clampedPathSize = CGSize(
                    width: min(pathWidth, maxLayoutDimension),
                    height: maxLayoutDimension,
                )
                let fill = makeFill(pathSize: clampedPathSize)
                let widthWasClamped = width <= 0 || width > maxLayoutDimension
                if fill.isComplete,
                   !widthWasClamped || fill.measuredSize.width < maxLayoutDimension / 2
                {
                    measurementFill = fill
                    measuredSize = fill.measuredSize
                    if !fill.hasSoftWrap {
                        naturalSizeCache = fill.measuredSize
                        naturalUnbrokenWidth = fill.unbrokenWidth
                    }
                } else {
                    let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                        resolveFramesetter(),
                        CFRange(location: 0, length: 0),
                        nil,
                        querySize,
                        nil,
                    )
                    measuredSize = suggested
                    if !widthWasClamped {
                        let pathHeight = suggested.height <= maxLayoutDimension
                            ? maxLayoutDimension
                            : maxLayoutHeight
                        var fullFill = makeFill(pathSize: CGSize(width: pathWidth, height: pathHeight))
                        if !fullFill.isComplete, pathHeight < maxLayoutHeight {
                            fullFill = makeFill(pathSize: CGSize(width: pathWidth, height: maxLayoutHeight))
                        }
                        adoptedFill = fullFill
                    }
                }
            } else {
                let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                    resolveFramesetter(),
                    CFRange(location: 0, length: 0),
                    nil,
                    querySize,
                    nil,
                )
                measuredSize = suggested
                let pathHeight = suggested.height <= maxLayoutDimension
                    ? maxLayoutDimension
                    : maxLayoutHeight
                var fullFill = makeFill(pathSize: CGSize(width: pathWidth, height: pathHeight))
                if !fullFill.isComplete, pathHeight < maxLayoutHeight {
                    fullFill = makeFill(pathSize: CGSize(width: pathWidth, height: maxLayoutHeight))
                }
                adoptedFill = fullFill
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
                let templates = extractHighlightTemplates(
                    from: fill,
                    attributedString: snapshot,
                    hasAttachmentAttribute: attachmentSnapshot.hasAttachmentAttribute,
                    containerWidth: containerWidth,
                )
                fill.highlightCache.entry = CachedHighlightTemplates(
                    containerWidth: containerWidth,
                    templates: templates,
                )
            }
        } else if !typesetsInPasses {
            _ = resolveFramesetter()
        }

        return TextLabel.PreparedLayout(
            attributedString: snapshot,
            measuredWidth: measuredWidth,
            measuredSize: measuredSize,
            typesetString: typesetString,
            framesetter: framesetter,
            passFramesetters: passFramesetters,
            measurementFill: measurementFill,
            adoptedFill: adoptedFill,
            suggestedSizeEntry: suggestedSizeEntry,
            naturalSizeCache: naturalSizeCache,
            naturalUnbrokenWidth: naturalUnbrokenWidth,
            attachmentMetrics: attachmentSnapshot.metrics,
            hasAttachmentAttribute: attachmentSnapshot.hasAttachmentAttribute,
            hasHighlightAttributes: hasHighlightAttributes,
            hasLineDrawingActions: hasLineDrawingActions,
            usesFrameDerivedMeasurement: usesFrameDerivedMeasurement,
            runDelegateLocations: runDelegateLocations,
        )
    }
}

public extension TextLabel {
    /// Immutable, thread-safe CoreText typesetting computed ahead of time, on or off
    /// the main thread.
    ///
    /// Prepare a layout in the background for a target width with
    /// ``prepare(attributedString:fittingWidth:)``, read ``measuredSize`` there, and pass
    /// the prepared layout to `TextLabelView.setPreparedLayout(_:)` or
    /// `TextLabel.Layout(prepared:)` on the main actor. Measurement and layout on the main
    /// thread then adopt the pre-built CoreText framesetter and lines without typesetting
    /// the string again.
    ///
    /// One prepared layout can be handed to many views safely: each view still owns its
    /// own independent `TextLabel.Layout` state (`containerSize`, `lineRenderer`,
    /// `highlightRegions`) and never mutates the prepared snapshot.
    final class PreparedLayout: @unchecked Sendable {
        /// An immutable snapshot of the attributed string that was prepared.
        public let attributedString: NSAttributedString

        /// The width the text was measured and laid out for, or `nil` when no valid width
        /// was supplied to ``prepare(attributedString:fittingWidth:)``.
        public let measuredWidth: CGFloat?

        /// The size measured at ``measuredWidth`` with unconstrained height, matching
        /// `TextLabel.Layout.sizeThatFits(CGSize(width: measuredWidth, height: .greatestFiniteMagnitude))`,
        /// or `nil` when ``measuredWidth`` is `nil`.
        public let measuredSize: CGSize?

        fileprivate let typesetString: NSAttributedString
        fileprivate let framesetter: CTFramesetter?
        fileprivate let passFramesetters: [NSRange: CTFramesetter]
        fileprivate let measurementFill: FrameFill?
        fileprivate let adoptedFill: FrameFill?
        fileprivate let suggestedSizeEntry: (input: CGSize, output: CGSize)?
        fileprivate let naturalSizeCache: CGSize?
        fileprivate let naturalUnbrokenWidth: CGFloat?
        fileprivate let attachmentMetrics: [AttachmentMetrics]
        fileprivate let hasAttachmentAttribute: Bool
        fileprivate let hasHighlightAttributes: Bool
        fileprivate let hasLineDrawingActions: Bool
        fileprivate let usesFrameDerivedMeasurement: Bool
        fileprivate let runDelegateLocations: [Int]?

        fileprivate init(
            attributedString: NSAttributedString,
            measuredWidth: CGFloat?,
            measuredSize: CGSize?,
            typesetString: NSAttributedString,
            framesetter: CTFramesetter?,
            passFramesetters: [NSRange: CTFramesetter],
            measurementFill: FrameFill?,
            adoptedFill: FrameFill?,
            suggestedSizeEntry: (input: CGSize, output: CGSize)?,
            naturalSizeCache: CGSize?,
            naturalUnbrokenWidth: CGFloat?,
            attachmentMetrics: [AttachmentMetrics],
            hasAttachmentAttribute: Bool,
            hasHighlightAttributes: Bool,
            hasLineDrawingActions: Bool,
            usesFrameDerivedMeasurement: Bool,
            runDelegateLocations: [Int]?,
        ) {
            self.attributedString = attributedString
            self.measuredWidth = measuredWidth
            self.measuredSize = measuredSize
            self.typesetString = typesetString
            self.framesetter = framesetter
            self.passFramesetters = passFramesetters
            self.measurementFill = measurementFill
            self.adoptedFill = adoptedFill
            self.suggestedSizeEntry = suggestedSizeEntry
            self.naturalSizeCache = naturalSizeCache
            self.naturalUnbrokenWidth = naturalUnbrokenWidth
            self.attachmentMetrics = attachmentMetrics
            self.hasAttachmentAttribute = hasAttachmentAttribute
            self.hasHighlightAttributes = hasHighlightAttributes
            self.hasLineDrawingActions = hasLineDrawingActions
            self.usesFrameDerivedMeasurement = usesFrameDerivedMeasurement
            self.runDelegateLocations = runDelegateLocations
        }

        /// Prepares CoreText typesetting for `attributedString` on any thread.
        ///
        /// Pass a finite non-negative `fittingWidth` (or `0` / `.greatestFiniteMagnitude`
        /// for unconstrained measurement) to also pre-measure and pre-build the CoreText
        /// lines for that width. Passing `nil` prepares only the framesetter and attribute
        /// metadata.
        public static func prepare(
            attributedString: NSAttributedString,
            fittingWidth width: CGFloat? = nil,
        ) -> TextLabel.PreparedLayout {
            TextLabel.Layout.prepareArtifacts(for: attributedString, fittingWidth: width)
        }
    }
}
