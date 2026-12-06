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

        @Test
        func `setTextLayout and setPreparedLayout obey both true and false animation policy outcomes`() {
            let animator = RecordingAnimator()
            let window = makeWindow()
            let label = makeLabel("Base message", animator: animator)
            var allowAnimation = true
            var policyCalls = 0
            label.animationPolicy = LTXClosureAnimationPolicy { _ in
                policyCalls += 1
                return allowAnimation
            }
            addToWindow(label, window)

            // 1. setTextLayout(animated: true) with policy == true starts animating.
            let step1Text = text("Base message + step 1 via setTextLayout")
            let step1Layout = TextLabel.Layout(attributedString: step1Text)
            _ = step1Layout.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
            allowAnimation = true
            label.setTextLayout(step1Layout, animated: true)
            performLayoutPass(label)
            #expect(policyCalls == 1)
            #expect(label.isAnimating)
            #expect(animator.contexts.count == 1)
            #expect(animator.contexts.last?.change.hasInsertion == true)
            #expect(label.textLayout is LTXAnimatableTextLayout)

            // 2. setTextLayout(animated: true) with policy == false declines and finishes active animation.
            let step2Text = text("Base message + step 1 via setTextLayout + step 2 declined")
            let step2Layout = TextLabel.Layout(attributedString: step2Text)
            _ = step2Layout.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
            let finishBeforeStep2 = animator.finishCount
            allowAnimation = false
            label.setTextLayout(step2Layout, animated: true)
            performLayoutPass(label)
            #expect(policyCalls == 2)
            #expect(!label.isAnimating)
            #expect(animator.contexts.count == 1)
            #expect(animator.finishCount == finishBeforeStep2 + 1)
            #expect(label.textLayout is LTXAnimatableTextLayout)

            // 3. setPreparedLayout(animated: true) with policy == true starts animating.
            let step3Text = text("Base message + step 1 via setTextLayout + step 2 declined + step 3 prepared")
            let step3Prepared = TextLabel.PreparedLayout.prepare(attributedString: step3Text, fittingWidth: 320)
            allowAnimation = true
            label.setPreparedLayout(step3Prepared, animated: true)
            performLayoutPass(label)
            #expect(policyCalls == 3)
            #expect(label.isAnimating)
            #expect(animator.contexts.count == 2)
            #expect(animator.contexts.last?.change.hasInsertion == true)
            #expect(!label.animationRegion.isNull)

            // 4. setPreparedLayout(animated: true) with policy == false declines and finishes active animation.
            let step4Text = text("Completely replaced prepared bubble with policy false")
            let step4Prepared = TextLabel.PreparedLayout.prepare(attributedString: step4Text, fittingWidth: 320)
            let finishBeforeStep4 = animator.finishCount
            allowAnimation = false
            label.setPreparedLayout(step4Prepared, animated: true)
            performLayoutPass(label)
            #expect(policyCalls == 4)
            #expect(!label.isAnimating)
            #expect(animator.contexts.count == 2)
            #expect(animator.finishCount == finishBeforeStep4 + 1)

            // Verify final rendered pixels match a fresh plain TextLabelView.
            let plain = TextLabelView(attributedText: step4Text)
            plain.frame = label.frame
            performLayoutPass(plain)
            #expect(renderedBytes(label) == renderedBytes(plain))
        }

        @Test
        func `non-animating setTextLayout and setPreparedLayout finish active animations without consulting policy`() {
            let animator = RecordingAnimator()
            let window = makeWindow()
            let label = makeLabel("Streaming", animator: animator)
            var policyCalls = 0
            label.animationPolicy = LTXClosureAnimationPolicy { _ in
                policyCalls += 1
                return true
            }
            addToWindow(label, window)

            // Start an animation first.
            label.attributedText = text("Streaming chunk 1")
            performLayoutPass(label)
            #expect(label.isAnimating)
            #expect(policyCalls == 1)

            // setTextLayout(animated: false) interrupts animation and skips policy.
            let recycledLayout = TextLabel.Layout(attributedString: text("Recycled row via setTextLayout"))
            let finishBeforeLayout = animator.finishCount
            label.setTextLayout(recycledLayout, animated: false)
            performLayoutPass(label)
            #expect(policyCalls == 1)
            #expect(!label.isAnimating)
            #expect(animator.finishCount == finishBeforeLayout + 1)

            // Start another animation, then interrupt via setPreparedLayout(animated: false).
            label.attributedText = text("Recycled row via setTextLayout + more")
            performLayoutPass(label)
            #expect(label.isAnimating)
            #expect(policyCalls == 2)

            let recycledPrepared = TextLabel.PreparedLayout.prepare(
                attributedString: text("Recycled row via setPreparedLayout"),
                fittingWidth: 320,
            )
            let finishBeforePrepared = animator.finishCount
            label.setPreparedLayout(recycledPrepared, animated: false)
            performLayoutPass(label)
            #expect(policyCalls == 2)
            #expect(!label.isAnimating)
            #expect(animator.finishCount == finishBeforePrepared + 1)

            // Start another animation, then pass equal text with setPreparedLayout(animated: false):
            // must still finish the active animation immediately without consulting policy.
            let sameText = text("Recycled row via setPreparedLayout + streaming")
            label.attributedText = sameText
            performLayoutPass(label)
            #expect(label.isAnimating)
            #expect(policyCalls == 3)

            let samePrepared = TextLabel.PreparedLayout.prepare(attributedString: sameText, fittingWidth: 320)
            let finishBeforeSame = animator.finishCount
            label.setPreparedLayout(samePrepared, animated: false)
            #expect(policyCalls == 3)
            #expect(!label.isAnimating)
            #expect(animator.finishCount == finishBeforeSame + 1)
        }

        @Test
        func `animatable label with PreparedLayout containing attachment and link releases cleanly`() {
            weak var weakLabel: LTXAnimatableLabel?
            weak var weakAnimator: RecordingAnimator?
            weak var weakPrepared: TextLabel.PreparedLayout?
            weak var weakAttachment: TextLabel.Attachment?
            weak var weakAttachmentView: PlatformView?
            let window = makeWindow()

            autoreleasepool {
                let animator = RecordingAnimator()
                let label = makeLabel("Start", animator: animator)
                label.animationPolicy = LTXClosureAnimationPolicy { _ in true }
                addToWindow(label, window)

                let attachmentView = PlatformView(frame: CGRect(x: 0, y: 0, width: 20, height: 16))
                let attachment = TextLabel.Attachment(size: CGSize(width: 20, height: 16), view: attachmentView)
                let doc = NSMutableAttributedString(attributedString: text("Start with "))
                doc.append(NSAttributedString(
                    string: "link",
                    attributes: [
                        .font: PlatformFont.systemFont(ofSize: 16),
                        .link: URL(string: "https://example.com/anim-mem")!,
                    ],
                ))
                doc.append(NSAttributedString(string: " ", attributes: [.font: PlatformFont.systemFont(ofSize: 16)]))
                doc.append(attachment.attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16)]))

                let prepared = TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: 320)
                label.setPreparedLayout(prepared, animated: true)
                performLayoutPass(label)
                #expect(label.isAnimating)
                label.finishAnimations()
                #expect(!label.isAnimating)

                weakLabel = label
                weakAnimator = animator
                weakPrepared = prepared
                weakAttachment = attachment
                weakAttachmentView = attachmentView
                label.removeFromSuperview()
            }

            evictCoreTextLastTypesetAttributes()
            #expect(weakLabel == nil)
            #expect(weakAnimator == nil)
            #expect(weakPrepared == nil)
            #expect(weakAttachment == nil)
            #expect(weakAttachmentView == nil)
        }
    }

#endif
