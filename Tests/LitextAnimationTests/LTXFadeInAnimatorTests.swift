//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if !os(watchOS)

    import CoreGraphics
    import CoreText
    import Foundation
    import Litext
    @testable import LitextAnimation
    import Testing

    @Suite("Fade timing")
    struct LTXFadeTimingTests {
        @Test(arguments: [LTXCubicBezierCurve.easeOut, .easeInOut, .linear])
        func `Bézier curves are monotonic, clamp outside, and match expected shapes`(curve: LTXCubicBezierCurve) {
            #expect(curve.value(at: -1) == 0 && curve.value(at: 0) == 0 && curve.value(at: 1) == 1 && curve.value(at: 2) == 1)
            let values = (0 ... 100).map { curve.value(at: Double($0) / 100) }
            #expect(zip(values, values.dropFirst()).allSatisfy { $1 >= $0 - 1e-9 })
        }

        @Test
        func `curve properties, stagger schedule, and control point clamping behave as expected`() {
            for p in stride(from: 0.05, to: 1, by: 0.05) {
                #expect(abs(LTXCubicBezierCurve.linear.value(at: p) - p) < 1e-5 && LTXCubicBezierCurve.easeOut.value(at: p) > p)
            }
            #expect(abs(LTXCubicBezierCurve.easeInOut.value(at: 0.5) - 0.5) < 1e-5)
            let clamped = LTXCubicBezierCurve(x1: -1, y1: 0, x2: 2, y2: 1)
            #expect(clamped.x1 == 0 && clamped.x2 == 1)
            let schedule = LTXStaggerSchedule(interval: 0.02, maxTotalDelay: 0.2)
            #expect(schedule.interval(forUnitCount: 1) == 0 && schedule.interval(forUnitCount: 5) == 0.02 && abs(schedule.interval(forUnitCount: 101) * 100 - 0.2) < 1e-12)
        }

        @Test(arguments: [(-0.5, 0), (0.0, 0), (0.01, 0), (0.02, 1), (0.5, 16), (0.99, 32), (1.5, 32)])
        func `the alpha quantizer rounds progress to thirty-two levels`(input: Double, expectedLevel: Int) {
            let q = AlphaQuantizer(levels: 32)
            #expect(q.level(for: input) == expectedLevel && q.alpha(forLevel: 16) == 0.5 && q.alpha(forLevel: 40) == 1 && q.alpha(forLevel: -1) == 0)
        }

        @Test(arguments: [
            ("a👩‍💻🇯🇵é", 0, LTXTextUnitGranularity.cluster, [0, 1, 6, 10]),
            ("Hello brave new world", 5, .word, [5, 6, 12, 16]),
        ])
        func `text units segment clusters, words, and thin long ranges`(string: String, location: Int, granularity: LTXTextUnitGranularity, expected: [Int]) {
            let ns = string as NSString
            #expect(TextUnits.starts(in: ns, range: NSRange(location: location, length: ns.length - location), granularity: granularity, maxCount: 48) == expected)
            let thinned = TextUnits.starts(in: String(repeating: "x", count: 1000) as NSString, range: NSRange(location: 0, length: 1000), granularity: .cluster, maxCount: 48)
            #expect(thinned.count == 48 && thinned.first == 0 && thinned == thinned.sorted())
        }
    }

    @MainActor
    @Suite("Fade-in animator")
    struct LTXFadeInAnimatorTests {
        private func animate(_ old: String, _ new: String, animator: LTXFadeInAnimator = LTXFadeInAnimator(), size: CGSize = CGSize(width: 400, height: 100), at time: CFTimeInterval = 0, reducedMotion: Bool = false) -> (LTXFadeInAnimator, TextLabel.Layout) {
            let oldL = makeLayout(boldText(old), size: size), newL = makeLayout(boldText(new), size: size)
            animator.animateChange(makeContext(from: oldL, to: newL, prefersReducedMotion: reducedMotion), at: time)
            return (animator, newL)
        }

        @Test
        func `fade-in staggers units, shifts batches with edits, and finishes cleanly`() throws {
            let (animator, _) = animate("Hello", "Hello world", at: 10)
            #expect(animator.animatingRange == NSRange(location: 5, length: 6))
            let batch = try #require(animator.batches.first)
            #expect(batch.unitStarts == Array(5 ..< 11))
            #expect(animator.level(ofUnit: 0, in: batch, at: 10.1) > animator.level(ofUnit: 5, in: batch, at: 10.1))
            #expect(animator.level(ofUnit: 0, in: batch, at: 10) == 0 && animator.level(ofUnit: 5, in: batch, at: 11) == 32)

            let (shiftAnim, second) = animate("Hello", "Hello world")
            shiftAnim.animateChange(makeContext(from: second, to: makeLayout(boldText(">> Hello world"))), at: 0.05)
            #expect(shiftAnim.batches.map(\.range) == [NSRange(location: 0, length: 3), NSRange(location: 8, length: 6)])
            #expect(try #require(shiftAnim.batches.last).unitStarts.first == 8)
            shiftAnim.finish(); #expect(shiftAnim.animatingRange == nil)
        }

        @Test(arguments: [
            ("An [inline][ref] and", "An inline and more text", NSRange(location: 13, length: 10)),
            ("Total: 12", "Total: 345", NSRange(location: 7, length: 3)),
        ])
        func `rewrites fade only newly introduced text`(old: String, new: String, range: NSRange) {
            #expect(animate(old, new, size: CGSize(width: 800, height: 100)).0.batches.map(\.range) == [range])
        }

        @Test
        func `rewritten text in flight keeps fading where it was`() throws {
            let size = CGSize(width: 800, height: 100)
            let (animator, second) = animate("Hello ", "Hello **wor", size: size)
            let original = try #require(animator.batches.first)
            animator.animateChange(makeContext(from: second, to: makeLayout(boldText("Hello world"), size: size)), at: 0.05)
            #expect(animator.batches.map(\.range) == [NSRange(location: 6, length: 3), NSRange(location: 9, length: 2)])
            let carried = try #require(animator.batches.first)
            #expect(carried.unitStarts == [6, 7, 8])
            #expect([0.06, 0.1, 0.2].allSatisfy { animator.level(ofUnit: 0, in: carried, at: $0) == animator.level(ofUnit: 2, in: original, at: $0) })
        }

        @Test(arguments: [1.0, 0.1])
        func `a fast stream keeps its chunks in order with a bounded lag`(speed: Double) {
            let size = CGSize(width: 2000, height: 200), animator = LTXFadeInAnimator()
            animator.speed = speed
            var previous = makeLayout(boldText(""), size: size), string = "", arrivals: [Double] = []
            let words = ["CTRunDraw", " draws", " each", " stretch", " of", " glyphs", " at", " its", " own", " opacity."]
            for round in 0 ..< 2 {
                for (index, word) in words.enumerated() {
                    string += word
                    let next = makeLayout(boldText(string), size: size), time = Double(round * words.count + index) * 0.033 / speed
                    arrivals.append(time); animator.animateChange(makeContext(from: previous, to: next), at: time); previous = next
                }
            }
            let batches = animator.batches, maxLag = animator.configuration.stagger.maxTotalDelay / speed
            #expect(batches.count == arrivals.count)
            for (index, batch) in batches.enumerated() {
                let lastStart = batch.startTime + Double(batch.unitStarts.count - 1) * batch.interval / speed
                #expect(lastStart - arrivals[index] <= maxLag + 0.02 / speed)
                if index > 0 {
                    let earlier = batches[index - 1]
                    #expect(batch.startTime >= earlier.startTime + Double(earlier.unitStarts.count - 1) * earlier.interval / speed)
                }
            }
        }

        @Test
        func `reduced motion, advancing, fade-up insets, configuration updates, and subclass hooks work`() throws {
            let fadeUp = LTXFadeUpAnimator(rise: 6)
            #expect(fadeUp.overdrawInsets == LTXInsets(top: 0, left: 0, bottom: 6, right: 0) && fadeUp.configuration.duration == 0.4 && LTXFadeInAnimator().overdrawInsets == .zero)
            let rmBatch = try #require(animate("Hello", "Hello world", animator: LTXFadeUpAnimator(), reducedMotion: true).0.batches.first)
            #expect(rmBatch.unitStarts == [5] && rmBatch.rise == 0 && rmBatch.duration <= 0.2)

            let (adv, _) = animate("Hello", "Hello world"), inv = LTXInvalidationContext()
            #expect(adv.advance(to: 0.1, invalidation: inv) && !adv.advance(to: 5, invalidation: inv) && adv.batches.isEmpty && adv.animatingRange == nil)

            let (cfg, _) = animate("Hello", "Hello world", animator: LTXFadeInAnimator(configuration: .init(alphaLevels: 4)))
            let cfgBatch = try #require(cfg.batches.first)
            #expect(cfg.level(ofUnit: 0, in: cfgBatch, at: 10) == 4)
            cfg.configuration.alphaLevels = 8; #expect(cfg.level(ofUnit: 0, in: cfgBatch, at: 10) == 8)

            let counting = CountingFadeAnimator()
            _ = animate("Hello", "Hello world", animator: counting)
            _ = counting.advance(to: 0.05, invalidation: inv); _ = counting.advance(to: 0.1, invalidation: inv); counting.finish()
            #expect(counting.frames == 2 && counting.finishes == 1 && counting.animatingRange == nil)
        }

        @Test
        func `an opaque line draws what the label draws`() {
            let size = CGSize(width: 240, height: 60), (animator, new) = animate("Hello", "Hello world", size: size)
            let routed = AnimatorLayout(attributedString: new.attributedString)
            routed.containerSize = size; routed.animator = animator; routed.time = 30
            let expected = renderRGBA(size: size) { new.draw(in: $0) }, actual = renderRGBA(size: size) { routed.draw(in: $0) }
            #expect(routed.drawnLines == 1 && inkedByteCount(expected) > 0 && expected == actual)
            routed.time = 0
            #expect(renderRGBA(size: size) { routed.draw(in: $0) } != expected)
        }
    }

    @MainActor
    private final class AnimatorLayout: TextLabel.Layout {
        var animator: LTXFadeInAnimator?, time: CFTimeInterval = 0
        private(set) var drawnLines = 0
        override func draw(line: CTLine, at index: Int, in context: CGContext) {
            let r = CTLineGetStringRange(line)
            let animated = LTXAnimatedLine(line: line, index: index, stringRange: NSRange(location: r.location, length: r.length), baselineOrigin: context.textPosition, rect: .null, layout: self)
            if animator?.draw(animated, in: context, at: time) == true {
                drawnLines += 1
            } else {
                super.draw(line: line, at: index, in: context)
            }
        }
    }

    @MainActor
    private final class CountingFadeAnimator: LTXFadeInAnimator {
        private(set) var frames = 0, finishes = 0
        override func advance(to time: CFTimeInterval, invalidation: LTXInvalidationContext) -> Bool {
            frames += 1; return super.advance(to: time, invalidation: invalidation)
        }

        override func finish() {
            finishes += 1; super.finish()
        }
    }

#endif
