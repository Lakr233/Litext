import CoreGraphics
import CoreText
import Foundation
import Litext

#if !os(watchOS)

    /// Spring-driven glyph-by-glyph rolling transition suited to counters and short titles.
    @MainActor
    open class LTXNumericTransitionAnimator: LTXTextAnimator {
        public enum Direction: Sendable, Hashable {
            case up, down, automatic
        }

        public struct Configuration: Sendable, Hashable {
            public var direction: Direction
            public var arrival, departure, slide, fade, scale: LTXDampedSpring
            public var totalStagger: Double
            public var travel, minimumScale: CGFloat

            public init(
                direction: Direction = .automatic, arrival: LTXDampedSpring = .bouncy,
                departure: LTXDampedSpring = LTXDampedSpring(response: 0.36, dampingRatio: 1),
                slide: LTXDampedSpring = LTXDampedSpring(response: 0.42, dampingRatio: 0.82),
                fade: LTXDampedSpring = .smooth, scale: LTXDampedSpring = LTXDampedSpring(response: 0.3, dampingRatio: 0.82),
                totalStagger: Double = 0.2, travel: CGFloat = 1.0 / 3.0, minimumScale: CGFloat = 0.4,
            ) {
                self.direction = direction
                self.arrival = arrival
                self.departure = departure
                self.slide = slide
                self.fade = fade
                self.scale = scale
                self.totalStagger = totalStagger
                self.travel = travel
                self.minimumScale = minimumScale
            }
        }

        /// Policy animating any visible same-identity change, including full replacements.
        public static let policy = LTXClosureAnimationPolicy {
            $0.isInWindow && $0.areAnimationsEnabled && !$0.isIdentityChange
        }

        public final var configuration: Configuration
        public final var speed: Double = 1

        public init(configuration: Configuration = Configuration()) {
            self.configuration = configuration
        }

        struct Glyph {
            let run: CTRun
            let index: CFIndex
            let key: GlyphKey
            var textPosition: CGPoint
            var box: CGRect
        }

        struct GlyphKey: Equatable {
            let glyph: CGGlyph
            let font: CTFont
            static func == (lhs: GlyphKey, rhs: GlyphKey) -> Bool {
                lhs.glyph == rhs.glyph && (lhs.font === rhs.font || CFEqual(lhs.font, rhs.font))
            }
        }

        struct Pose {
            var offset: CGVector
            var alpha, scale: CGFloat
            static let rest = Pose(offset: .zero, alpha: 1, scale: 1)
        }

        struct Sprite {
            var glyph: Glyph
            let isLeaving: Bool
            let changeTime: CFTimeInterval
            let delay, duration: Double
            let from, to: Pose
            let motion: LTXDampedSpring
        }

        private struct Pending {
            let time: CFTimeInterval
            let previousLayout: TextLabel.Layout
            let previousFlip: CGFloat
            let carried: [(glyph: Glyph, pose: Pose)]?
            let leaving: [Sprite]
            let rollsUp, reducedMotion: Bool
        }

        private final var layout: TextLabel.Layout?
        private final var textLength = 0
        private final var pending: Pending?
        private(set) final var sprites: [Sprite] = []
        private final var contentBounds: CGRect = .null

        open func animateChange(_ context: LTXAnimationContext, at time: CFTimeInterval) {
            let rollsUp = configuration.direction == .up
                || (configuration.direction == .automatic && !Self.countsDown(from: context.previousLayout.attributedString.string, to: context.layout.attributedString.string))
            let prev = pending
            let next = Pending(
                time: time, previousLayout: prev?.previousLayout ?? context.previousLayout,
                previousFlip: prev?.previousFlip ?? (context.previousLayout.flipHeight ?? 0),
                carried: prev != nil ? prev?.carried : (sprites.isEmpty ? nil : sprites.compactMap { $0.isLeaving ? nil : ($0.glyph, pose(of: $0, at: time)) }),
                leaving: prev?.leaving ?? sprites.filter(\.isLeaving),
                rollsUp: rollsUp, reducedMotion: context.prefersReducedMotion,
            )
            pending = next
            layout = context.layout
            textLength = context.change.length
            sprites = []
            contentBounds = Self.provisionalBounds(of: next.previousLayout)
        }

        open func advance(to time: CFTimeInterval, invalidation: LTXInvalidationContext) -> Bool {
            resolvePendingIfReady()
            invalidation.invalidateAll()
            guard pending == nil else { return true }
            sprites.removeAll { $0.isLeaving && elapsed(of: $0, at: time) > 0 && pose(of: $0, at: time).alpha < 0.01 }
            return sprites.contains { elapsed(of: $0, at: time) < $0.duration }
        }

        open var animatingRange: NSRange? {
            pending != nil || !sprites.isEmpty ? (textLength > 0 ? NSRange(location: 0, length: textLength) : nil) : nil
        }

        open var additionalContentBounds: CGRect {
            contentBounds
        }

        open func draw(_: LTXAnimatedLine, in _: CGContext, at _: CFTimeInterval) -> Bool {
            resolvePendingIfReady()
            return pending == nil
        }

        open func drawAdditionalContent(in context: CGContext, at time: CFTimeInterval) {
            resolvePendingIfReady()
            guard pending == nil else { return }
            for sprite in sprites {
                let pose = pose(of: sprite, at: time)
                guard pose.alpha > 0.004, pose.scale > 0.01 else { continue }
                let box = sprite.glyph.box
                context.saveGState()
                context.setAlpha(pose.alpha)
                context.translateBy(x: box.midX + pose.offset.dx, y: box.midY + pose.offset.dy)
                context.scaleBy(x: pose.scale, y: pose.scale)
                context.translateBy(x: -box.midX, y: -box.midY)
                context.textPosition = sprite.glyph.textPosition
                CTRunDraw(sprite.glyph.run, context, CFRange(location: sprite.glyph.index, length: 1))
                context.restoreGState()
            }
        }

        open func finish() {
            pending = nil
            sprites = []
            layout = nil
            contentBounds = .null
        }

        private final func elapsed(of sprite: Sprite, at time: CFTimeInterval) -> Double {
            (time - sprite.changeTime) * speed - sprite.delay
        }

        final func pose(of sprite: Sprite, at time: CFTimeInterval) -> Pose {
            let elapsed = elapsed(of: sprite, at: time)
            guard elapsed > 0 else { return sprite.from }
            guard elapsed < sprite.duration else { return sprite.to }
            let motion = CGFloat(sprite.motion.progress(at: elapsed)), fade = CGFloat(configuration.fade.progress(at: elapsed)), scale = CGFloat(configuration.scale.progress(at: elapsed))
            return Pose(
                offset: CGVector(dx: sprite.from.offset.dx + (sprite.to.offset.dx - sprite.from.offset.dx) * motion, dy: sprite.from.offset.dy + (sprite.to.offset.dy - sprite.from.offset.dy) * motion),
                alpha: min(max(sprite.from.alpha + (sprite.to.alpha - sprite.from.alpha) * fade, 0), 1),
                scale: max(sprite.from.scale + (sprite.to.scale - sprite.from.scale) * scale, 0),
            )
        }

        private final func resolvePendingIfReady() {
            guard let pending, let layout else { return }
            let lines = layout.layoutLines
            guard textLength == 0 || !lines.isEmpty else { return }
            self.pending = nil

            let shift = (layout.flipHeight ?? 0) - pending.previousFlip
            let old: [(glyph: Glyph, pose: Pose)] = pending.carried?.map { (Self.shifted($0.glyph, by: shift), $0.pose) }
                ?? Self.glyphs(in: pending.previousLayout.layoutLines, shift: shift).map { ($0, .rest) }
            let new = Self.glyphs(in: lines, shift: 0)
            let matches = GlyphMatcher.match(old: old.map(\.glyph.key), new: new.map(\.key))
            let matchedOld = Set(matches.compactMap(\.self))
            let leavingIndices = old.indices.filter { !matchedOld.contains($0) }.sorted { old[$0].glyph.box.minX < old[$1].glyph.box.minX }
            let arrivingCount = matches.count(where: { $0 == nil })

            let reduced = pending.reducedMotion, below: CGFloat = pending.rollsUp ? -1 : 1
            let step = reduced ? 0 : configuration.totalStagger / Double(max(arrivingCount, leavingIndices.count, 1))
            let minimumScale = reduced ? 1 : configuration.minimumScale, travelFraction = reduced ? 0 : configuration.travel

            let settle: (LTXDampedSpring) -> Double = { $0.settlingDuration(tolerance: 0.002) }
            let base = max(settle(configuration.fade), settle(configuration.scale))
            let slideDur = max(settle(configuration.slide), base), arrivalDur = max(settle(configuration.arrival), base), departureDur = max(settle(configuration.departure), base)

            var result: [Sprite] = []
            result.reserveCapacity(new.count + leavingIndices.count + pending.leaving.count)
            var arrivalRank = 0
            for (index, glyph) in new.enumerated() {
                if let oldIndex = matches[index] {
                    let prev = old[oldIndex]
                    let offset = reduced ? CGVector.zero : CGVector(dx: prev.glyph.box.minX + prev.pose.offset.dx - glyph.box.minX, dy: prev.glyph.box.minY + prev.pose.offset.dy - glyph.box.minY)
                    result.append(Sprite(glyph: glyph, isLeaving: false, changeTime: pending.time, delay: 0, duration: slideDur, from: Pose(offset: offset, alpha: prev.pose.alpha, scale: prev.pose.scale), to: .rest, motion: configuration.slide))
                } else {
                    let from = Pose(offset: CGVector(dx: 0, dy: below * glyph.box.height * travelFraction), alpha: 0, scale: minimumScale)
                    result.append(Sprite(glyph: glyph, isLeaving: false, changeTime: pending.time, delay: Double(arrivalRank) * step, duration: arrivalDur, from: from, to: .rest, motion: configuration.arrival))
                    arrivalRank += 1
                }
            }
            for (rank, oldIndex) in leavingIndices.enumerated() {
                let prev = old[oldIndex]
                let to = Pose(offset: CGVector(dx: prev.pose.offset.dx, dy: -below * prev.glyph.box.height * travelFraction), alpha: 0, scale: minimumScale)
                result.append(Sprite(glyph: prev.glyph, isLeaving: true, changeTime: pending.time, delay: Double(rank) * step, duration: departureDur, from: prev.pose, to: to, motion: configuration.departure))
            }
            for var sprite in pending.leaving {
                sprite.glyph = Self.shifted(sprite.glyph, by: shift)
                result.append(sprite)
            }
            sprites = result
            contentBounds = bounds(of: result, in: layout)
        }

        private final func bounds(of sprites: [Sprite], in layout: TextLabel.Layout) -> CGRect {
            var union = CGRect.null
            for sprite in sprites {
                let box = sprite.glyph.box
                union = union.union(box.offsetBy(dx: sprite.from.offset.dx, dy: sprite.from.offset.dy))
                union = union.union(box.offsetBy(dx: sprite.to.offset.dx, dy: sprite.to.offset.dy))
                union = union.union(box.insetBy(dx: -2, dy: -box.height * configuration.travel * 0.5))
            }
            return union.isNull ? .null : layout.viewRect(fromLayoutRect: union).insetBy(dx: -4, dy: -4)
        }

        static func glyphs(in lines: [TextLabel.LayoutLine], shift: CGFloat) -> [Glyph] {
            var result: [Glyph] = []
            for line in lines {
                let origin = CGPoint(x: line.baselineOrigin.x, y: line.baselineOrigin.y + shift)
                for run in CTLineGetGlyphRuns(line.line) as! [CTRun] {
                    let count = CTRunGetGlyphCount(run)
                    guard count > 0, let fontValue = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] else { continue }
                    let font = fontValue as! CTFont, ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
                    var glyphs = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count), advances = [CGSize](repeating: .zero, count: count)
                    let all = CFRange(location: 0, length: count)
                    CTRunGetGlyphs(run, all, &glyphs)
                    CTRunGetPositions(run, all, &positions)
                    CTRunGetAdvances(run, all, &advances)
                    for i in 0 ..< count {
                        result.append(Glyph(
                            run: run, index: i, key: GlyphKey(glyph: glyphs[i], font: font), textPosition: origin,
                            box: CGRect(x: origin.x + positions[i].x, y: origin.y + positions[i].y - descent, width: advances[i].width, height: ascent + descent),
                        ))
                    }
                }
            }
            return result
        }

        private static func shifted(_ glyph: Glyph, by shift: CGFloat) -> Glyph {
            guard shift != 0 else { return glyph }
            var glyph = glyph
            glyph.textPosition.y += shift
            glyph.box.origin.y += shift
            return glyph
        }

        private static func provisionalBounds(of layout: TextLabel.Layout) -> CGRect {
            let union = layout.layoutLines.reduce(CGRect.null) { $0.union(layout.viewRect(fromLayoutRect: $1.rect)) }
            return union.isNull ? .null : union.insetBy(dx: -4, dy: -union.height / 2)
        }

        nonisolated static func countsDown(from previous: String, to current: String) -> Bool {
            guard let old = GlyphMatcher.numericValue(of: previous), let new = GlyphMatcher.numericValue(of: current) else { return false }
            return new < old
        }
    }

    /// LCS-based glyph matcher and numeric-value parser for transition pairing and direction detection.
    enum GlyphMatcher {
        static func match<Key: Equatable>(old: [Key], new: [Key], limit: Int = 192) -> [Int?] {
            var result = [Int?](repeating: nil, count: new.count), prefix = 0, suffix = 0
            while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] {
                result[prefix] = prefix
                prefix += 1
            }
            while suffix < old.count - prefix, suffix < new.count - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
                result[new.count - 1 - suffix] = old.count - 1 - suffix
                suffix += 1
            }
            let oldMid = prefix ..< old.count - suffix, newMid = prefix ..< new.count - suffix
            guard !oldMid.isEmpty, !newMid.isEmpty else { return result }

            if oldMid.count > limit, newMid.count > limit {
                var next = oldMid.lowerBound
                for index in newMid {
                    guard let found = old[next ..< oldMid.upperBound].firstIndex(of: new[index]) else { continue }
                    result[index] = found
                    next = found + 1
                }
                return result
            }

            let columns = newMid.count + 1
            var lengths = [Int32](repeating: 0, count: (oldMid.count + 1) * columns)
            for i in stride(from: oldMid.count - 1, through: 0, by: -1) {
                for j in stride(from: newMid.count - 1, through: 0, by: -1) {
                    lengths[i * columns + j] = old[oldMid.lowerBound + i] == new[newMid.lowerBound + j]
                        ? lengths[(i + 1) * columns + j + 1] + 1
                        : max(lengths[(i + 1) * columns + j], lengths[i * columns + j + 1])
                }
            }
            var i = 0, j = 0
            while i < oldMid.count, j < newMid.count {
                if old[oldMid.lowerBound + i] == new[newMid.lowerBound + j] {
                    result[newMid.lowerBound + j] = oldMid.lowerBound + i
                    (i, j) = (i + 1, j + 1)
                } else {
                    (i, j) = lengths[(i + 1) * columns + j] >= lengths[i * columns + j + 1] ? (i + 1, j) : (i, j + 1)
                }
            }
            return result
        }

        static func numericValue(of string: String) -> Double? {
            var digits = "", sawDigit = false, sawPoint = false
            for character in string {
                if character.isASCII, character.isNumber {
                    digits.append(character)
                    sawDigit = true
                } else if character == ".", sawDigit, !sawPoint {
                    digits.append(character)
                    sawPoint = true
                } else if character == "-" || character == "\u{2212}", !sawDigit, digits.isEmpty {
                    digits.append("-")
                }
            }
            return sawDigit ? Double(digits) : nil
        }
    }

#endif
