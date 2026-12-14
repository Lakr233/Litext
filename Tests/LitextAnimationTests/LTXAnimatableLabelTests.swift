//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if !os(watchOS)

    import CoreText
    import DisplayLink
    import Foundation
    import Litext
    @testable import LitextAnimation
    import Testing

    #if canImport(UIKit)
        import UIKit
    #elseif canImport(AppKit)
        import AppKit
    #endif

    @MainActor
    @Suite("Animatable label")
    struct LTXAnimatableLabelTests {
        // MARK: - Idle and lifetime

        @Test(arguments: [false, true])
        func `an idle label draws exactly like TextLabelView`(withAnimator: Bool) {
            let label: LTXAnimatableLabel, window: TestWindow?
            if withAnimator {
                let host = makeHostedLabel("Paragraph")
                host.set(paragraphs); host.tick(200)
                #expect(!host.label.isAnimating)
                label = host.label; window = host.window
            } else {
                label = makeLabel(paragraphs); window = nil
            }
            let expected = renderedBytes(makePlainLabel(text(paragraphs), frame: label.frame, window: window))
            #expect(inkedByteCount(expected) > 0 && renderedBytes(label) == expected)
        }

        @Test
        func `idle label has no display link or extra views and minimal animator works`() {
            let host = makeHostedLabel()
            let plain = makePlainLabel(text("Hello"), frame: host.label.frame, window: host.window)
            #expect(host.label.displayLink == nil && !host.label.isAnimating && host.label.animationLayer == nil)
            #expect(host.label.subviews.count == plain.subviews.count)
            #expect(hostLayer(host.label).sublayers?.count == hostLayer(plain).sublayers?.count)
            #expect(makeLabel(animator: MinimalAnimator()).animator?.overdrawInsets == .zero)
        }

        @Test
        func `display link binds, persists across streamed changes, updates frame rate, and releases at end`() throws {
            let host = makeHostedLabel(), idleSubviews = host.label.subviews.count
            host.label.attributedText = text("Hello, wor")
            #expect(host.label.isAnimating)
            weak let link = host.label.displayLink
            do {
                let strongLink = try #require(link)
                #expect(strongLink.preferredFrameRateRange == host.label.preferredFrameRateRange)
                #expect(host.label.subviews.count == idleSubviews + 1 && host.animator.contexts.count == 1 && host.animator.changeTimes == [100])

                let range = DisplayLinkFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                host.label.preferredFrameRateRange = range
                #expect(strongLink.preferredFrameRateRange == range)

                host.label.attributedText = text("Hello, world")
                #expect(host.label.displayLink === strongLink && host.label.subviews.count == idleSubviews + 1 && host.animator.contexts.last?.wasAnimating == true)
            }
            host.tick(100.5); #expect(host.label.isAnimating)
            host.tick(101.5)
            #expect(host.animator.advanceTimes == [100.5, 101.5] && !host.label.isAnimating && host.label.displayLink == nil)
            #expect(link == nil && host.label.subviews.count == idleSubviews && host.animator.finishCount == 0)
        }

        // MARK: - Finishing, identity, and policy

        enum StopTrigger: Sendable, CaseIterable {
            case finishAnimations, leaveWindow, declinedChange, replaceAnimator, enableReducedMotion
        }

        @Test(arguments: StopTrigger.allCases)
        func `stopping triggers finish the animator and release the link`(trigger: StopTrigger) {
            let host = makeHostedLabel(), idleSubviews = host.label.subviews.count
            host.label.attributedText = text("Hello, world")
            #expect(host.label.isAnimating)
            switch trigger {
            case .finishAnimations:
                host.label.finishAnimations(); #expect(host.label.subviews.count == idleSubviews); host.label.finishAnimations()
            case .leaveWindow: host.label.removeFromSuperview()
            case .declinedChange: host.label.attributedText = text("Goodbye"); #expect(host.animator.contexts.count == 1)
            case .replaceAnimator: host.label.animator = RecordingAnimator()
            case .enableReducedMotion:
                #expect(host.animator.contexts.last?.prefersReducedMotion == false)
                host.label.reducedMotionStatusDidChange(); #expect(host.label.isAnimating)
                host.label.reducedMotionOverride = true; host.label.reducedMotionStatusDidChange()
            }
            #expect(host.animator.finishCount == 1 && !host.label.isAnimating && host.label.displayLink == nil)
        }

        @Test
        func `a new identity finishes the animations and shows the next text at once`() {
            let host = makeHostedLabel()
            host.label.animationIdentity = "first"
            host.label.attributedText = text("Hi"); #expect(!host.label.isAnimating)
            host.label.attributedText = text("Hi, world"); #expect(host.label.isAnimating)
            host.label.animationIdentity = "second"; #expect(host.animator.finishCount == 1 && !host.label.isAnimating)
            host.label.attributedText = text("Another message"); #expect(host.animator.contexts.count == 1 && !host.label.isAnimating)
            host.label.attributedText = text("Another message, streamed")
            #expect(host.animator.contexts.count == 2 && host.animator.contexts.last?.previousIdentity == AnyHashable("second") && host.animator.contexts.last?.isIdentityChange == false)
        }

        @Test
        func `policy, reduced motion, equal text, and context layouts are handled`() throws {
            let host = makeHostedLabel()
            host.label.reducedMotionOverride = true
            let previousLayout = host.label.textLayout
            host.label.attributedText = text("Hello, world")
            let ctx = try #require(host.animator.contexts.last)
            #expect(host.label.isAnimating && ctx.prefersReducedMotion && !ctx.wasAnimating)
            #expect(ctx.previousLayout === previousLayout && ctx.layout === host.label.textLayout && ctx.previousLayout.layoutLines.count == 1)
            #expect(ctx.change.insertedRange == NSRange(location: 5, length: 7))

            var asked = 0
            host.label.animationPolicy = LTXClosureAnimationPolicy { _ in asked += 1; return true }
            host.label.attributedText = text("Hello, world"); #expect(asked == 0)
            host.label.setAttributedText(text("Hello, world!"), animated: false)
            #expect(asked == 0 && host.animator.finishCount == 1 && !host.label.isAnimating && host.label.attributedText.string == "Hello, world!")
            host.label.setAttributedText(text("Hello, world!?"), animated: true); #expect(asked == 1 && host.label.isAnimating)
            host.label.setAttributedText(text("Hello, world!?!"), animated: false); #expect(asked == 1 && host.animator.finishCount == 2 && !host.label.isAnimating)

            let offWindowAnim = RecordingAnimator(), offWindow = makeLabel("12", animator: offWindowAnim)
            offWindow.animationPolicy = LTXClosureAnimationPolicy { _ in true }
            offWindow.attributedText = text("37")
            #expect(offWindow.isAnimating && offWindowAnim.contexts.last?.change.isReplacement == true && offWindowAnim.contexts.last?.isInWindow == false)
        }

        // MARK: - Drawing and animation layer

        @Test
        func `only lines in flight reach the animator, never the label's own draw or once idle`() throws {
            let host = makeHostedLabel("", size: CGSize(width: 400, height: 300))
            host.set(paragraphs)
            let lines = host.label.layoutLines
            try #require(lines.count == 8)

            _ = renderedBytes(host.label)
            #expect(host.animator.drawnLines.isEmpty && host.animator.additionalContentTimes.isEmpty)

            let third = lines[2].stringRange
            host.animator.animatingRangeOverride = NSRange(location: third.location + 4, length: third.length)
            host.tick(100.25); drawAnimationLayer(of: host.label)
            #expect(host.animator.drawnLines.map(\.index) == [2, 3])
            #expect(host.animator.drawnLines.map(\.stringRange) == [lines[2].stringRange, lines[3].stringRange])
            #expect(host.animator.drawnLines.allSatisfy { $0.time == 100.25 } && host.animator.additionalContentTimes == [100.25])

            let countBefore = host.animator.drawnLines.count, extraBefore = host.animator.additionalContentTimes.count
            host.tick(102)
            #expect(!host.label.isAnimating && host.label.animationLayer == nil)
            _ = renderedBytes(host.label)
            #expect(host.animator.drawnLines.count == countBefore && host.animator.additionalContentTimes.count == extraBefore)
        }

        @Test
        func `the label and its animation layer together draw the text once`() {
            let host = makeHostedLabel("", size: CGSize(width: 400, height: 300))
            host.animator.drawsLines = false; host.set(paragraphs)
            host.animator.animatingRangeOverride = host.label.layoutLines[3].stringRange
            host.tick(100.1); #expect(host.label.animationLayer != nil)
            let plain = makePlainLabel(text(paragraphs), frame: host.label.frame, window: host.window)
            #expect(renderedBytes(host.label) != renderedBytes(plain) && compositeBytes(host.label) == renderedBytes(plain))
        }

        @Test(arguments: [true, false])
        func `animator claim vs decline controls whether the label draws the line`(drawsLines: Bool) {
            let host = makeHostedLabel("")
            host.animator.drawsLines = drawsLines; host.set("Hello")
            let layerInk = inkedByteCount(drawAnimationLayer(of: host.label))
            #expect(host.animator.drawnLines.count == 1)
            #expect(drawsLines ? (layerInk == 0 && inkedByteCount(renderedBytes(host.label)) == 0) : layerInk > 0)
        }

        @Test
        func `the animation layer resolves dynamic colours with the label's appearance`() {
            let host = makeHostedLabel("")
            host.animator.drawsLines = false
            #if canImport(UIKit)
                host.window.overrideUserInterfaceStyle = .light; host.label.overrideUserInterfaceStyle = .dark
                let color = UIColor.label
            #elseif canImport(AppKit)
                host.window.appearance = NSAppearance(named: .aqua); host.label.appearance = NSAppearance(named: .darkAqua)
                let color = NSColor.labelColor
            #endif
            host.label.attributedText = NSAttributedString(string: "Hello", attributes: [.font: PlatformFont.boldSystemFont(ofSize: 24), .foregroundColor: color])
            performLayoutPass(host.label)
            let bytes = drawAnimationLayer(of: host.label)
            let brightest = stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0 + 3] > 200 }.map { bytes[$0] }.max() ?? 0
            #expect(brightest > 200)
        }

        @Test
        func `additional content is drawn even without text`() {
            let host = makeHostedLabel("12")
            host.animator.additionalContentBounds = CGRect(x: 0, y: 0, width: 40, height: 20)
            host.label.animationPolicy = LTXClosureAnimationPolicy { _ in true }
            host.set("")
            #expect(host.label.isAnimating && host.label.animationRegion == host.animator.additionalContentBounds)
            drawAnimationLayer(of: host.label)
            #expect(host.animator.additionalContentTimes == [100] && host.animator.drawnLines.isEmpty)
        }

        @Test
        func `animation layer geometry covers strips, overdraw insets, display scale, and zPosition`() throws {
            let host = makeHostedLabel("", size: CGSize(width: 400, height: 300))
            let idleSublayers = hostLayer(host.label).sublayers?.count ?? 0
            host.set(paragraphs)
            let third = host.label.layoutLines[2].stringRange
            host.animator.animatingRangeOverride = NSRange(location: third.location, length: third.length + 2)
            host.tick(100.1)

            let layer = try #require(host.label.animationLayer)
            let stripExpected = pixelAligned(strip(of: 2 ..< 4, in: host.label), scale: host.label.backingScale)
            #expect(host.label.animationRegion == stripExpected && layer.region == stripExpected && isNearlyEqual(layer.frame, stripExpected))
            #expect(layer.superlayer === hostLayer(host.label) && !layer.isHidden && layer.zPosition < 0)
            for sibling in hostLayer(host.label).sublayers ?? [] where sibling !== layer {
                #expect(sibling.zPosition > layer.zPosition)
            }

            host.label.finishAnimations()
            #expect(host.label.animationLayer == nil && layer.superlayer == nil && (hostLayer(host.label).sublayers?.count ?? 0) == idleSublayers)

            let insetHost = makeHostedLabel()
            insetHost.animator.overdrawInsets = LTXInsets(top: 10, left: 4, bottom: 12, right: 6)
            insetHost.set("Hello, world")
            let insetLayer = try #require(insetHost.label.animationLayer)
            let insetExpected = pixelAligned(insetHost.animator.overdrawInsets.outset(strip(of: 0 ..< 1, in: insetHost.label)), scale: insetHost.label.backingScale)
            #expect(isNearlyEqual(insetLayer.frame, insetExpected) && insetLayer.frame.minX < 0 && insetLayer.frame.minY < 0 && insetLayer.frame.maxX > insetHost.label.bounds.width)

            let scaleHost = makeHostedLabel()
            scaleHost.animator.overdrawInsets = LTXInsets(all: 0.3)
            scaleHost.set("Hello, world")
            let scaleLayer = try #require(scaleHost.label.animationLayer)
            let targetScale: CGFloat = scaleHost.label.backingScale == 3 ? 2 : 3
            scaleHost.label.displayScaleOverride = targetScale
            #if canImport(UIKit)
                scaleHost.label.displayScaleDidChange()
            #else
                scaleHost.label.viewDidChangeBackingProperties()
            #endif
            #expect(scaleLayer.contentsScale == targetScale)
            let scaled = pixelAligned(scaleHost.animator.overdrawInsets.outset(strip(of: 0 ..< 1, in: scaleHost.label)), scale: targetScale)
            #expect(isNearlyEqual(scaleHost.label.animationRegion, scaled) && isNearlyEqual(scaleLayer.frame, scaled))
        }

        @Test
        func `animation frames redraw the animation layer and not the label`() {
            let host = makeHostedLabel("", size: CGSize(width: 400, height: 300))
            host.animator.duration = 10; host.set(paragraphs)
            let lines = host.label.layoutLines, inFlight = lines[6].stringRange
            host.animator.animatingRangeOverride = inFlight
            host.tick(100.01) { $0.invalidateCharacters(in: inFlight) }

            let labelReqs = host.label.labelDisplayRequestCount, layerReqs = host.label.animationLayerDisplayRequestCount
            for step in 1 ... 30 {
                host.tick(100.01 + Double(step) / 60)
            }
            #expect(host.label.labelDisplayRequestCount == labelReqs && host.label.animationLayerDisplayRequestCount == layerReqs + 30)

            host.tick(101) { _ in }
            #expect(host.label.animationLayerDisplayRequestCount == layerReqs + 30)

            host.animator.animatingRangeOverride = lines[7].stringRange; host.tick(101.1)
            #expect(host.label.labelDisplayRequestCount == labelReqs + 1)

            host.animator.duration = 0; host.tick(200)
            #expect(!host.label.isAnimating && host.label.labelDisplayRequestCount == labelReqs + 2)
        }

        @Test
        func `attachment views stay where a plain label puts them`() {
            let host = makeHostedLabel("")
            let attachmentView = PlatformView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
            let content = NSMutableAttributedString(attributedString: text("Before "))
            content.append(TextLabel.Attachment(size: CGSize(width: 20, height: 20), view: attachmentView).attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16)]))
            content.append(text(" after"))
            host.label.attributedText = content; performLayoutPass(host.label)
            #expect(host.label.isAnimating && attachmentView.superview === host.label)
            let animatingFrame = attachmentView.frame

            host.label.finishAnimations(); performLayoutPass(host.label)
            #expect(attachmentView.superview === host.label && attachmentView.frame == animatingFrame)
        }

        // MARK: - Invalidation and memory

        @Test
        func `invalidation computes strips, insets, rect unions, resets per frame, and custom-layout fallback`() throws {
            let host = makeHostedLabel("", size: CGSize(width: 400, height: 300))
            host.set(paragraphs)
            let lines = host.label.layoutLines
            try #require(lines.count == 8)

            let single = NSRange(location: lines[1].stringRange.location + 2, length: 3)
            host.tick(100.1) { $0.invalidateCharacters(in: single) }
            #expect(host.label.invalidation.dirtyRect == strip(of: 1 ..< 2, in: host.label) && !host.label.invalidation.invalidatesAll)

            let span = NSRange(location: lines[3].stringRange.location, length: lines[3].stringRange.length + 1)
            host.tick(100.2) { $0.invalidateCharacters(in: span) }
            #expect(host.label.invalidation.dirtyRect == strip(of: 3 ..< 5, in: host.label))
            #expect(strip(of: 3 ..< 4, in: host.label).maxY >= strip(of: 4 ..< 5, in: host.label).minY)
            #expect(strip(of: 0 ..< 1, in: host.label).minY < host.label.viewRect(fromLayoutRect: lines[0].rect).minY && strip(of: 0 ..< 1, in: host.label).width == 400)

            host.tick(100.3) { $0.invalidateCharacters(in: NSRange(location: lines[5].stringRange.location, length: 0)) }
            #expect(host.label.invalidation.dirtyRect == strip(of: 5 ..< 6, in: host.label))
            host.tick(100.4) { $0.invalidateCharacters(in: NSRange(location: 10000, length: 4)) }
            #expect(host.label.invalidation.dirtyRect.isNull)

            let insetHost = makeHostedLabel("")
            insetHost.animator.overdrawInsets = LTXInsets(top: 4, left: 2, bottom: 6, right: 8)
            insetHost.set("Hello")
            insetHost.tick(100.1) { $0.invalidateCharacters(in: NSRange(location: 0, length: 1)) }
            let box = strip(of: 0 ..< 1, in: insetHost.label)
            #expect(insetHost.label.invalidation.dirtyRect == CGRect(x: box.minX - 2, y: box.minY - 4, width: box.width + 10, height: box.height + 10))

            insetHost.animator.overdrawInsets = .zero
            let rect = CGRect(x: 200, y: 100, width: 10, height: 10)
            insetHost.tick(100.2) { $0.invalidate(rect); $0.invalidate(CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1)); $0.invalidate(.null); $0.invalidateCharacters(in: NSRange(location: 0, length: 1)) }
            #expect(insetHost.label.invalidation.dirtyRect == box.union(rect))
            insetHost.tick(100.3) { $0.invalidateAll() }; #expect(insetHost.label.invalidation.invalidatesAll)
            insetHost.tick(100.4) { _ in }; #expect(!insetHost.label.invalidation.invalidatesAll && insetHost.label.invalidation.dirtyRect.isNull)

            final class CustomLayoutLabel: LTXAnimatableLabel {
                override func makeTextLayout(_ attributedText: NSAttributedString) -> TextLabel.Layout {
                    TextLabel.Layout(attributedString: attributedText)
                }
            }
            let customAnim = RecordingAnimator(), customWin = makeWindow()
            let custom = CustomLayoutLabel(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
            custom.clock = { 100 }; custom.animator = customAnim; addToWindow(custom, customWin)
            custom.attributedText = text("Hello"); performLayoutPass(custom)
            customAnim.invalidate = { $0.invalidateCharacters(in: NSRange(location: 0, length: 1)) }
            custom.displayLinkDidUpdate(frame(at: 100.1))
            #expect(custom.invalidation.invalidatesAll && custom.animationRegion.isNull)
        }

        @Test(arguments: [true, false])
        func `releasing an animating label releases its animator and display link`(inWindow: Bool) {
            weak var weakLabel: LTXAnimatableLabel?, weakAnimator: RecordingAnimator?, weakLink: DisplayLink?
            let window = inWindow ? makeWindow() : nil
            autoreleasepool {
                let animator = RecordingAnimator(), label = makeLabel(animator: animator)
                if let window {
                    addToWindow(label, window)
                } else {
                    label.animationPolicy = LTXClosureAnimationPolicy { _ in true }
                }
                label.attributedText = text("Hello, world")
                weakLabel = label; weakAnimator = animator; weakLink = label.displayLink
                if inWindow {
                    #expect(weakLink != nil); label.removeFromSuperview(); label.attributedText = text("Hello, world!")
                }
            }
            evictCoreTextLastTypesetAttributes()
            #expect(weakLabel == nil && weakAnimator == nil && weakLink == nil)
        }
    }

    // MARK: - Line renderer while animating

    @MainActor
    private final class CountingRenderer: TextLabel.LineRenderer {
        var backgroundLines: [Int] = [], glyphLines: [Int] = []
        override func drawBackground(of _: CTLine, at index: Int, in _: CGContext, layout _: TextLabel.Layout) {
            backgroundLines.append(index)
        }

        override func drawGlyphs(of line: CTLine, at index: Int, in context: CGContext, layout: TextLabel.Layout) {
            glyphLines.append(index); super.drawGlyphs(of: line, at: index, in: context, layout: layout)
        }
    }

    @Suite("Line renderer while animating")
    @MainActor
    struct LTXLineRendererTests {
        @Test(arguments: [false, true])
        func `a line in flight invokes its renderer's background and optionally glyphs`(backgroundOnly: Bool) {
            let host = makeHostedLabel(""), renderer = CountingRenderer()
            host.animator.onDraw = { backgroundOnly ? $0.drawBackground(in: $1) : $0.draw(in: $1); return true }
            host.label.lineRenderer = renderer; host.set("Hello")
            #expect(host.label.isAnimating && host.label.textLayout.lineRenderer === renderer)
            renderer.backgroundLines = []; renderer.glyphLines = []
            let bytes = drawAnimationLayer(of: host.label)
            #expect(renderer.backgroundLines == [0] && renderer.glyphLines == (backgroundOnly ? [] : [0]))
            #expect(backgroundOnly ? inkedByteCount(bytes) == 0 : inkedByteCount(bytes) > 0)
        }

        @Test
        func `a line in flight draws like the resting label and a standalone line has no renderer`() throws {
            let host = makeHostedLabel("")
            host.animator.onDraw = { $0.draw(in: $1); return true }
            host.set("Hello")
            let animated = drawAnimationLayer(of: host.label)
            host.label.finishAnimations()
            #expect(inkedByteCount(animated) > 0 && inkedByteCount(animated) == inkedByteCount(renderedBytes(host.label)))

            let laidOut = try #require(makeLayout(text("Hello"), size: CGSize(width: 200, height: 100)).layoutLines.first)
            let standalone = LTXAnimatedLine(line: laidOut.line, index: 0, stringRange: laidOut.stringRange, baselineOrigin: laidOut.baselineOrigin, rect: laidOut.rect)
            #expect(standalone.lineRenderer == nil)
        }
    }

#endif
