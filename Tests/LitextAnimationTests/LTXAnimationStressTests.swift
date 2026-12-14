//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if !os(watchOS)

    import DisplayLink
    import Foundation
    @testable import Litext
    @testable import LitextAnimation
    import Testing

    #if canImport(UIKit)
        import UIKit
    #elseif canImport(AppKit)
        import AppKit
    #endif

    @MainActor
    @Suite("Stress: animatable label", .tags(.stress), StressMode.enabled, .serialized)
    struct LTXAnimationStressTests {
        private static let frameInterval: CFTimeInterval = 1.0 / 120, width: CGFloat = 320

        @Test
        func `a streamed reply redraws only the lines in flight on each frame`() throws {
            let length = StressMode.pick(16 * 1024, full: 32 * 1024), chunkLength = 20, framesPerChunk = 6, lineBound = 12
            let reply = Self.reply(length: length), animator = FadeAnimator(duration: 0.35), window = makeWindow()
            var now: CFTimeInterval = 100
            let label = makeLabel(nil, animator: animator, size: CGSize(width: Self.width, height: 40), clock: { now })
            addToWindow(label, window)

            let arrivalBound = Int((animator.duration / (Double(framesPerChunk) * Self.frameInterval)).rounded(.up)) + 1
            var frameCount = 0, labelRedrawFrames = 0, peakInvalidatedLines = 0, peakLinesInFlight = 0, frameTime = Duration.zero
            let timer = ContinuousClock()

            withinBudget("stream \(length / 1024) KB at 120 Hz", seconds: StressMode.pick(25, full: 100)) {
                var shown = 0
                while shown < reply.length {
                    autoreleasepool {
                        let end = min(reply.length, shown + chunkLength)
                        shown = end < reply.length ? NSMaxRange(reply.rangeOfComposedCharacterSequence(at: end - 1)) : end
                        label.attributedText = text(reply.substring(to: shown), size: 15)
                        sizeToFit(label, width: Self.width)
                        #expect(label.isAnimating, "chunk ending at \(shown) did not animate")

                        for _ in 0 ..< framesPerChunk {
                            now += Self.frameInterval; frameCount += 1
                            let layout = label.textLayout, generation = layout.generation, region = label.animationRegion
                            let labelReqs = label.labelDisplayRequestCount, layerReqs = label.animationLayerDisplayRequestCount

                            let start = timer.now
                            label.displayLinkDidUpdate(frame(at: now)); layoutIfNeeded(label)
                            frameTime += timer.now - start

                            #expect(label.textLayout === layout && layout.generation == generation, "frame \(frameCount) laid the text out")
                            if label.labelDisplayRequestCount != labelReqs {
                                labelRedrawFrames += 1
                                #expect(label.animationRegion != region || !label.isAnimating, "frame \(frameCount) redrew the label while the region stayed put")
                            }
                            #expect(label.animationLayerDisplayRequestCount - layerReqs <= 1)
                            peakInvalidatedLines = max(peakInvalidatedLines, lineCount(in: label.invalidation.dirtyRect, of: label))
                            if let range = animator.animatingRange, let index = (label.textLayout as? LTXAnimatableTextLayout)?.lineIndex {
                                peakLinesInFlight = max(peakLinesInFlight, index.lines(touching: range).count)
                            }
                            if frameCount % 12 == 0 {
                                drawAnimationLayer(of: label, scale: 1)
                            }
                        }
                    }
                }
            }

            let frameSeconds = frameTime.seconds, frameBudget = Double(frameCount) * 0.0002
            print("[stress] \(frameCount) frames took \(String(format: "%.3f", frameSeconds)) s (budget \(String(format: "%.2f", frameBudget)) s)")
            #expect(frameSeconds <= frameBudget, "frames took \(frameSeconds) s, over their \(frameBudget) s budget")
            print("[stress] \(frameCount) frames, \(labelRedrawFrames) redrew the label, peak \(peakInvalidatedLines) invalidated lines, \(peakLinesInFlight) lines and \(animator.peakArrivalCount) arrivals in flight")
            #expect(peakInvalidatedLines <= lineBound && peakLinesInFlight <= lineBound && animator.peakArrivalCount <= arrivalBound && animator.drawnLineCount > 0)
            #expect(labelRedrawFrames <= 2 * frameCount / framesPerChunk)

            label.displayLinkDidUpdate(frame(at: now + 1))
            try expectIdleAndPlain(label)
            #expect(animator.finishCount == 0)
        }

        @Test
        func `ten thousand characters arriving at once animate without relayout`() throws {
            var now: CFTimeInterval = 100
            let animator = FadeAnimator(duration: 0.35), window = makeWindow()
            let label = makeLabel(nil, animator: animator, size: CGSize(width: Self.width, height: 40), clock: { now })
            label.attributedText = text("Reply:", size: 15); sizeToFit(label, width: Self.width); addToWindow(label, window)

            let arrival = text("Reply:" + (Self.reply(length: 10000) as String), size: 15)
            withinBudget("10,000-character arrival", seconds: 2) { label.attributedText = arrival; sizeToFit(label, width: Self.width) }
            let lines = label.layoutLines.count
            #expect(label.isAnimating && lineCount(in: label.animationRegion, of: label) >= lines - 1)

            let frames = Int((animator.duration / Self.frameInterval).rounded(.up)) + 2
            var drawn = 0
            withinBudget("\(frames) frames over \(lines) lines", seconds: 4) {
                for step in 0 ..< frames {
                    now += Self.frameInterval
                    let layout = label.textLayout, generation = layout.generation
                    label.displayLinkDidUpdate(frame(at: now)); layoutIfNeeded(label)
                    #expect(label.textLayout === layout && layout.generation == generation, "frame \(step) laid the text out")
                    if step % 10 == 0, label.isAnimating {
                        drawAnimationLayer(of: label, scale: 1); drawn += 1
                    }
                }
            }
            #expect(drawn > 0 && animator.drawnLineCount >= drawn * (lines - 1))
            try expectIdleAndPlain(label)
        }

        @Test
        func `random edits keep the animation state consistent`() {
            let steps = StressMode.fuzzIterations(1000, full: 10000), runs = 4
            print("[stress] animation fuzz: \(steps) steps from seed \(StressMode.fuzzSeed)")
            withinBudget("\(steps) random edits", seconds: max(4, Double(steps) * 0.004)) {
                for run in 0 ..< runs {
                    fuzz(seed: StressMode.fuzzSeed &+ UInt64(run), steps: max(1, steps / runs))
                }
            }
        }

        private func fuzz(seed: UInt64, steps: Int) {
            var random = SeededGenerator(seed: seed), stream = TextStream(seed: seed), now: CFTimeInterval = 100
            let window = makeWindow(), label = makeLabel(nil, animator: FadeAnimator(), size: CGSize(width: Self.width, height: 300), clock: { now })
            label.attributedText = stream.grow(); addToWindow(label, window); performLayoutPass(label)
            var renderChecks = 0, animatingSteps = 0

            for step in 0 ..< steps {
                autoreleasepool {
                    let op: String
                    switch Int.random(in: 0 ..< 20, using: &random) {
                    case 0 ... 5: op = "grow"; label.attributedText = stream.grow()
                    case 6: op = "restyle"; label.attributedText = stream.restyle()
                    case 7: op = "shrink"; label.attributedText = stream.shrink()
                    case 8: op = "restart"; label.attributedText = stream.restart()
                    case 9 ... 12:
                        op = "frames"
                        for _ in 0 ..< Int.random(in: 1 ... 12, using: &random) {
                            now += Self.frameInterval; label.displayLinkDidUpdate(frame(at: now))
                        }
                    case 13:
                        if label.window == nil {
                            op = "attach"; addToWindow(label, window)
                        } else {
                            op = "detach"; label.removeFromSuperview()
                        }
                    case 14: op = "identity"; label.animationIdentity = Int.random(in: 0 ..< 3, using: &random)
                    case 15: op = "animator"; label.animator = Int.random(in: 0 ..< 4, using: &random) == 0 ? nil : FadeAnimator(duration: Double.random(in: 0.05 ... 0.6, using: &random))
                    case 16: op = "finish"; label.finishAnimations()
                    case 17: op = "unanimated"; label.setAttributedText(stream.grow(), animated: false)
                    case 18: op = "resize"; label.frame = CGRect(x: 0, y: 0, width: CGFloat.random(in: 120 ... 400, using: &random), height: CGFloat.random(in: 100 ... 400, using: &random))
                    default: op = "stall"; now += Double.random(in: 0.2 ... 2, using: &random); label.displayLinkDidUpdate(frame(at: now))
                    }
                    layoutIfNeeded(label)
                    let name = "seed \(seed) step \(step) \(op)"
                    expectAnimationStateConsistent(label, name)
                    animatingSteps += label.isAnimating ? 1 : 0
                    if step % 25 == 0, !label.isAnimating {
                        expectRendersLikePlainLabel(label, name); renderChecks += 1
                    }
                }
            }
            print("[stress] seed \(seed): animating after \(animatingSteps) of \(steps) steps, \(renderChecks) render checks")
            #expect(renderChecks > 0, "seed \(seed): never idle at a render check")
            #expect(animatingSteps > 0, "seed \(seed): never animated")
            now += 10; label.displayLinkDidUpdate(frame(at: now))
            #expect(!label.isAnimating, "seed \(seed): still animating after the last arrival ended")
            expectAnimationStateConsistent(label, "seed \(seed) end")
        }

        @Test
        func `reused cells hold display links only while visible and release everything`() {
            let passes = StressMode.pick(3, full: 30), itemCount = 100, visibleCount = 8, window = makeWindow()
            var now: CFTimeInterval = 100, random = SeededGenerator(seed: StressMode.fuzzSeed), peakLinks = 0
            var labelBoxes: [WeakBox<LTXAnimatableLabel>] = [], animatorBoxes: [WeakBox<FadeAnimator>] = []

            withinBudget("\(passes) passes over \(itemCount) reused cells", seconds: StressMode.pick(4, full: 40)) {
                for _ in 0 ..< passes {
                    autoreleasepool {
                        var items = (0 ..< itemCount).map { "Message \($0):" }, visible: [(label: LTXAnimatableLabel, item: Int)] = []
                        var spare: [LTXAnimatableLabel] = [], created: [LTXAnimatableLabel] = []

                        for item in 0 ..< itemCount {
                            if visible.count == visibleCount {
                                let top = visible.removeFirst().label
                                top.removeFromSuperview()
                                #expect(!top.isAnimating && top.displayLink == nil && extraSubviewCount(top) == 0, "a cell left the window animating")
                                spare.append(top)
                            }
                            let cell: LTXAnimatableLabel = spare.popLast() ?? {
                                let anim = FadeAnimator(duration: 0.2), c = makeLabel(nil, animator: anim, size: CGSize(width: Self.width, height: 40), clock: { now })
                                created.append(c); animatorBoxes.append(WeakBox(anim)); return c
                            }()
                            cell.animationIdentity = item; cell.attributedText = text(items[item], size: 15)
                            cell.frame = CGRect(x: 0, y: CGFloat(visible.count) * 44, width: Self.width, height: 44)
                            addToWindow(cell, window); performLayoutPass(cell)
                            #expect(!cell.isAnimating, "a reused cell animated its new item")
                            visible.append((cell, item))

                            for slot in Set([visible.count - 1, Int.random(in: 0 ..< visible.count, using: &random)]) {
                                let entry = visible[slot]; items[entry.item] += " more"
                                entry.label.attributedText = text(items[entry.item], size: 15); performLayoutPass(entry.label)
                            }
                            let cells = visible.map(\.label) + spare
                            for _ in 0 ..< 3 {
                                now += Self.frameInterval
                                cells.filter { $0.displayLink != nil }.forEach { $0.displayLinkDidUpdate(frame(at: now)) }
                            }
                            let linked = cells.filter { $0.displayLink != nil }
                            peakLinks = max(peakLinks, linked.count)
                            #expect(linked.count <= visible.count && linked.allSatisfy { $0.window != nil }, "a cell out of the window holds a link")
                            #expect(cells.allSatisfy { extraSubviewCount($0) == ($0.isAnimating ? 1 : 0) })
                        }
                        visible.forEach { $0.label.removeFromSuperview() }
                        for cell in created {
                            #expect(cell.displayLink == nil && !cell.isAnimating && cell.animationLayer == nil)
                            labelBoxes.append(WeakBox(cell))
                        }
                    }
                }
            }

            evictCoreTextLastTypesetAttributes()
            print("[stress] \(labelBoxes.count) cells, at most \(peakLinks) display links at once")
            #expect(peakLinks >= 1 && labelBoxes.count(where: { $0.value != nil }) == 0 && animatorBoxes.count(where: { $0.value != nil }) == 0)
        }

        private func expectAnimationStateConsistent(_ label: LTXAnimatableLabel, _ step: String, sourceLocation: SourceLocation = #_sourceLocation) {
            #expect(label.isAnimating == (label.displayLink != nil), "\(step): link and isAnimating disagree", sourceLocation: sourceLocation)
            if label.isAnimating {
                #expect(label.animator != nil && label.window != nil && extraSubviewCount(label) == 1, "\(step): invalid animating state", sourceLocation: sourceLocation)
            } else {
                #expect(label.animationLayer == nil && label.animationRegion.isNull && extraSubviewCount(label) == 0, "\(step): animation state while idle", sourceLocation: sourceLocation)
            }
            if let layer = label.animationLayer {
                #expect(layer.superlayer === hostLayer(label) && (layer.isHidden || layer.region == label.animationRegion), "\(step): invalid layer", sourceLocation: sourceLocation)
            }
            #expect(label.textLayout.attributedString.isEqual(to: label.attributedText), "\(step): layout text differs", sourceLocation: sourceLocation)
            if let fade = label.animator as? FadeAnimator {
                #expect(fade.arrivals.allSatisfy { $0.range.location >= 0 && NSMaxRange($0.range) <= label.attributedText.length }, "\(step): arrival out of bounds", sourceLocation: sourceLocation)
            }
        }

        private func expectRendersLikePlainLabel(_ label: LTXAnimatableLabel, _ step: String, sourceLocation: SourceLocation = #_sourceLocation) {
            guard label.bounds.width >= 1, label.bounds.height >= 1 else { return }
            let plain = makePlainLabel(withoutAttachmentViews(label.attributedText), frame: label.bounds)
            #expect(renderedBytes(label, scale: 1) == renderedBytes(plain, scale: 1), "\(step): idle label draws unlike TextLabelView", sourceLocation: sourceLocation)
        }

        private func expectIdleAndPlain(_ label: LTXAnimatableLabel, sourceLocation: SourceLocation = #_sourceLocation) throws {
            #expect(!label.isAnimating && label.displayLink == nil && label.animationLayer == nil && extraSubviewCount(label) == 0, sourceLocation: sourceLocation)
            expectRendersLikePlainLabel(label, "after the animation", sourceLocation: sourceLocation)
        }

        private static func reply(length: Int) -> NSString {
            let sentences = ["Litext lays the reply out as it streams in. ", "Each chunk fades in while the rest stays still. ", "中文的句子也会逐字出现。", "مرحبا بالعالم، هذا نص عربي. ", "Emoji like 👩‍💻 and 🇯🇵 arrive whole. ", "Combining marks such as e\u{301} stay attached. "]
            var random = SeededGenerator(seed: 0xA11CE), paragraph = 0
            let result = NSMutableString()
            while result.length < length {
                result.append(sentences.randomElement(using: &random)!); paragraph += 1
                if paragraph == 8 {
                    result.append("\n"); paragraph = 0
                }
            }
            return result
        }
    }

#endif
