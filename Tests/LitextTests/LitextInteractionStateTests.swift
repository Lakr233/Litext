//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreText
@testable import Litext
import QuartzCore
import Testing

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    import AppKit
#endif

#if !os(watchOS)
    @MainActor
    @Test(arguments: [("Howdy people", nil as NSRange?), ("Something else entirely, and longer", nil), ("Hello Litext, streaming more text", NSRange(location: 0, length: 5))])
    func `replacing text keeps selection only when prefix matches`(replacement: String, expected: NSRange?) {
        let label = makeLaidOutTestLabel(testText("Hello Litext"), size: CGSize(width: 300, height: 80), selectable: true)
        label.selectionRange = NSRange(location: 0, length: 5)
        label.attributedText = testText(replacement)
        #expect(label.selectionRange == expected)
    }

    @MainActor
    @Test func `attachment swap, active highlight reset, multi-click reset, and hit target`() throws {
        func attText(_ a: TextLabel.Attachment, tail: String) -> NSAttributedString {
            let r = NSMutableAttributedString(attributedString: testText("A"))
            r.append(a.attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16)])); r.append(testText(tail)); return r
        }
        let first = TextLabel.Attachment(size: CGSize(width: 20, height: 20))
        let label = makeLaidOutTestLabel(attText(first, tail: " tail"), size: CGSize(width: 300, height: 80), selectable: true)
        label.selectionRange = NSRange(location: 0, length: 3)
        label.attributedText = attText(first, tail: " tail and more"); #expect(label.selectionRange == NSRange(location: 0, length: 3))
        label.attributedText = attText(TextLabel.Attachment(size: CGSize(width: 20, height: 20)), tail: " tail and more"); #expect(label.selectionRange == nil)

        let hl = makeLaidOutTestLabel(testLinkedText("Open ", link: "link"), size: CGSize(width: 300, height: 80), selectable: true)
        let region = try #require(hl.highlightRegions.first { $0.kind == .link })
        hl.addActiveHighlightRegion(region); hl.interactionState.clickCount = 2; hl.interactionState.lastClickTime = 42
        #expect(hl.activeHighlightRegion != nil)
        hl.attributedText = testText("Some new text of greater length")
        #expect(hl.activeHighlightRegion == nil && region.associatedObject == nil && hl.interactionState.clickCount == 1 && hl.interactionState.lastClickTime == 0)

        let inside = CGPoint(x: 10, y: 10)
        #expect(hl.hitTarget(at: inside) == .interactiveText && hl.hitTarget(at: CGPoint(x: -5, y: 10)) == .outside)
        hl.isSelectable = false; #expect(hl.hitTarget(at: inside) == .passThrough)
    }

    @MainActor
    struct `Secondary click pass-through` {
        private let label = makeLaidOutTestLabel(testText("Hello world\n\nlast line"), size: CGSize(width: 300, height: 120), selectable: true)

        @Test func `secondary click stays on visible letters and selection, passes through whitespace and gaps`() throws {
            let letter = try #require(characterCenter(at: 1, in: label)), space = try #require(characterCenter(at: 5, in: label))
            let pastEnd = try CGPoint(x: 290, y: #require(characterCenter(at: 10, in: label)).y)
            let top = try #require(characterCenter(at: 0, in: label)), bottom = try #require(characterCenter(at: 13, in: label))
            let blankLine = CGPoint(x: top.x, y: (top.y + bottom.y) / 2)
            #expect(!label.secondaryClickPassesThrough(at: letter) && label.visibleCharacterIndexAtPoint(letter) == 1 && label.characterIndexAtPoint(pastEnd) != nil)
            #expect([space, pastEnd, blankLine].allSatisfy(label.secondaryClickPassesThrough(at:)))
            label.selectionRange = NSRange(location: 0, length: 5)
            #expect(!label.secondaryClickPassesThrough(at: space) && !label.secondaryClickPassesThrough(at: pastEnd))
        }
    }

    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        @MainActor
        @Test func `AppKit pass-through hitTest and text change before mouseUp`() throws {
            let container = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
            let hitLabel = makeLaidOutTestLabel(testText("Hello Litext"), size: CGSize(width: 300, height: 80), selectable: true)
            hitLabel.frame.origin = CGPoint(x: 20, y: 20); container.addSubview(hitLabel)
            #expect(hitLabel.hitTest(CGPoint(x: 30, y: 30)) === hitLabel)
            hitLabel.isSelectable = false; #expect(hitLabel.hitTest(CGPoint(x: 30, y: 30)) == nil)

            let window = makeTestWindow(size: CGSize(width: 400, height: 200))
            let label = TextLabelView(attributedText: testLinkedText("Lead ", link: "first", url: "https://pressed.example", suffix: " tail"))
            label.frame = CGRect(x: 0, y: 0, width: 400, height: 200); hostInWindow(label, in: window); label.layoutSubtreeIfNeeded()
            let recorder = TapRecorderDelegate(); label.delegate = recorder
            let rect = try label.viewRect(fromLayoutRect: #require(label.layoutRuns(matching: .link).first).rect), pt = CGPoint(x: rect.midX, y: rect.midY)
            try label.mouseDown(with: mouseEvent(.leftMouseDown, at: pt, in: label, window: window))
            label.attributedText = testLinkedText("Lead ", link: "other", url: "https://never-pressed.example", suffix: " tail"); label.layoutSubtreeIfNeeded()
            try label.mouseUp(with: mouseEvent(.leftMouseUp, at: pt, in: label, window: window))
            #expect(recorder.tappedRegions.isEmpty && !label.isInteractionInProgress)
            try label.mouseDown(with: mouseEvent(.leftMouseDown, at: pt, in: label, window: window))
            try label.mouseUp(with: mouseEvent(.leftMouseUp, at: pt, in: label, window: window))
            #expect(recorder.tappedRegions.compactMap(\.linkURL) == [URL(string: "https://never-pressed.example")])
        }
    #endif

    #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
        @MainActor
        @Test func `forwarded touch end does not end A handle drag`() {
            let label = makeLaidOutTestLabel(testText("Hello Litext"), size: CGSize(width: 300, height: 80), selectable: true)
            label.selectionRange = NSRange(location: 0, length: 5); label.selectionHandleDidBeginDrag(.end); #expect(label.isInteractionInProgress)
            label.touchesCancelled([], with: nil); #expect(label.isInteractionInProgress)
            label.touchesEnded([], with: nil); #expect(label.isInteractionInProgress)
            label.selectionHandleDidEndDrag(.end); #expect(!label.isInteractionInProgress)
        }
    #endif
#endif
