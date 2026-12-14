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
        private func apply(_ doc: NSAttributedString, to label: LTXAnimatableLabel, prepared: Bool, animated: Bool, measure: Bool = true) {
            if prepared {
                label.setPreparedLayout(.prepare(attributedString: doc, fittingWidth: 320), animated: animated)
            } else {
                let layout = TextLabel.Layout(attributedString: doc)
                _ = measure ? layout.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)) : .zero
                label.setTextLayout(layout, animated: animated)
            }
        }

        private func expectReleased(_ body: (TestWindow) -> [AnyObject]) {
            let window = makeWindow()
            let refs = autoreleasepool { body(window).map(WeakBox.init) }
            evictCoreTextLastTypesetAttributes()
            #expect(refs.allSatisfy { $0.value == nil })
        }

        @Test
        func `setTextLayout and setPreparedLayout preserve animation routing and skip policy when animated is false`() {
            let host = makeHostedLabel("Initial")
            var policyCalls = 0
            host.label.animationPolicy = LTXClosureAnimationPolicy { _ in policyCalls += 1; return true }

            for (string, prepared) in [
                ("First prebuilt bubble with 中文混排 and multiple words.", false),
                ("Second prepared bubble with 中文混排 and inline code.", true),
            ] {
                apply(text(string), to: host.label, prepared: prepared, animated: false); performLayoutPass(host.label)
                #expect(policyCalls == 0 && !host.label.isAnimating && host.label.textLayout is LTXAnimatableTextLayout)
            }

            let thirdDoc = text("Second prepared bubble with 中文混排 and inline code. More text!")
            apply(thirdDoc, to: host.label, prepared: true, animated: true); performLayoutPass(host.label)
            #expect(policyCalls == 1 && host.label.isAnimating && host.label.textLayout is LTXAnimatableTextLayout && !host.label.animationRegion.isNull)

            let plain = makePlainLabel(thirdDoc, frame: host.label.frame)
            host.label.finishAnimations()
            #expect(renderedBytes(host.label) == renderedBytes(plain))
        }

        @Test
        func `declining closure policy skips animation and releases label cleanly`() {
            expectReleased { window in
                let animator = RecordingAnimator(), label = makeLabel("First", animator: animator)
                var policyCalls = 0
                label.animationPolicy = LTXClosureAnimationPolicy { _ in policyCalls += 1; return false }
                addToWindow(label, window)

                label.attributedText = text("Second message without animation"); performLayoutPass(label)
                #expect(policyCalls == 1 && !label.isAnimating && animator.contexts.isEmpty)

                // Accepting policy snapshots prefersReducedMotion at change time without retaining the label.
                label.animationPolicy = LTXClosureAnimationPolicy { _ in true }
                label.reducedMotionOverride = true
                label.attributedText = text("Second message without animation and more")
                label.reducedMotionOverride = false
                #expect(animator.contexts.last?.prefersReducedMotion == true)

                label.removeFromSuperview()
                return [label, animator]
            }
        }

        @Test
        func `default policy fast path handles identity change and off-window without animating`() {
            let animator = RecordingAnimator(), window = makeWindow(), label = makeLabel(animator: animator)
            label.animationIdentity = "A"; addToWindow(label, window)

            label.attributedText = text("Bubble A")
            #expect(!label.isAnimating && animator.contexts.isEmpty)

            label.attributedText = text("Bubble A streamed")
            #expect(label.isAnimating && animator.contexts.count == 1)

            label.animationIdentity = "B"; label.attributedText = text("Bubble B recycled")
            #expect(!label.isAnimating && animator.contexts.count == 1)

            label.removeFromSuperview(); label.attributedText = text("Bubble B recycled offscreen")
            #expect(!label.isAnimating && animator.contexts.count == 1)
        }

        @Test
        func `setTextLayout and setPreparedLayout obey both true and false animation policy outcomes`() throws {
            let host = makeHostedLabel("Base message")
            var policyCalls = 0, expectedContexts = 0

            let steps = [
                ("Base message + step 1 via setTextLayout", false, true),
                ("Base message + step 1 via setTextLayout + step 2 declined", false, false),
                ("Base message + step 1 via setTextLayout + step 2 declined + step 3 prepared", true, true),
                ("Completely replaced prepared bubble with policy false", true, false),
            ]
            for (index, (string, prepared, allow)) in steps.enumerated() {
                let finishBefore = host.animator.finishCount
                host.label.animationPolicy = LTXClosureAnimationPolicy { _ in policyCalls += 1; return allow }
                apply(text(string), to: host.label, prepared: prepared, animated: true); performLayoutPass(host.label)
                expectedContexts += allow ? 1 : 0
                #expect(policyCalls == index + 1 && host.label.isAnimating == allow && host.animator.contexts.count == expectedContexts)
                #expect(allow ? host.animator.contexts.last?.change.hasInsertion == true : host.animator.finishCount == finishBefore + 1)
                #expect(prepared ? (!allow || !host.label.animationRegion.isNull) : host.label.textLayout is LTXAnimatableTextLayout)
            }
            let plain = try makePlainLabel(text(#require(steps.last?.0)), frame: host.label.frame)
            #expect(renderedBytes(host.label) == renderedBytes(plain))
        }

        @Test
        func `non-animating setTextLayout and setPreparedLayout finish active animations without consulting policy`() {
            let host = makeHostedLabel("Streaming")
            var policyCalls = 0
            host.label.animationPolicy = LTXClosureAnimationPolicy { _ in policyCalls += 1; return true }

            let cases = [
                ("Streaming chunk 1", "Recycled row via setTextLayout", false, false, true),
                ("Recycled row via setTextLayout + more", "Recycled row via setPreparedLayout", true, true, true),
                ("Recycled row via setPreparedLayout + streaming", "Recycled row via setPreparedLayout + streaming", true, true, false),
            ]
            for (index, (streamed, replacement, prepared, measure, layoutPass)) in cases.enumerated() {
                let streamedDoc = text(streamed)
                host.label.attributedText = streamedDoc; performLayoutPass(host.label)
                #expect(host.label.isAnimating && policyCalls == index + 1)

                let finishBefore = host.animator.finishCount
                apply(replacement == streamed ? streamedDoc : text(replacement), to: host.label, prepared: prepared, animated: false, measure: measure)
                if layoutPass {
                    performLayoutPass(host.label)
                }
                #expect(policyCalls == index + 1 && !host.label.isAnimating && host.animator.finishCount == finishBefore + 1)
            }
        }

        @Test
        func `animatable label with PreparedLayout containing attachment and link releases cleanly`() {
            expectReleased { window in
                let animator = RecordingAnimator(), label = makeLabel("Start", animator: animator)
                label.animationPolicy = LTXClosureAnimationPolicy { _ in true }
                addToWindow(label, window)

                let font = PlatformFont.systemFont(ofSize: 16), size = CGSize(width: 20, height: 16)
                let attachmentView = PlatformView(frame: CGRect(origin: .zero, size: size))
                let attachment = TextLabel.Attachment(size: size, view: attachmentView)
                let doc = NSMutableAttributedString(attributedString: text("Start with "))
                doc.append(NSAttributedString(string: "link", attributes: [.font: font, .link: URL(string: "https://example.com/anim-mem")!]))
                doc.append(NSAttributedString(string: " ", attributes: [.font: font]))
                doc.append(attachment.attributedString(attributes: [.font: font]))

                let prepared = TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: 320)
                label.setPreparedLayout(prepared, animated: true); performLayoutPass(label)
                #expect(label.isAnimating)
                label.finishAnimations(); #expect(!label.isAnimating)
                label.removeFromSuperview()
                return [label, animator, prepared, attachment, attachmentView]
            }
        }
    }

#endif
