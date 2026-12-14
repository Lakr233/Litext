import CoreFoundation
import CoreGraphics
import CoreText
import Foundation
import Litext

#if !os(watchOS)

    /// How arriving text is split into staggered units.
    public enum LTXTextUnitGranularity: Sendable, Hashable {
        case cluster, word
    }

    /// Fades in arriving text staggered by cluster or word, with quantized opacity redraws.
    @MainActor
    open class LTXFadeInAnimator: LTXTextAnimator {
        /// Parameters controlling the fade effect for subsequent text changes.
        public struct Configuration: Sendable, Hashable {
            public var duration: Double
            public var granularity: LTXTextUnitGranularity
            public var stagger: LTXStaggerSchedule
            public var curve: LTXCubicBezierCurve
            public var rise: CGFloat
            public var alphaLevels, maxBatches, maxUnitsPerBatch: Int

            public init(
                duration: Double = 0.32, granularity: LTXTextUnitGranularity = .cluster,
                stagger: LTXStaggerSchedule = LTXStaggerSchedule(interval: 0.014, maxTotalDelay: 0.16),
                curve: LTXCubicBezierCurve = .easeOut, rise: CGFloat = 0,
                alphaLevels: Int = 32, maxBatches: Int = 24, maxUnitsPerBatch: Int = 48,
            ) {
                self.duration = duration
                self.granularity = granularity
                self.stagger = stagger
                self.curve = curve
                self.rise = rise
                self.alphaLevels = alphaLevels
                self.maxBatches = maxBatches
                self.maxUnitsPerBatch = maxUnitsPerBatch
            }
        }

        public final var configuration: Configuration {
            didSet { quantizer = AlphaQuantizer(levels: configuration.alphaLevels) }
        }

        public final var speed: Double = 1

        public init(configuration: Configuration = Configuration()) {
            self.configuration = configuration
            quantizer = AlphaQuantizer(levels: configuration.alphaLevels)
        }

        struct Batch {
            var range: NSRange
            var unitStarts: [Int]
            let startTime: CFTimeInterval
            let interval, duration: Double
            let rise: CGFloat
            var levelSum = -1
        }

        private struct Appearance: Equatable {
            var level: Int
            var drop: CGFloat
        }

        private struct Band {
            var minX, maxX: CGFloat
            var appearance: Appearance
        }

        private final var quantizer: AlphaQuantizer
        private(set) final var batches: [Batch] = []
        private final var cachedAnimatingRange: NSRange?
        private final var lookupHint = 0
        private final var indexBuffer: [CFIndex] = []
        private final var positionBuffer: [CGPoint] = []
        private final var advanceBuffer: [CGSize] = []
        private final var bandBuffer: [Band] = []

        open func animateChange(_ context: LTXAnimationContext, at time: CFTimeInterval) {
            let change = context.change
            let restyle = change.hasInsertion && change.hasRemoval
                ? RestyleMatch(change, previous: context.previousLayout.attributedString.string as NSString, current: context.layout.attributedString.string as NSString)
                : nil
            remapBatches(through: change, restyle: restyle)
            let inserted = change.insertedRange, freshStart = restyle?.freshStart ?? inserted.location
            if NSMaxRange(inserted) > freshStart {
                addBatch(for: NSRange(location: freshStart, length: NSMaxRange(inserted) - freshStart), in: context, at: time)
            }
            updateAnimatingRange()
        }

        open func advance(to time: CFTimeInterval, invalidation: LTXInvalidationContext) -> Bool {
            let fullSum = quantizer.levels
            var index = 0
            while index < batches.count {
                let batch = batches[index]
                let sum = batch.unitStarts.indices.reduce(0) { $0 + level(ofUnit: $1, in: batch, at: time) }
                if sum != batch.levelSum {
                    batches[index].levelSum = sum
                    invalidation.invalidateCharacters(in: batch.range)
                }
                if sum == fullSum * batch.unitStarts.count {
                    batches.remove(at: index)
                    updateAnimatingRange()
                } else {
                    index += 1
                }
            }
            return !batches.isEmpty
        }

        open var animatingRange: NSRange? {
            cachedAnimatingRange
        }

        open var overdrawInsets: LTXInsets {
            LTXInsets(top: 0, left: 0, bottom: configuration.rise.rounded(.up), right: 0)
        }

        open func finish() {
            batches.removeAll()
            cachedAnimatingRange = nil
        }

        open func draw(_ line: LTXAnimatedLine, in context: CGContext, at time: CFTimeInterval) -> Bool {
            guard let range = cachedAnimatingRange,
                  NSIntersectionRange(range, line.stringRange).length > 0 || NSLocationInRange(line.stringRange.location, range)
            else { return false }
            let runs = CTLineGetGlyphRuns(line.line), runCount = CFArrayGetCount(runs)
            if line.lineRenderer != nil || Self.hasDecoration(runs, count: runCount) {
                drawBanded(line, runs: runs, runCount: runCount, in: context, at: time)
                return true
            }
            for runIndex in 0 ..< runCount {
                drawRun(unsafeBitCast(CFArrayGetValueAtIndex(runs, runIndex), to: CTRun.self), origin: line.baselineOrigin, in: context, at: time)
            }
            return true
        }

        private final func addBatch(for range: NSRange, in context: LTXAnimationContext, at time: CFTimeInterval) {
            let reduced = context.prefersReducedMotion
            let starts = reduced
                ? [range.location]
                : TextUnits.starts(in: context.layout.attributedString.string as NSString, range: range, granularity: configuration.granularity, maxCount: configuration.maxUnitsPerBatch)
            var interval = configuration.stagger.interval(forUnitCount: starts.count)
            let position = batches.firstIndex { $0.range.location > range.location } ?? batches.count
            var startTime = time
            if !reduced, position > 0, speed > 0 {
                let prev = batches[position - 1]
                startTime = max(time, prev.startTime + (Double(prev.unitStarts.count - 1) * prev.interval + max(interval, prev.interval)) / speed)
                if starts.count > 1 {
                    interval = min(interval, max(time + configuration.stagger.maxTotalDelay / speed - startTime, 0) * speed / Double(starts.count - 1))
                }
            }
            batches.insert(
                Batch(
                    range: range, unitStarts: starts, startTime: startTime, interval: interval,
                    duration: max(reduced ? min(configuration.duration, 0.2) : configuration.duration, 0.01),
                    rise: reduced ? 0 : max(configuration.rise, 0),
                ),
                at: position,
            )
            while batches.count > max(configuration.maxBatches, 1) {
                guard let oldest = batches.indices.min(by: { batches[$0].startTime < batches[$1].startTime }) else { break }
                batches.remove(at: oldest)
            }
        }

        private final func remapBatches(through change: LTXTextChange, restyle: RestyleMatch?) {
            guard !batches.isEmpty, !change.isTextUnchanged else { return }
            let prefix = change.commonPrefixLength, suffixStart = change.previousLength - change.commonSuffixLength, delta = change.length - change.previousLength
            var remapped: [Batch] = []
            remapped.reserveCapacity(batches.count)
            for batch in batches {
                if NSMaxRange(batch.range) <= prefix {
                    remapped.append(batch)
                } else if batch.range.location >= suffixStart {
                    var moved = batch
                    moved.range.location += delta
                    moved.unitStarts = batch.unitStarts.map { $0 + delta }
                    remapped.append(moved)
                } else {
                    if batch.range.location < prefix {
                        var head = batch
                        head.range.length = prefix - batch.range.location
                        head.unitStarts = batch.unitStarts.filter { $0 < prefix }
                        head.levelSum = -1
                        remapped.append(head)
                    }
                    if let restyle, let tail = carry(batch, from: prefix, through: restyle) {
                        remapped.append(tail)
                    }
                }
            }
            batches = remapped
        }

        private final func carry(_ batch: Batch, from start: Int, through restyle: RestyleMatch) -> Batch? {
            let end = NSMaxRange(batch.range), from = max(start, batch.range.location)
            guard let location = restyle.newOffset(atOrAfter: from, before: end),
                  let newEnd = restyle.newEnd(before: end), newEnd > location
            else { return nil }
            var firstUnit: Int?, starts: [Int] = []
            for (unit, unitStart) in batch.unitStarts.enumerated() {
                let unitEnd = unit + 1 < batch.unitStarts.count ? batch.unitStarts[unit + 1] : end
                guard unitEnd > from, let mapped = restyle.newOffset(atOrAfter: max(unitStart, from), before: unitEnd) else { continue }
                firstUnit = firstUnit ?? unit
                if (starts.last ?? -1) < mapped {
                    starts.append(mapped)
                }
            }
            guard let firstUnit, !starts.isEmpty else { return nil }
            starts[0] = location
            return Batch(
                range: NSRange(location: location, length: newEnd - location), unitStarts: starts,
                startTime: batch.startTime + Double(firstUnit) * batch.interval / max(speed, .ulpOfOne),
                interval: batch.interval, duration: batch.duration, rise: batch.rise,
            )
        }

        private final func updateAnimatingRange() {
            lookupHint = 0
            guard let first = batches.first else {
                cachedAnimatingRange = nil
                return
            }
            let end = batches.map { NSMaxRange($0.range) }.max() ?? NSMaxRange(first.range)
            cachedAnimatingRange = NSRange(location: first.range.location, length: end - first.range.location)
        }

        final func level(ofUnit unit: Int, in batch: Batch, at time: CFTimeInterval) -> Int {
            let elapsed = (time - batch.startTime) * speed - Double(unit) * batch.interval
            guard elapsed > 0 else { return 0 }
            guard elapsed < batch.duration else { return quantizer.levels }
            return quantizer.level(for: configuration.curve.value(at: elapsed / batch.duration))
        }

        private final func appearance(ofCharacterAt offset: Int, at time: CFTimeInterval) -> Appearance {
            guard let batchIndex = batchIndex(containing: offset) else { return Appearance(level: quantizer.levels, drop: 0) }
            let batch = batches[batchIndex]
            let unit = max(partitionPoint(batch.unitStarts.count) { batch.unitStarts[$0] > offset } - 1, 0)
            let level = level(ofUnit: unit, in: batch, at: time)
            guard batch.rise > 0, level < quantizer.levels else { return Appearance(level: level, drop: 0) }
            return Appearance(level: level, drop: batch.rise * (1 - quantizer.alpha(forLevel: level)))
        }

        private final func batchIndex(containing offset: Int) -> Int? {
            if lookupHint < batches.count, NSLocationInRange(offset, batches[lookupHint].range) {
                return lookupHint
            }
            let index = partitionPoint(batches.count) { NSMaxRange(batches[$0].range) > offset }
            guard index < batches.count, NSLocationInRange(offset, batches[index].range) else { return nil }
            lookupHint = index
            return index
        }

        private final func drawRun(_ run: CTRun, origin: CGPoint, in context: CGContext, at time: CFTimeInterval) {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { return }
            withStringIndices(of: run, count: count) { indices in
                var stretchStart = 0, current = appearance(ofCharacterAt: indices[0], at: time)
                for glyph in 1 ... count {
                    let next = glyph < count ? appearance(ofCharacterAt: indices[glyph], at: time) : nil
                    guard next != current else { continue }
                    if current.level > 0 {
                        context.setAlpha(quantizer.alpha(forLevel: current.level))
                        context.textPosition = CGPoint(x: origin.x, y: origin.y - current.drop)
                        CTRunDraw(run, context, CFRange(location: stretchStart, length: glyph - stretchStart))
                    }
                    guard let next else { break }
                    (current, stretchStart) = (next, glyph)
                }
            }
            context.textPosition = origin
        }

        private final func drawBanded(_ line: LTXAnimatedLine, runs: CFArray, runCount: Int, in context: CGContext, at time: CFTimeInterval) {
            bandBuffer.removeAll(keepingCapacity: true)
            for runIndex in 0 ..< runCount {
                let run = unsafeBitCast(CFArrayGetValueAtIndex(runs, runIndex), to: CTRun.self)
                let count = CTRunGetGlyphCount(run)
                guard count > 0 else { continue }
                withGlyphGeometry(of: run, count: count) { indices, positions, advances in
                    for glyph in 0 ..< count {
                        let minX = positions[glyph].x, maxX = minX + advances[glyph].width
                        let appearance = appearance(ofCharacterAt: indices[glyph], at: time)
                        if let last = bandBuffer.last, last.appearance == appearance, abs(last.maxX - minX) < 0.5 {
                            bandBuffer[bandBuffer.count - 1].maxX = max(last.maxX, maxX)
                        } else {
                            bandBuffer.append(Band(minX: min(minX, maxX), maxX: max(minX, maxX), appearance: appearance))
                        }
                    }
                }
            }
            let height = line.rect.height
            for band in bandBuffer where band.appearance.level > 0 {
                context.saveGState()
                context.clip(to: CGRect(x: line.baselineOrigin.x + band.minX, y: line.rect.minY - height - band.appearance.drop, width: band.maxX - band.minX, height: height * 3 + band.appearance.drop))
                context.setAlpha(quantizer.alpha(forLevel: band.appearance.level))
                context.textPosition = CGPoint(x: line.baselineOrigin.x, y: line.baselineOrigin.y - band.appearance.drop)
                line.draw(in: context)
                context.restoreGState()
            }
            context.textPosition = line.baselineOrigin
        }

        private static func hasDecoration(_ runs: CFArray, count: Int) -> Bool {
            for runIndex in 0 ..< count {
                let attrs = CTRunGetAttributes(unsafeBitCast(CFArrayGetValueAtIndex(runs, runIndex), to: CTRun.self)) as NSDictionary
                if (attrs[NSAttributedString.Key.underlineStyle] as? Int ?? 0) != 0 || (attrs[NSAttributedString.Key.strikethroughStyle] as? Int ?? 0) != 0 {
                    return true
                }
            }
            return false
        }

        private final func withStringIndices(of run: CTRun, count: Int, _ body: (UnsafePointer<CFIndex>) -> Void) {
            if let pointer = CTRunGetStringIndicesPtr(run) {
                body(pointer)
                return
            }
            if indexBuffer.count < count {
                indexBuffer = [CFIndex](repeating: 0, count: count)
            }
            indexBuffer.withUnsafeMutableBufferPointer { buffer in
                CTRunGetStringIndices(run, CFRange(location: 0, length: count), buffer.baseAddress!)
                body(UnsafePointer(buffer.baseAddress!))
            }
        }

        private final func withGlyphGeometry(of run: CTRun, count: Int, _ body: (UnsafePointer<CFIndex>, UnsafePointer<CGPoint>, UnsafePointer<CGSize>) -> Void) {
            if positionBuffer.count < count {
                positionBuffer = [CGPoint](repeating: .zero, count: count)
                advanceBuffer = [CGSize](repeating: .zero, count: count)
            }
            positionBuffer.withUnsafeMutableBufferPointer { positions in
                advanceBuffer.withUnsafeMutableBufferPointer { advances in
                    let range = CFRange(location: 0, length: count)
                    CTRunGetPositions(run, range, positions.baseAddress!)
                    CTRunGetAdvances(run, range, advances.baseAddress!)
                    withStringIndices(of: run, count: count) { body($0, positions.baseAddress!, advances.baseAddress!) }
                }
            }
        }
    }

    /// ``LTXFadeInAnimator`` preset with an upward rise as each unit fades in.
    @MainActor
    public final class LTXFadeUpAnimator: LTXFadeInAnimator {
        public init(rise: CGFloat = 6) {
            super.init(configuration: Configuration(duration: 0.4, rise: rise))
        }
    }

    /// Quantizes continuous opacity to discrete steps to avoid redundant tail-frame redraws.
    struct AlphaQuantizer: Sendable, Hashable {
        let levels: Int
        init(levels: Int = 32) {
            self.levels = max(levels, 1)
        }

        func level(for alpha: Double) -> Int {
            guard alpha > 0 else { return 0 }
            guard alpha < 1 else { return levels }
            return Int((alpha * Double(levels)).rounded())
        }

        func alpha(forLevel level: Int) -> CGFloat {
            CGFloat(min(max(level, 0), levels)) / CGFloat(levels)
        }
    }

    enum TextUnits {
        static func starts(in string: NSString, range: NSRange, granularity: LTXTextUnitGranularity, maxCount: Int) -> [Int] {
            guard range.length > 0, NSMaxRange(range) <= string.length else { return [range.location] }
            var starts = [range.location]
            let options: NSString.EnumerationOptions = granularity == .cluster
                ? [.byComposedCharacterSequences, .substringNotRequired]
                : [.byWords, .substringNotRequired]
            string.enumerateSubstrings(in: range, options: options) { _, unitRange, _, _ in
                if unitRange.location > starts[starts.count - 1] {
                    starts.append(unitRange.location)
                }
            }
            let limit = max(maxCount, 1)
            return starts.count > limit ? (0 ..< limit).map { starts[$0 * starts.count / limit] } : starts
        }
    }

    /// Matches characters carried across streaming markdown/style rewrites so only truly new text fades in.
    struct RestyleMatch {
        let pairs: [(new: Int, previous: Int)]
        let freshStart: Int

        static let skipLimit = 256, lengthLimit = 4096, minimumRun = 3

        init(_ change: LTXTextChange, previous: NSString, current: NSString) {
            let inserted = change.insertedRange, removed = change.removedRange
            guard inserted.length > 0, removed.length > 0, removed.length <= Self.lengthLimit else {
                pairs = []
                freshStart = inserted.location
                return
            }
            var old = [unichar](repeating: 0, count: removed.length), new = [unichar](repeating: 0, count: min(inserted.length, removed.length + Self.lengthLimit))
            previous.getCharacters(&old, range: removed)
            current.getCharacters(&new, range: NSRange(location: inserted.location, length: new.count))

            let minRun = min(Self.minimumRun, old.count)
            var accepted: [(new: Int, previous: Int)] = [], run: [(new: Int, previous: Int)] = []
            func closeRun() {
                if run.count >= minRun {
                    accepted.append(contentsOf: run)
                }
                run.removeAll(keepingCapacity: true)
            }
            var oldIndex = 0, newIndex = 0
            while newIndex < new.count, oldIndex < old.count {
                if let found = old[oldIndex ..< min(oldIndex + Self.skipLimit, old.count)].firstIndex(of: new[newIndex]) {
                    if let last = run.last, last.new != newIndex - 1 || last.previous != found - 1 {
                        closeRun()
                    }
                    run.append((newIndex, found))
                    oldIndex = found + 1
                } else {
                    closeRun()
                }
                newIndex += 1
            }
            closeRun()

            pairs = accepted.map { (inserted.location + $0.new, removed.location + $0.previous) }
            guard let last = pairs.last else {
                freshStart = inserted.location
                return
            }
            let next = last.new + 1
            freshStart = max(next < current.length ? current.rangeOfComposedCharacterSequence(at: next).location : next, inserted.location)
        }

        func newOffset(atOrAfter previousOffset: Int, before previousEnd: Int) -> Int? {
            let i = partitionPoint(pairs.count) { pairs[$0].previous >= previousOffset }
            return i < pairs.count && pairs[i].previous < previousEnd ? pairs[i].new : nil
        }

        func newEnd(before previousEnd: Int) -> Int? {
            let i = partitionPoint(pairs.count) { pairs[$0].previous >= previousEnd }
            return i > 0 ? pairs[i - 1].new + 1 : nil
        }
    }

#endif
