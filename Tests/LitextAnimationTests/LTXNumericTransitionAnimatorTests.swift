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

    @Suite("Damped spring")
    struct LTXDampedSpringTests {
        @Test(arguments: [LTXDampedSpring.bouncy, .smooth, LTXDampedSpring(response: 0.3, dampingRatio: 1.6)])
        func `a spring starts at full displacement and settles within its tolerance`(spring: LTXDampedSpring) {
            #expect(spring.displacement(at: 0) == 1 && spring.displacement(at: -1) == 1)
            let settle = spring.settlingDuration(tolerance: 0.001)
            #expect(settle > 0 && settle < 5)
            #expect((0 ... 50).allSatisfy { abs(spring.displacement(at: settle + Double($0) * 0.02)) <= 0.001 + 1e-9 })
        }

        @Test
        func `the bouncy spring overshoots and the smooth one does not`() {
            let times = stride(from: 0.0, through: 2, by: 0.005)
            #expect((times.map { LTXDampedSpring.bouncy.displacement(at: $0) }.min() ?? 0) < -0.1)
            #expect((times.map { LTXDampedSpring.smooth.displacement(at: $0) }.min() ?? 0) >= 0)
            #expect(LTXDampedSpring.bouncy.displacement(at: 0.12) > 0 && LTXDampedSpring.bouncy.displacement(at: 0.2) < 0)
        }
    }

    @Suite("Glyph matching")
    struct GlyphMatcherTests {
        @Test(arguments: [
            ("1234", "1235", [0, 1, 2, nil] as [Int?]),
            ("99", "100", [nil, nil, nil]),
            ("129", "130", [0, nil, nil]),
            ("New Chat", "Chat", [4, 5, 6, 7]),
        ])
        func `glyph matcher preserves shared digits and words`(old: String, new: String, expected: [Int?]) {
            #expect(GlyphMatcher.match(old: Array(old), new: Array(new)) == expected)
        }

        @Test
        func `matched glyphs stay ordered including greedy fallback`() {
            let pairs = GlyphMatcher.match(old: Array("101"), new: Array("110")).compactMap(\.self)
            #expect(pairs == pairs.sorted() && pairs.count == 2)
            let base = (0 ..< 300).map { $0 % 7 }
            let greedy = GlyphMatcher.match(old: [9] + base + [9], new: [8] + base + [8], limit: 64).compactMap(\.self)
            #expect(greedy == greedy.sorted() && greedy.count == 300)
        }

        @Test
        func `numbers are read through grouping and signs`() {
            #expect(GlyphMatcher.numericValue(of: "1,024 tokens") == 1024 && GlyphMatcher.numericValue(of: "-3.5") == -3.5)
            #expect(GlyphMatcher.numericValue(of: "\u{2212}7") == -7 && GlyphMatcher.numericValue(of: "New Chat") == nil)
            #expect(LTXNumericTransitionAnimator.countsDown(from: "1,024", to: "644"))
            #expect(!LTXNumericTransitionAnimator.countsDown(from: "9", to: "10") && !LTXNumericTransitionAnimator.countsDown(from: "Hello", to: "World"))
        }
    }

    @MainActor
    @Suite("Numeric transition animator")
    struct LTXNumericTransitionAnimatorTests {
        private let size = CGSize(width: 240, height: 60)

        private func animate(_ old: String, _ new: String, configuration: LTXNumericTransitionAnimator.Configuration = .init(), centered: Bool = false, reducedMotion: Bool = false) -> (LTXNumericTransitionAnimator, TextLabel.Layout) {
            let oldL = makeLayout(boldText(old, centered: centered), size: size, realize: true), newL = makeLayout(boldText(new, centered: centered), size: size, realize: true)
            let animator = LTXNumericTransitionAnimator(configuration: configuration)
            animator.animateChange(makeContext(from: oldL, to: newL, prefersReducedMotion: reducedMotion), at: 0)
            return (animator, newL)
        }

        @Test
        func `numeric sprites at rest draw exactly what the label draws`() {
            let (animator, new) = animate("1,024", "1,030", centered: true)
            let expected = renderRGBA(size: size) { new.draw(in: $0) }
            let actual = renderRGBA(size: size) { ctx in
                ctx.translateBy(x: 0, y: new.viewRect(fromLayoutRect: .zero).minY); ctx.scaleBy(x: 1, y: -1)
                ctx.textMatrix = .identity; animator.drawAdditionalContent(in: ctx, at: 30)
            }
            #expect(animator.sprites.count(where: { !$0.isLeaving }) == 5 && animator.sprites.count(where: \.isLeaving) == 2 && expected == actual)
        }

        enum RollCase: Sendable, CaseIterable { case countdown, explicitUp, reducedMotion }

        @Test(arguments: RollCase.allCases)
        func `roll direction and reduced motion configure sprite origins`(mode: RollCase) throws {
            let (animator, _) = animate("10", "9", configuration: mode == .explicitUp ? .init(direction: .up) : .init(), reducedMotion: mode == .reducedMotion)
            if mode == .countdown {
                renderRGBA(size: size) { animator.drawAdditionalContent(in: $0, at: 0) }
            } else {
                _ = animator.advance(to: 0, invalidation: LTXInvalidationContext())
            }
            let arriving = try #require(animator.sprites.first { !$0.isLeaving }), leaving = try #require(animator.sprites.first { $0.isLeaving })
            switch mode {
            case .countdown: #expect(arriving.from.offset.dy > 0 && leaving.to.offset.dy < 0 && arriving.from.scale == 0.4 && arriving.from.alpha == 0)
            case .explicitUp: #expect(arriving.from.offset.dy < 0)
            case .reducedMotion: #expect(arriving.from.offset == .zero && arriving.from.scale == 1 && arriving.from.alpha == 0)
            }
        }

        @Test
        func `the transition settles, finishes cleanly, and its policy allows whole replacements`() {
            let (animator, _) = animate("New Chat", "Chat"), inv = LTXInvalidationContext()
            #expect(animator.advance(to: 0.05, invalidation: inv) && animator.animatingRange == NSRange(location: 0, length: 4))
            #expect(!animator.advance(to: 30, invalidation: inv))
            animator.finish()
            #expect(animator.animatingRange == nil && animator.additionalContentBounds.isNull)

            let ctx = makeContext(from: TextLabel.Layout(attributedString: NSAttributedString(string: "99")), to: TextLabel.Layout(attributedString: NSAttributedString(string: "100")), previousIdentity: "counter", identity: "counter")
            #expect(LTXNumericTransitionAnimator.policy.shouldAnimate(ctx) && !LTXDefaultAnimationPolicy().shouldAnimate(ctx))
        }
    }

#endif
