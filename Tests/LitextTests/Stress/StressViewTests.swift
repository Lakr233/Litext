//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreGraphics
import CoreText
import Foundation
@testable import Litext
import SwiftUI
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

#if !os(watchOS)

    @MainActor
    struct TextStream {
        private(set) var text = NSMutableAttributedString()
        private var random: SeededGenerator
        private let font = PlatformFont.systemFont(ofSize: 15)
        private let words = ["stream", "of", "text", "Litext", "renders", "quickly", "שלום", "مرحبا", "中文", "👩‍💻", "e\u{301}"]

        init(seed: UInt64) {
            random = SeededGenerator(seed: seed)
        }

        mutating func grow() -> NSAttributedString {
            for _ in 0 ..< Int.random(in: 1 ... 4, using: &random) {
                var attrs: [NSAttributedString.Key: Any] = [.font: font]
                let roll = Int.random(in: 0 ..< 20, using: &random)
                if roll == 0 {
                    attrs[.link] = URL(string: "https://example.com/\(text.length)")!
                }
                if roll == 1 {
                    let view = Bool.random(using: &random) ? PlatformView(frame: .zero) : nil
                    text.append(TextLabel.Attachment(size: CGSize(width: 16, height: 16), view: view).attributedString(attributes: attrs))
                }
                text.append(NSAttributedString(string: words.randomElement(using: &random)! + (roll == 2 ? "\n" : " "), attributes: attrs))
            }
            return text.copy() as! NSAttributedString
        }

        mutating func restyle() -> NSAttributedString {
            if text.length > 4 {
                let loc = Int.random(in: 0 ..< text.length - 2, using: &random)
                text.addAttribute(.font, value: PlatformFont.boldSystemFont(ofSize: 15), range: NSRange(location: loc, length: min(10, text.length - loc)))
            }
            return text.copy() as! NSAttributedString
        }

        mutating func shrink() -> NSAttributedString {
            if text.length > 0 {
                let len = Int.random(in: 0 ..< text.length, using: &random)
                text.deleteCharacters(in: NSRange(location: len, length: text.length - len))
            }
            return text.copy() as! NSAttributedString
        }

        mutating func restart() -> NSAttributedString {
            text = NSMutableAttributedString(); return grow()
        }
    }

    @MainActor
    func expectConsistent(_ label: TextLabelView, _ step: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let len = label.attributedText.length
        var audit = LayoutAudit()
        audit.checkSelection(label)
        audit.check(label.textLayout.attributedString.isEqual(to: label.attributedText), "layout text differs")
        label.highlightRegions.forEach { audit.check(NSMaxRange($0.stringRange) <= len, "stale highlight \($0.stringRange)") }
        if let active = label.activeHighlightRegion {
            audit.check(NSMaxRange(active.stringRange) <= len, "stale active highlight")
        }
        label.attachmentViews.forEach { audit.check($0.superview === label && $0.frame.isFiniteRect, "bad attachment view") }
        audit.record(step, sourceLocation: sourceLocation)
    }

    @MainActor
    @Suite("Stress: views", .tags(.stress), StressMode.enabled, .serialized)
    struct StressViewTests {
        @Test func `rapid updates keep state consistent`() {
            let steps = StressMode.pick(1000, full: 10000)
            var random = SeededGenerator(seed: 0xFEED), stream = TextStream(seed: 7)
            let window = makeTestWindow(size: CGSize(width: 800, height: 600))
            let label = TextLabelView(attributedText: stream.grow())
            label.isSelectable = true
            label.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
            hostInWindow(label, in: window)

            withinBudget("\(steps) rapid updates", seconds: max(2, Double(steps) * 0.002)) {
                for step in 0 ..< steps {
                    autoreleasepool {
                        let roll = Int.random(in: 0 ..< 16, using: &random)
                        switch roll {
                        case 0 ... 4: label.attributedText = step % 300 == 299 ? stream.restart() : stream.grow()
                        case 5: label.attributedText = stream.restyle()
                        case 6: label.attributedText = stream.shrink()
                        case 7: label.frame = CGRect(x: .random(in: 0 ... 50, using: &random), y: 0, width: .random(in: 1 ... 700, using: &random), height: .random(in: 0 ... 600, using: &random))
                        case 8: performLayoutPass(label)
                        case 9: performLayoutPass(label); drawView(label, rect: label.bounds)
                        case 10:
                            let len = label.attributedText.length
                            label.selectionRange = NSRange(location: .random(in: -1 ... len + 1, using: &random), length: .random(in: -1 ... len + 2, using: &random))
                        case 11: label.selectAll()
                        case 12: label.clearSelection()
                        case 13: label.invalidateTextLayout()
                        case 14: label.reloadTextLayout()
                        default:
                            performLayoutPass(label)
                            label.highlightRegions.first { $0.kind == .link }.map(label.addActiveHighlightRegion)
                        }
                        expectConsistent(label, "step \(step) (\(roll))")
                    }
                }
                performLayoutPass(label)
                expectConsistent(label, "final layout")
            }
        }

        @Test func `selection while text shrinks`() {
            let full = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 40)
            let label = makeLaidOutTestLabel(testText(full, size: 15), size: CGSize(width: 300, height: 400), selectable: true)
            let selection = NSRange(location: 100, length: 50)
            label.selectionRange = selection
            let expected = (full as NSString).substring(with: selection)
            var length = full.utf16.count
            withinBudget("selection while text shrinks", seconds: 2) {
                while length > 0 {
                    length = max(0, length - 7)
                    label.attributedText = testText((full as NSString).substring(to: length), size: 15)
                    if length % 3 == 0 {
                        performLayoutPass(label)
                    }
                    expectConsistent(label, "length \(length)")
                    if length >= NSMaxRange(selection) {
                        #expect(label.selectionRange == selection && label.selectedPlainText() == expected)
                    } else {
                        #expect(label.selectionRange == nil, "length \(length)")
                    }
                }
            }
            for range in [NSRange(location: 0, length: 10), NSRange(location: 5, length: Int.max), NSRange(location: NSNotFound, length: 3)] {
                label.attributedText = testText("short", size: 15); label.selectionRange = range
                expectConsistent(label, "range \(range) short")
                label.attributedText = testText("", size: 15)
                expectConsistent(label, "range \(range) empty")
                #expect(label.selectionRange == nil)
            }
        }

        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            @Test func `random mouse sequences`() throws {
                let gestures = StressMode.pick(400, full: 4000)
                var random = SeededGenerator(seed: 0xC11C), stream = TextStream(seed: 11)
                let window = makeTestWindow(size: CGSize(width: 800, height: 600))
                (0 ..< 30).forEach { _ in _ = stream.grow() }
                let label = TextLabelView(attributedText: stream.grow())
                label.isSelectable = true
                label.frame = CGRect(x: 10, y: 10, width: 400, height: 300)
                hostInWindow(label, in: window)
                label.layoutSubtreeIfNeeded()
                let recorder = TapRecorderDelegate()
                label.delegate = recorder
                var withSelection = 0
                func pt() -> CGPoint {
                    CGPoint(x: .random(in: -40 ... 440, using: &random), y: .random(in: -40 ... 340, using: &random))
                }

                try withinBudget("\(gestures) mouse gestures", seconds: max(2, Double(gestures) * 0.001)) {
                    for g in 0 ..< gestures {
                        try autoreleasepool {
                            let clicks = [1, 1, 1, 2, 3].randomElement(using: &random)!, start = pt(), tapsBefore = recorder.tapCount
                            var replaced = false, loc = start
                            try label.mouseDown(with: mouseEvent(.leftMouseDown, at: start, in: label, window: window, clickCount: clicks))
                            #expect(label.isInteractionInProgress)
                            for _ in 0 ..< Int.random(in: 0 ... 6, using: &random) {
                                loc = Bool.random(using: &random) ? pt() : loc
                                try label.mouseDragged(with: mouseEvent(.leftMouseDragged, at: loc, in: label, window: window, clickCount: clicks))
                                if Int.random(in: 0 ..< 8, using: &random) == 0 {
                                    replaced = true
                                    label.attributedText = Bool.random(using: &random) ? stream.grow() : stream.shrink()
                                    if Bool.random(using: &random) {
                                        label.layoutSubtreeIfNeeded()
                                    }
                                }
                                expectConsistent(label, "gesture \(g) drag")
                            }
                            if Int.random(in: 0 ..< 6, using: &random) == 0 {
                                replaced = true; label.attributedText = stream.grow()
                            }
                            try label.mouseUp(with: mouseEvent(.leftMouseUp, at: loc, in: label, window: window, clickCount: clicks))
                            #expect(!label.isInteractionInProgress && !label.interactionState.isForwardingToSuper && label.activeHighlightRegion == nil, "gesture \(g)")
                            #expect(!replaced || recorder.tapCount == tapsBefore, "gesture \(g) tapped replaced link")
                            expectConsistent(label, "gesture \(g) end")
                            if label.selectionRange != nil {
                                withSelection += 1
                            }
                            if Int.random(in: 0 ..< 10, using: &random) == 0 {
                                try label.mouseDown(with: mouseEvent(.leftMouseDown, at: pt(), in: label, window: window))
                            }
                            if g % 50 == 0 {
                                label.layoutSubtreeIfNeeded(); drawView(label, rect: label.bounds)
                            }
                        }
                    }
                    try label.mouseUp(with: mouseEvent(.leftMouseUp, at: .zero, in: label, window: window))
                }
                #expect(!label.isInteractionInProgress && withSelection > gestures / 10)
                expectConsistent(label, "after all gestures")
                print("[stress] \(withSelection) of \(gestures) gestures left a selection, \(recorder.tapCount) tapped a link")
            }
        #endif

        #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
            @Test func `random handle drags`() {
                let drags = StressMode.pick(400, full: 4000)
                var random = SeededGenerator(seed: 0x4A4D), stream = TextStream(seed: 13)
                (0 ..< 30).forEach { _ in _ = stream.grow() }
                let label = makeLaidOutTestLabel(stream.grow(), size: CGSize(width: 400, height: 300), selectable: true)
                withinBudget("\(drags) handle drags", seconds: max(2, Double(drags) * 0.002)) {
                    for drag in 0 ..< drags {
                        label.selectAll()
                        let kind: SelectionHandle.Kind = Bool.random(using: &random) ? .start : .end
                        label.selectionHandleDidBeginDrag(kind)
                        for _ in 0 ..< Int.random(in: 1 ... 5, using: &random) {
                            label.selectionHandleDidMove(kind, toLocationInSuperView: CGPoint(x: .random(in: -40 ... 440, using: &random), y: .random(in: -40 ... 340, using: &random)))
                            if Int.random(in: 0 ..< 6, using: &random) == 0 {
                                label.attributedText = Bool.random(using: &random) ? stream.grow() : stream.shrink()
                                performLayoutPass(label)
                            }
                            expectConsistent(label, "drag \(drag)")
                        }
                        label.selectionHandleDidEndDrag(kind)
                        #expect(!label.isInteractionInProgress)
                        expectConsistent(label, "drag \(drag) end")
                    }
                }
            }
        #endif

        @Test func `many labels lay out and draw`() {
            withinBudget("2000 labels laid out and drawn", seconds: 2) {
                for index in 0 ..< 2000 {
                    autoreleasepool {
                        let label = TextLabelView(attributedText: testLinkedText("Label \(index): some text that wraps across a couple of lines ", link: "with a link", url: "https://example.com/\(index)", size: 14))
                        let size = label.textLayout.sizeThatFits(CGSize(width: 200, height: CGFloat.greatestFiniteMagnitude))
                        label.frame = CGRect(x: 0, y: 0, width: 200, height: size.height)
                        performLayoutPass(label)
                        drawView(label, rect: label.bounds)
                        #expect(!label.highlightRegions.isEmpty)
                    }
                }
            }
        }

        @Test func `selection deduplicates across many labels`() {
            let count = 200, rounds = 1000
            var random = SeededGenerator(seed: 0xD0D0)
            let window = makeTestWindow(size: CGSize(width: 800, height: 4000))
            let labels = makeSelectableCells((0 ..< count).map { "Label number \($0) with selectable text" }, frames: (0 ..< count).map { CGRect(x: 0, y: CGFloat($0) * 20, width: 400, height: 20) }, in: window, size: 13)
            func selected() -> [Int] {
                labels.indices.filter { labels[$0].selectionRange != nil }
            }

            #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
                let budget = 1 + Double(rounds) * 0.010
            #else
                let budget = 1.0
            #endif
            withinBudget("selection deduplication across \(count) labels", seconds: budget) {
                for round in 0 ..< rounds {
                    let i = Int.random(in: 0 ..< count, using: &random)
                    switch round % 3 {
                    case 0: labels[i].selectAll()
                    case 1: labels[i].selectionRange = NSRange(location: 0, length: 5)
                    default: labels[i].selectWordAtIndex(3)
                    }
                    #expect(selected() == [i], "round \(round)")
                    #expect([0, count - 1, (i + 1) % count].filter { $0 != i }.allSatisfy { labels[$0].selectionLayer == nil })
                }
            }
            if let sel = selected().first {
                labels.forEach { $0.invalidateTextLayout(); performLayoutPass($0) }
                #expect(selected() == [sel])
                labels[sel].clearSelection()
            }
            #expect(selected().isEmpty)
        }

        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            @Test func `swift UI label updated repeatedly`() throws {
                var stream = TextStream(seed: 21), lastText = stream.grow(), selections = [String?]()
                func makeRoot(_ text: NSAttributedString) -> some View {
                    TextLabel(attributedString: text).selectable().onSelectionChange { selections.append($0) }.frame(width: 320)
                }
                let hostingView = NSHostingView(rootView: makeRoot(lastText))
                hostingView.frame = CGRect(x: 0, y: 0, width: 320, height: 600)
                let window = makeTestWindow(size: CGSize(width: 320, height: 600))
                hostInWindow(hostingView, in: window)
                hostingView.layoutSubtreeIfNeeded()
                let label = try #require(findTextLabelView(in: hostingView))

                withinBudget("1000 SwiftUI updates", seconds: 4) {
                    for u in 0 ..< 1000 {
                        autoreleasepool {
                            lastText = u % 250 == 249 ? stream.restart() : (u % 9 == 0 ? stream.shrink() : stream.grow())
                            hostingView.rootView = makeRoot(lastText)
                            hostingView.layoutSubtreeIfNeeded()
                            if u % 10 == 0, label.attributedText.length > 3 {
                                label.selectionRange = NSRange(location: 0, length: 3)
                            }
                            #expect(label.frame.isFiniteRect)
                            expectConsistent(label, "SwiftUI update \(u)")
                        }
                    }
                }
                #expect(findTextLabelView(in: hostingView) === label && label.attributedText.string == lastText.string && label.frame.width == 320)
                #expect(label.frame.height >= label.textLayout.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)).height - 1)
                #expect(selections.compactMap(\.self).allSatisfy { $0.utf16.count <= 3 })
            }
        #endif
    }

#endif
