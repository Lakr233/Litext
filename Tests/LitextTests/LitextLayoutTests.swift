//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreText
import Foundation
@testable import Litext
import QuartzCore
import Testing

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    import AppKit
#endif

@MainActor
private func framesetterSuggestedSize(_ text: NSAttributedString, constraint: CGSize) -> CGSize {
    CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterCreateWithAttributedString(text), CFRange(), nil, constraint, nil)
}

@MainActor
private func makeFittedLayout(_ text: NSAttributedString, width: CGFloat, updateHighlights: Bool = false) -> TextLabel.Layout {
    let layout = TextLabel.Layout(attributedString: text)
    layout.containerSize = CGSize(width: width, height: ceil(layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
    if updateHighlights {
        layout.updateHighlightRegions()
    }
    return layout
}

@MainActor
@Test func `invalid ranges do not produce rects`() {
    let layout = makeTestLayout(NSAttributedString(string: "Hello Litext"), width: 200, height: 60)
    #expect([NSRange(location: NSNotFound, length: 1), NSRange(location: -1, length: 1), NSRange(location: 0, length: 0), NSRange(location: 500, length: 5)].allSatisfy { layout.rects(for: $0).isEmpty })
}

#if !os(watchOS)
    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        @MainActor
        @Test func `selection key equivalent requires first responder and attachment drag does not select`() throws {
            let window = makeTestWindow(size: CGSize(width: 320, height: 160))
            let label = TextLabelView(attributedText: NSAttributedString(string: "Selectable text"))
            label.isSelectable = true; label.frame = CGRect(x: 0, y: 40, width: 200, height: 40)
            let input = NSTextField(frame: CGRect(x: 0, y: 0, width: 200, height: 24))
            hostInWindow(label, in: window); hostInWindow(input, in: window)

            let cmdA = try keyEvent(characters: "a", modifierFlags: .command, window: window)
            #expect(window.makeFirstResponder(input) && !label.performKeyEquivalent(with: cmdA) && label.selectionRange == nil)
            label.clearSelection()
            #expect(window.makeFirstResponder(label) && label.performKeyEquivalent(with: cmdA) && label.selectionRange == NSRange(location: 0, length: label.attributedText.length))

            let att = TextLabel.Attachment(size: CGSize(width: 30, height: 20), view: NSView())
            let text = NSMutableAttributedString(attributedString: att.attributedString())
            text.append(testText(" selectable text after the attachment"))
            let attLabel = TextLabelView(attributedText: text)
            attLabel.isSelectable = true; attLabel.frame = CGRect(x: 0, y: 40, width: 300, height: 40)
            hostInWindow(attLabel, in: window); performLayoutPass(attLabel)

            let attView = try #require(att.view)
            #expect(attView.superview === attLabel)
            let start = CGPoint(x: attView.frame.midX, y: attView.frame.midY), end = CGPoint(x: attLabel.bounds.maxX - 4, y: attView.frame.midY)
            try attLabel.mouseDown(with: mouseEvent(.leftMouseDown, at: start, in: attLabel, window: window))
            #expect(attLabel.interactionState.isForwardingToSuper)
            try attLabel.mouseDragged(with: mouseEvent(.leftMouseDragged, at: end, in: attLabel, window: window))
            try attLabel.mouseUp(with: mouseEvent(.leftMouseUp, at: end, in: attLabel, window: window))
            #expect(attLabel.selectionRange == nil && !attLabel.interactionState.isForwardingToSuper && !attLabel.isInteractionInProgress)
        }
    #endif

    @MainActor
    @Test func `selection sanitization, stale layer clear, highlight priority, layout runs, and link highlight style`() throws {
        let label = TextLabelView(attributedText: NSAttributedString(string: "Hello"))
        label.selectionRange = NSRange(location: 1, length: 100); #expect(label.selectionRange == NSRange(location: 1, length: 4))
        label.selectionRange = NSRange(location: NSNotFound, length: 1); #expect(label.selectionRange == nil)
        label.selectionRange = NSRange(location: 0, length: 0); #expect(label.selectionRange == nil)
        label.selectionLayer = CAShapeLayer(); label.clearSelection(); #expect(label.selectionLayer == nil)

        // Highlight region for tap prioritizes linked attachments.
        let url = try #require(URL(string: "https://example.com/attachment"))
        let text = NSMutableAttributedString(attributedString: testLinkedText("Start ", link: "link", url: url.absoluteString, suffix: " "))
        text.append(TextLabel.Attachment(size: CGSize(width: 30, height: 20)).attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16), .link: url]))
        let tapLabel = TextLabelView(attributedText: text)
        tapLabel.frame = CGRect(x: 0, y: 0, width: 180, height: 40)
        tapLabel.textLayout = makeTestLayout(text, width: 180, height: 40, updateHighlights: true)
        let attRegion = try #require(tapLabel.highlightRegions.first { $0.kind == .attachment })
        let tapRect = try tapLabel.convertRectFromTextLayout(#require(attRegion.rects.first), insetForInteraction: true)
        let tapPt = CGPoint(x: tapRect.midX, y: tapRect.midY)
        #expect(try tapLabel.linkRegion(at: tapPt)?.kind == .link && ObjectIdentifier(#require(tapLabel.highlightRegionForTap(at: tapPt))) == ObjectIdentifier(attRegion))

        // View exposes layout runs after layout.
        let marker = NSAttributedString.Key("TextLabelViewLayoutRunProbe")
        let runLabel = makeLaidOutTestLabel(TextLabel.Attachment(size: CGSize(width: 40, height: 24)).attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16), marker: "embedded"]), size: CGSize(width: 120, height: 40))
        let run = try #require(runLabel.layoutRuns(matching: marker).first)
        #expect(run.attributes[marker] as? String == "embedded" && abs(run.rect.width - 40) < 0.001 && abs(run.rect.height - 24) < 0.001)

        // Pressed link highlight color and corner radius.
        let linkText = NSMutableAttributedString(string: "Tap here", attributes: [.font: PlatformFont.systemFont(ofSize: 16), .foregroundColor: PlatformColor.red])
        try linkText.addAttribute(.link, value: #require(URL(string: "https://example.com")), range: NSRange(location: 4, length: 4))
        let hlLabel = makeLaidOutTestLabel(linkText, size: CGSize(width: 200, height: 40))
        let region = try #require(hlLabel.highlightRegions.first { $0.kind == .link })
        func pressedLayer() throws -> CAShapeLayer {
            hlLabel.addActiveHighlightRegion(region); defer { hlLabel.deactivateHighlightRegion() }
            return try #require(region.associatedObject as? CAShapeLayer)
        }
        func cornerFilled() throws -> Bool {
            let path = try #require(try pressedLayer().path), r = path.boundingBox
            return path.contains(CGPoint(x: r.minX + 0.5, y: r.minY + 0.5))
        }
        #expect(try pressedLayer().fillColor == PlatformColor.red.withAlphaComponent(0.1).cgColor)
        hlLabel.linkHighlightColor = .blue
        #expect(try pressedLayer().fillColor == PlatformColor.blue.cgColor && !cornerFilled())
        hlLabel.linkHighlightCornerRadius = 0
        #expect(try cornerFilled())
    }
