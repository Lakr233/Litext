//
//  Created by Litext Team.
//  Copyright (c) 2026 Litext Team. All rights reserved.
//

#if !os(watchOS)

    import Foundation
    import Litext
    @testable import LitextAnimation
    import Testing

    @MainActor
    @Suite("Animatable label prebuilt layout and fast paths")
    struct LTXAnimatableLabelPrebuiltTests {
        @Test
        func `setTextLayout and setPreparedLayout preserve animation routing and skip policy when animated is false`() {
            let animator = RecordingAnimator()
            let window = makeWindow()
            let label = makeLabel("Initial", animator: animator)
            var policyCalls = 0
            label.animationPolicy = LTXClosureAnimationPolicy { _ in
                policyCalls += 1
                return true
            }
            addToWindow(label, window)

            let firstDoc = text("First prebuilt bubble with 中文混排 and multiple words.")
            let prebuilt = TextLabel.Layout(attributedString: firstDoc)
            _ = prebuilt.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))

            label.setTextLayout(prebuilt, animated: false)
            performLayoutPass(label)
            #expect(policyCalls == 0)
            #expect(!label.isAnimating)
            #expect(label.textLayout is LTXAnimatableTextLayout)

            let secondDoc = text("Second prepared bubble with 中文混排 and inline code.")
            let prepared = TextLabel.PreparedLayout.prepare(attributedString: secondDoc, fittingWidth: 320)
            label.setPreparedLayout(prepared, animated: false)
            performLayoutPass(label)
            #expect(policyCalls == 0)
            #expect(!label.isAnimating)
            #expect(label.textLayout is LTXAnimatableTextLayout)

            // Subsequent animated update still routes lines through LTXAnimatableTextLayout.
            let thirdDoc = text("Second prepared bubble with 中文混排 and inline code. More text!")
            let preparedThird = TextLabel.PreparedLayout.prepare(attributedString: thirdDoc, fittingWidth: 320)
            label.setPreparedLayout(preparedThird, animated: true)
            performLayoutPass(label)
            #expect(policyCalls == 1)
            #expect(label.isAnimating)
            #expect(label.textLayout is LTXAnimatableTextLayout)
            #expect(!label.animationRegion.isNull)

            let plain = TextLabelView(attributedText: thirdDoc)
            plain.frame = label.frame
            performLayoutPass(plain)
            label.finishAnimations()
            #expect(renderedBytes(label) == renderedBytes(plain))
        }

        @Test
        func `declining closure policy skips animation and releases label cleanly`() {
            weak var weakLabel: LTXAnimatableLabel?
            weak var weakAnimator: RecordingAnimator?
            let window = makeWindow()

            autoreleasepool {
                let animator = RecordingAnimator()
                let label = makeLabel("First", animator: animator)
                var policyCalls = 0
                label.animationPolicy = LTXClosureAnimationPolicy { _ in
                    policyCalls += 1
                    return false
                }
                addToWindow(label, window)

                label.attributedText = text("Second message without animation")
                performLayoutPass(label)
                #expect(policyCalls == 1)
                #expect(!label.isAnimating)
                #expect(animator.contexts.isEmpty)

                // Verify accepting policy snapshots prefersReducedMotion at change time
                // without creating a retain cycle back to the label.
                label.animationPolicy = LTXClosureAnimationPolicy { _ in true }
                label.reducedMotionOverride = true
                label.attributedText = text("Second message without animation and more")
                label.reducedMotionOverride = false
                #expect(animator.contexts.last?.prefersReducedMotion == true)

                weakLabel = label
                weakAnimator = animator
                label.removeFromSuperview()
            }

            evictCoreTextLastTypesetAttributes()
            #expect(weakLabel == nil)
            #expect(weakAnimator == nil)
        }

        @Test
        func `default policy fast path handles identity change and off-window without animating`() {
            let animator = RecordingAnimator()
            let window = makeWindow()
            let label = makeLabel(animator: animator)
            label.animationIdentity = "A"
            addToWindow(label, window)

            // Gaining an identity does not animate.
            label.attributedText = text("Bubble A")
            #expect(!label.isAnimating)
            #expect(animator.contexts.isEmpty)

            // Same identity append animates.
            label.attributedText = text("Bubble A streamed")
            #expect(label.isAnimating)
            #expect(animator.contexts.count == 1)

            // Identity change declines and finishes active animation immediately.
            label.animationIdentity = "B"
            label.attributedText = text("Bubble B recycled")
            #expect(!label.isAnimating)
            #expect(animator.contexts.count == 1)

            // Off-window append declines.
            label.removeFromSuperview()
            label.attributedText = text("Bubble B recycled offscreen")
            #expect(!label.isAnimating)
            #expect(animator.contexts.count == 1)
        }
    }

#endif