#endif

@MainActor
@Test func `highlight regions separate multi style links and linked attachments`() throws {
    let url = try #require(URL(string: "https://example.com/linked"))
    let text = NSMutableAttributedString(string: "Start ")
    text.append(NSAttributedString(string: "multi ", attributes: [.link: url, .foregroundColor: PlatformColor.systemBlue]))
    text.append(NSAttributedString(string: "style", attributes: [.link: url, .foregroundColor: PlatformColor.systemPurple]))
    text.append(NSAttributedString(string: " "))
    text.append(TextLabel.Attachment(size: CGSize(width: 30, height: 20)).attributedString(attributes: [.link: url]))
    let layout = makeTestLayout(text, width: 240, height: 80, updateHighlights: true)
    let links = layout.highlightRegions.filter { $0.kind == .link }, atts = layout.highlightRegions.filter { $0.kind == .attachment }
    #expect(links.count == 2 && atts.count == 1 && links.contains { $0.stringRange == NSRange(location: 6, length: 11) } && atts.first?.rects.isEmpty == false)
}

@MainActor
@Test func `attachment run delegate metrics, caching, lifetime, and marked run geometry`() throws {
    var attachment: TextLabel.Attachment? = TextLabel.Attachment(size: CGSize(width: 24, height: 16))
    #expect(try ObjectIdentifier(#require(attachment?.runDelegate) as AnyObject) == ObjectIdentifier(#require(attachment?.runDelegate) as AnyObject))
    var string: NSMutableAttributedString? = NSMutableAttributedString(string: TextLabel.Attachment.replacementText)
    var delegate: CTRunDelegate? = try #require(attachment?.runDelegate)
    try string?.addAttribute(kCTRunDelegateAttributeName as NSAttributedString.Key, value: #require(delegate), range: NSRange(location: 0, length: string?.length ?? 0))
    weak let weakAtt = attachment; attachment = nil
    #expect(weakAtt == nil)
    var line: CTLine? = try CTLineCreateWithAttributedString(#require(string))
    #expect(try CTLineGetTypographicBounds(#require(line), nil, nil, nil) == 24)
    line = nil; string = nil; delegate = nil; #expect(weakAtt == nil)

    let boxes = autoreleasepool { () -> (WeakBox<TextLabel.Attachment>, WeakBox<PlatformView>) in
        let v = PlatformView(), a = TextLabel.Attachment(size: CGSize(width: 24, height: 16), view: v)
        _ = a.attributedString()
        return (WeakBox(a), WeakBox(v))
    }
    #expect(boxes.0.value == nil && boxes.1.value == nil)

    let dynamic = TextLabel.Attachment(), ds = dynamic.attributedString()
    dynamic.size = CGSize(width: 40, height: 10)
    #expect(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(ds), nil, nil, nil) == 40)

    let marker = NSAttributedString.Key("LayoutRunProbe"), font = PlatformFont.systemFont(ofSize: 16)
    let marked = NSMutableAttributedString(attributedString: testText("Before\n", font: font)), start = marked.length
    marked.append(TextLabel.Attachment(size: CGSize(width: 64, height: 28)).attributedString(attributes: [.font: font, marker: "context"]))
    marked.append(testText("\nAfter", font: font))
    let runs = makeFittedLayout(marked, width: 200).layoutRuns(matching: marker), run = try #require(runs.first)
    #expect(runs.count == 1 && run.lineIndex == 1 && run.attributes[marker] as? String == "context" && run.stringRange == NSRange(location: start, length: 1))
    #expect(abs(run.rect.width - 64) < 0.001 && abs(run.rect.height - 28) < 0.001 && run.lineRect.minY <= run.rect.minY + 0.001 && run.rect.maxY <= run.lineRect.maxY + 0.001)
}

@MainActor
@Test func `line drawing actions run per visible line and once across run splits`() {
    var count = 0
    let action = TextLabel.LineDrawingAction { _, _, _ in count += 1 }
    let text = NSMutableAttributedString()
    (0 ..< 12).forEach { text.append(NSAttributedString(string: "Probe line \($0) keeps layout stable while drawing is clipped.\n", attributes: [.font: PlatformFont.systemFont(ofSize: 16), .litextLineDrawingAction: action])) }
    let layout = makeFittedLayout(text, width: 260), total = layout.visibleLineCount(in: nil)
    #expect(total >= 12)
    let ctx = makeBitmapContext(width: 260, height: max(1, Int(layout.containerSize.height.rounded(.up))), alphaInfo: .premultipliedLast)
    layout.draw(in: ctx); #expect(count == total)

    let visible = CGRect(x: 0, y: 0, width: 260, height: (layout.containerSize.height / CGFloat(total)) * 2)
    count = 0; layout.draw(in: ctx, visibleRect: visible)
    #expect(layout.visibleLineCount(in: visible) < total && count == layout.visibleLineCount(in: visible))

    let split = NSMutableAttributedString()
    for i in 0 ..< 6 {
        split.append(NSAttributedString(string: "Line \(i) ", attributes: [.font: PlatformFont.systemFont(ofSize: 16), .litextLineDrawingAction: action]))
        split.append(NSAttributedString(string: "bold", attributes: [.font: PlatformFont.boldSystemFont(ofSize: 16), .litextLineDrawingAction: action]))
        split.append(NSAttributedString(string: " link\n", attributes: [.font: PlatformFont.systemFont(ofSize: 16), .link: "https://example.com/\(i)", .litextLineDrawingAction: action]))
    }
    let splitLayout = makeFittedLayout(split, width: 400)
    count = 0; splitLayout.draw(in: makeBitmapContext(width: 400, height: max(1, Int(splitLayout.containerSize.height.rounded(.up))), alphaInfo: .premultipliedLast))
    #expect(splitLayout.visibleLineCount(in: nil) == 6 && count == 6)
}

@MainActor
@Test func `measurement matches framesetter and adopted frame matches fresh layout`() {
    let short = testText("Short line"), layout = TextLabel.Layout(attributedString: short)
    let unc = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    let nat = layout.sizeThatFits(unc), wide = CGSize(width: nat.width + 100, height: .greatestFiniteMagnitude)
    #expect(layout.sizeThatFits(wide) == TextLabel.Layout(attributedString: short).sizeThatFits(wide))
    #expect(layout.sizeThatFits(CGSize(width: nat.width / 2, height: .greatestFiniteMagnitude)).height > nat.height)

    let spaced = NSMutableParagraphStyle(); spaced.lineSpacing = 5
    let leftText = testText("Litext measures multi-line content through a real CoreText frame instead of a second framesetter pass.\nSecond paragraph keeps wrapping.", style: spaced)
    for c in [CGSize(width: 220, height: CGFloat.greatestFiniteMagnitude), unc, CGSize(width: 220, height: 40), .zero, CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude), CGSize(width: 220, height: 0)] {
        let m = TextLabel.Layout(attributedString: leftText).sizeThatFits(c), s = framesetterSuggestedSize(leftText, constraint: c)
        #expect(abs(m.width - s.width) < 0.001 && abs(m.height - s.height) < 0.001)
    }

    let centered = NSMutableParagraphStyle(); centered.alignment = .center
    let centeredText = testText("Centered short\nand a much longer centered line here", size: 14, style: centered)
    #expect(TextLabel.Layout(attributedString: centeredText).sizeThatFits(unc) == framesetterSuggestedSize(centeredText, constraint: unc))

    let tail = NSMutableParagraphStyle(); tail.tailIndent = -40
    let tailText = testText("A single line with a tail indent", size: 14, style: tail), tailLayout = TextLabel.Layout(attributedString: tailText)
    let tailNat = tailLayout.sizeThatFits(unc), tailC = CGSize(width: tailNat.width - 20, height: .greatestFiniteMagnitude), tailM = tailLayout.sizeThatFits(tailC)
    #expect(abs(tailM.height - framesetterSuggestedSize(tailText, constraint: tailC).height) < 0.001 && tailM.height > tailNat.height)

    let adoptStyle = NSMutableParagraphStyle(); adoptStyle.lineSpacing = 3
    let adoptText = testText((0 ..< 40).map { "Adoption check line \($0) wraps once the width narrows sufficiently.\n" }.joined(), style: adoptStyle)
    let adopted = makeFittedLayout(adoptText, width: 240), fresh = makeTestLayout(adoptText, width: 240, height: adopted.containerSize.height)
    #expect(adopted.visibleLineCount(in: nil) == fresh.visibleLineCount(in: nil))
    for range in [NSRange(location: 0, length: 12), NSRange(location: adoptText.length / 2, length: 30), NSRange(location: adoptText.length - 20, length: 20)] {
        let a = adopted.rects(for: range), b = fresh.rects(for: range)
        #expect(a.count == b.count && zip(a, b).allSatisfy { $0.isApproximatelyEqual(to: $1, tolerance: 0.001) })
    }
}

@MainActor
@Test func `leading placement, mutable snapshot, hit testing, bidi, links, carets, and ranges`() throws {
    let font = leadingFont(size: 16), leading = CTFontGetLeading(font)
    try #require(leading > 0)
    let marker = NSAttributedString.Key("LineBoxProbe")
    let leadLayout = makeFittedLayout(NSAttributedString(string: "First line\nSecond line", attributes: [.font: font, marker: true]), width: 400)
    let l1 = try #require(leadLayout.layoutRuns(matching: marker).first { $0.lineIndex == 0 }).lineRect
    let l2 = try #require(leadLayout.layoutRuns(matching: marker).first { $0.lineIndex == 1 }).lineRect
    let sel = try #require(leadLayout.rects(for: NSRange(location: 0, length: 5)).first)
    let last = try #require(leadLayout.rects(for: NSRange(location: 11, length: 6)).first)
    let gap = CGPoint(x: l1.minX + 1, y: l1.minY - leading / 2)
    #expect(abs(sel.maxY - l1.maxY) < 0.001 && abs(sel.minY - (l1.minY - leading)) < 0.001 && sel.minY >= l2.maxY - 0.001)
    #expect(leadLayout.textIndex(at: gap) == 0 && leadLayout.nearestTextIndex(at: gap) == 0)
    #expect(last.minY >= -0.001 && leadLayout.viewRect(fromLayoutRect: last).maxY <= leadLayout.containerSize.height + 0.001 && abs(sel.minY - last.maxY) < 0.001)

    let mut = NSMutableAttributedString(attributedString: testText("Visit https://example.com today"))
    mut.addAttribute(.link, value: "https://example.com", range: NSRange(location: 6, length: 19))
    let snap = TextLabel.Layout(attributedString: mut)
    mut.deleteCharacters(in: NSRange(location: 0, length: mut.length))
    snap.containerSize = CGSize(width: 300, height: 60); snap.updateHighlightRegions()
    #expect(snap.attributedString.length == 31 && snap.highlightRegions.first?.stringRange == NSRange(location: 6, length: 19))

    let ciKey = NSAttributedString.Key("CIProbe")
    let lineText = NSAttributedString(string: "Hello world\nSecond", attributes: [.font: PlatformFont.systemFont(ofSize: 16), ciKey: true])
    let lineLayout = makeFittedLayout(lineText, width: 400)
    let fl = try #require(lineLayout.layoutRuns(matching: ciKey).first { $0.lineIndex == 0 }).lineRect
    let ll = try #require(lineLayout.layoutRuns(matching: ciKey).first { $0.lineIndex == 1 }).lineRect
    let lastLetter = try #require(lineLayout.rects(for: NSRange(location: 10, length: 1)).first)
    #expect(lineLayout.characterIndex(at: CGPoint(x: 390, y: fl.midY)) == 11)
    #expect(lineLayout.characterIndex(at: CGPoint(x: lastLetter.minX + lastLetter.width * 0.8, y: fl.midY)) == 10)
    #expect(lineLayout.nearestTextIndex(at: CGPoint(x: 390, y: ll.midY)) == lineText.length && lineLayout.characterIndex(at: CGPoint(x: 390, y: ll.midY)) == lineText.length - 1)

    let bidi = makeFittedLayout(testText("abc שלום עולם def"), width: 400)
    let w1 = bidi.rects(for: NSRange(location: 4, length: 4)), w2 = bidi.rects(for: NSRange(location: 9, length: 4))
    #expect(!w1.isEmpty && !w2.isEmpty && w1.allSatisfy { a in w2.allSatisfy { a.intersection($0).width < 0.5 } })
    #expect(try #require(w1.map(\.minX).min()) >= #require(w2.map(\.maxX).max()) - 0.5)

    let emoji = makeFittedLayout(testText("שלום 😀 abc"), width: 400)
    #expect(!emoji.rects(for: NSRange(location: 6, length: 1)).isEmpty && emoji.rects(for: NSRange(location: 6, length: 1)) == emoji.rects(for: NSRange(location: 5, length: 1)))
    #expect(!makeFittedLayout(testText("x لا y"), width: 400).rects(for: NSRange(location: 3, length: 1)).isEmpty)

    let hitText = testText("abc שלום def"), hitLayout = makeFittedLayout(hitText, width: 400)
    for i in 0 ..< hitText.length {
        let r = try #require(hitLayout.rects(for: NSRange(location: i, length: 1)).first)
        #expect([0.2, 0.8].allSatisfy { hitLayout.characterIndex(at: CGPoint(x: r.minX + r.width * $0, y: r.midY)) == i })
    }

    let lt = NSMutableAttributedString(attributedString: testText("ace gy"))
    lt.addAttribute(.link, value: "https://example.com/a", range: NSRange(location: 0, length: 3))
    lt.addAttribute(.link, value: "https://example.com/b", range: NSRange(location: 4, length: 2))
    let regs = makeFittedLayout(lt, width: 400, updateHighlights: true).highlightRegions.sorted { $0.stringRange.location < $1.stringRange.location }
    let ace = try #require(regs.first?.rects.first), gy = try #require(regs.last?.rects.first)
    #expect(regs.count == 2 && abs(ace.minY - gy.minY) < 0.001 && abs(ace.height - gy.height) < 0.001)

    let cl = makeFittedLayout(testText("Hello world"), width: 400)
    let g = try #require(cl.rects(for: NSRange(location: 4, length: 1)).first)
    let lead = try #require(cl.caretRect(at: 4, onLineOf: 4)), trail = try #require(cl.caretRect(at: 5, onLineOf: 4))
    #expect(lead.width == 0 && abs(lead.minX - g.minX) < 0.001 && abs(lead.height - g.height) < 0.001 && abs(trail.minX - g.maxX) < 0.001)

    let lineCases: [(NSString, Int, NSRange)] = [
        ("abc\r\ndef", 0, NSRange(location: 0, length: 3)), ("abc\r\ndef", 6, NSRange(location: 5, length: 3)),
        ("one\u{2029}two\rthree", 0, NSRange(location: 0, length: 3)), ("one\u{2029}two\rthree", 5, NSRange(location: 4, length: 3)),
        ("one\u{2029}two\rthree", 9, NSRange(location: 8, length: 5)), ("first\nsecond", 5, NSRange(location: 0, length: 5)),
    ]
    #expect(lineCases.allSatisfy { $0.0.rangeOfLine(at: $0.1) == $0.2 })
    let wt = "Hello, world!\nsecond line" as NSString
    #expect([(0, NSRange(location: 0, length: 5)), (4, NSRange(location: 0, length: 5)), (9, NSRange(location: 7, length: 5)), (21, NSRange(location: 21, length: 4))].allSatisfy { wt.rangeOfWord(at: $0.0) == $0.1 })
    #expect([5, 6, 12, 13, 20].allSatisfy { wt.rangeOfWord(at: $0).location == NSNotFound })
}
