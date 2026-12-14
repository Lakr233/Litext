//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreText
import Litext
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
private final class OpenLayoutOverride: TextLabel.Layout {
    override func sizeThatFits(_ size: CGSize) -> CGSize {
        super.sizeThatFits(size)
    }
}

@MainActor
private final class OpenAttachmentOverride: TextLabel.Attachment {
    override func attributedString(attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        super.attributedString(attributes: attributes)
    }
}

@MainActor
private final class RecordingRenderer: TextLabel.LineRenderer {
    enum Step: Equatable { case background(Int), glyphs(Int) }
    var steps: [Step] = [], glyphPositions: [CGPoint] = [], drawsGlyphs = true, movesTextPosition = false

    override func drawBackground(of _: CTLine, at index: Int, in context: CGContext, layout _: TextLabel.Layout) {
        steps.append(.background(index))
        if movesTextPosition {
            context.textPosition = CGPoint(x: -500, y: -500)
        }
    }

    override func drawGlyphs(of line: CTLine, at index: Int, in context: CGContext, layout: TextLabel.Layout) {
        steps.append(.glyphs(index)); glyphPositions.append(context.textPosition)
        if drawsGlyphs {
            super.drawGlyphs(of: line, at: index, in: context, layout: layout)
        }
    }
}

#if !os(watchOS)
    @MainActor
    private final class ProbeLayoutLabel: TextLabelView {
        final class ProbeLayout: TextLabel.Layout {}
        override func makeTextLayout(_ attributedText: NSAttributedString) -> TextLabel.Layout {
            ProbeLayout(attributedString: attributedText)
        }
    }

    @MainActor
    private final class CustomizedTextLabelView: TextLabelView {
        var drawCount = 0, layoutCount = 0, setTextLayoutCallCount = 0, setPreparedLayoutCallCount = 0
        override var isSelectable: Bool {
            get { super.isSelectable } set { super.isSelectable = newValue }
        }

        override func setTextLayout(_ layout: TextLabel.Layout) {
            setTextLayoutCallCount += 1; super.setTextLayout(layout)
        }

        override func setPreparedLayout(_ prepared: TextLabel.PreparedLayout) {
            setPreparedLayoutCallCount += 1; super.setPreparedLayout(prepared)
        }

        override var intrinsicContentSize: CGSize {
            let s = super.intrinsicContentSize; return CGSize(width: s.width + 10, height: s.height)
        }

        #if canImport(UIKit)
            override func draw(_ rect: CGRect) {
                drawCount += 1; super.draw(rect)
            }

            override func layoutSubviews() {
                layoutCount += 1; super.layoutSubviews()
            }
        #elseif canImport(AppKit)
            override func draw(_ dirtyRect: NSRect) {
                drawCount += 1; super.draw(dirtyRect)
            }

            override func layout() {
                layoutCount += 1; super.layout()
            }
        #endif
    }
#endif

@MainActor
@Test func `public API, external subclassing, and view-space converters work without testable import`() throws {
    let attachment = TextLabel.Attachment(size: CGSize(width: 24, height: 16))
    let attText = try attachment.attributedString(attributes: [.link: #require(URL(string: "https://example.com/public-api"))])
    #expect(attText.string == TextLabel.Attachment.replacementText && attText.attribute(.litextAttachment, at: 0, effectiveRange: nil) is TextLabel.Attachment)
    #expect(attText.attribute(kCTRunDelegateAttributeName as NSAttributedString.Key, at: 0, effectiveRange: nil) != nil)

    let layout = TextLabel.Layout(attributedString: attText)
    let suggested = layout.sizeThatFits(CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
    layout.containerSize = CGSize(width: 100, height: suggested.height)
    #expect(suggested.width > 0 && layout.visibleLineCount(in: nil) > 0)
    layout.draw(in: makeBitmapContext(width: 100, height: max(1, Int(suggested.height.rounded(.up))), alphaInfo: .premultipliedLast), visibleRect: CGRect(x: 0, y: 0, width: 100, height: 10))

    let subAtt = OpenAttachmentOverride(); subAtt.size = CGSize(width: 12, height: 8)
    #expect(subAtt.attributedString(attributes: [:]).length == 1)
    #expect(OpenLayoutOverride(attributedString: NSAttributedString(string: "Subclassable")).sizeThatFits(CGSize(width: 200, height: CGFloat.greatestFiniteMagnitude)).width > 0)

    #if !os(watchOS)
        let label = TextLabelView(attributedText: attText)
        label.isSelectable = true; label.selectAll(); _ = label.copySelection(); label.clearSelection()
        #expect(label.attributedText.length == attText.length)
        #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(visionOS)
            let group = TextSelectionGroup(labels: [label])
            #expect(!label.isSelectionHandle(atWindowPoint: .zero) && !group.isSelectionHandle(atWindowPoint: .zero))
        #endif

        let hookText = NSAttributedString(string: "Open hooks")
        let custom = CustomizedTextLabelView(attributedText: hookText); custom.isSelectable = true
        #expect(custom.isSelectable && custom.intrinsicContentSize.width == TextLabelView(attributedText: hookText).intrinsicContentSize.width + 10)
        custom.frame = CGRect(x: 0, y: 0, width: 200, height: 40); performLayoutPass(custom)
        #expect(custom.layoutCount > 0)

        let prepared = TextLabel.PreparedLayout.prepare(attributedString: NSAttributedString(string: "Prepared public API"), fittingWidth: 200)
        #expect(prepared.measuredWidth == 200 && prepared.measuredSize != nil)
        let layoutFromPrepared = TextLabel.Layout(prepared: prepared)
        TextLabel.Layout(attributedString: prepared.attributedString).adoptTypesetting(from: layoutFromPrepared)
        TextLabel.Layout(attributedString: prepared.attributedString).adoptPreparedLayout(prepared)
        custom.setPreparedLayout(prepared); custom.setTextLayout(layoutFromPrepared)
        #expect(custom.setPreparedLayoutCallCount == 1 && custom.setTextLayoutCallCount == 1)

        let conv = makeLaidOutTestLabel(testLinkedText("Tap ", link: "here"), size: CGSize(width: 200, height: 60))
        let run = try #require(conv.layoutRuns(matching: .link).first), vr = conv.viewRect(fromLayoutRect: run.rect)
        #expect(vr.size == run.rect.size && vr.minY == 60 - run.rect.maxY && conv.layoutRect(fromViewRect: vr) == run.rect)
        #expect(run.rect.contains(conv.layoutPoint(fromViewPoint: CGPoint(x: vr.midX, y: vr.midY))))
    #endif
}

@MainActor
@Suite("Query API")
struct LitextQueryAPITests {
    @Test func `layout lines, typeset CTLines, character index, and attachment descent`() throws {
        #expect(TextLabel.Layout(attributedString: NSAttributedString(string: "Text")).layoutLines.isEmpty)
        let layout = makeTestLayout(testText("One\nTwo\nThree"), width: 300, height: 200), lines = layout.layoutLines
        #expect(lines.map(\.index) == [0, 1, 2] && lines.count == layout.visibleLineCount(in: nil))
        #expect(lines.map(\.stringRange) == [NSRange(location: 0, length: 4), NSRange(location: 4, length: 4), NSRange(location: 8, length: 5)])
        #expect(lines.allSatisfy { let r = CTLineGetStringRange($0.line); return $0.rect.minY < $0.baselineOrigin.y && $0.baselineOrigin.y < $0.rect.maxY && NSRange(location: r.location, length: r.length) == $0.stringRange })
        #expect(zip(lines, lines.dropFirst()).allSatisfy { $0.baselineOrigin.y > $1.baselineOrigin.y && $0.rect.midY > $1.rect.midY })
        #expect(zip(lines, layout.layoutLines).allSatisfy { $0.line === $1.line })

        let hw = makeTestLayout(testText("Hello world"), width: 300, height: 40)
        let r = try #require(hw.rects(for: NSRange(location: 7, length: 1)).first)
        #expect(hw.characterIndex(at: CGPoint(x: r.midX, y: r.midY)) == 7 && TextLabel.Layout(attributedString: NSAttributedString()).characterIndex(at: .zero) == nil)

        let att = TextLabel.Attachment(size: CGSize(width: 20, height: 20))
        let text = NSMutableAttributedString(attributedString: testText("A"))
        text.append(att.attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16)]))
        let attLayout = makeTestLayout(text, width: 200, height: 100)
        #expect(att.descent == nil)
        for (descent, expected) in [(nil, 2), (0, 0), (5, 5), (50, 20), (-3, 0), (CGFloat.nan, 2)] as [(CGFloat?, CGFloat)] {
            att.descent = descent; attLayout.invalidateLayout()
            let run = try #require(attLayout.layoutRuns(matching: .litextAttachment).first)
            let baseline = try #require(attLayout.layoutLines.first { NSLocationInRange(1, $0.stringRange) }).baselineOrigin.y
            #expect(abs(run.rect.height - 20) < 0.001 && abs((baseline - run.rect.minY) - expected) < 0.001)
        }
    }
}

#if !os(watchOS)
    @MainActor
    @Suite("Query API on the view")
    struct LitextViewQueryAPITests {
        @Test func `sizing, makeTextLayout, hit queries, word/line selection, and link highlight defaults`() throws {
            let sizing = TextLabelView(attributedText: testText("A sentence long enough to wrap onto several lines"))
            let wrapped = sizing.sizeThatFits(CGSize(width: 80, height: 0)), unwrapped = sizing.sizeThatFits(.zero)
            #expect(wrapped.width <= 80 && wrapped.height > unwrapped.height && unwrapped.width > 80)
            #expect(sizing.sizeThatFits(CGSize(width: 80, height: 1)) == wrapped && sizing.sizeThatFits(CGSize(width: CGFloat.nan, height: 10)) == unwrapped && sizing.sizeThatFits(CGSize(width: -5, height: 10)) == unwrapped)
            sizing.preferredMaxLayoutWidth = 80; #expect(sizing.intrinsicContentSize == wrapped)
            #if canImport(UIKit)
                sizing.frame = CGRect(x: 0, y: 0, width: 80, height: 1); sizing.sizeToFit(); #expect(sizing.bounds.size == wrapped)
            #endif

            let probeText = testText("Probe"), probe = ProbeLayoutLabel(attributedText: probeText)
            probe.frame = CGRect(x: 0, y: 0, width: 200, height: 40); performLayoutPass(probe)
            #expect(probe.textLayout is ProbeLayoutLabel.ProbeLayout && probe.textLayout.attributedString.isEqual(to: probeText) && !probe.textLayout.rects(for: NSRange(location: 0, length: 5)).isEmpty)
            #expect(probe.layoutLines.count == 1 && probe.layoutLines.first?.stringRange == NSRange(location: 0, length: 5))

            let linkLabel = makeLaidOutTestLabel(testLinkedText("Tap ", link: "here", url: "https://example.com/query", suffix: " now"), size: CGSize(width: 300, height: 40))
            let linkPt = try #require(characterCenter(at: 5, in: linkLabel))
            let region = try #require(linkLabel.highlightRegion(at: linkPt))
            #expect(region.kind == .link && region.stringRange == NSRange(location: 4, length: 4) && region.linkURL?.absoluteString == "https://example.com/query")
            #expect(try linkLabel.highlightRegion(at: #require(characterCenter(at: 0, in: linkLabel))) == nil && linkLabel.highlightRegion(at: CGPoint(x: -100, y: -100)) == nil)
            for i in [0, 5, 9, 11] {
                #expect(try linkLabel.characterIndex(at: #require(characterCenter(at: i, in: linkLabel))) == i)
            }

            let sel = TextLabelView(attributedText: testText("Hello brave world\nSecond line"))
            sel.selectWord(at: 7); #expect(sel.selectionRange == nil)
            sel.isSelectable = true
            sel.selectWord(at: 7); #expect(sel.selectionRange == NSRange(location: 6, length: 5))
            sel.selectLine(at: 2); #expect(sel.selectionRange == NSRange(location: 0, length: 17))
            sel.selectLine(at: 20); #expect(sel.selectionRange == NSRange(location: 18, length: 11))
            sel.selectWord(at: 5); #expect(sel.selectionRange == NSRange(location: 18, length: 11))
            sel.selectWord(at: 1000); #expect(sel.selectionRange == NSRange(location: 18, length: 11))

            let plain = TextLabelView()
            #expect(plain.linkHighlightColor == nil && plain.linkHighlightCornerRadius == 4)
            plain.linkHighlightColor = .red; plain.linkHighlightCornerRadius = 0
            #expect(plain.linkHighlightColor == .red && plain.linkHighlightCornerRadius == 0)
        }
    }
#endif

@Suite("Line renderer")
@MainActor
struct LitextLineRendererTests {
    private static func renderPixels(_ layout: TextLabel.Layout) -> [UInt8] {
        let ctx = makeBitmapContext(width: 200, height: 200, alphaInfo: .premultipliedLast)
        layout.draw(in: ctx)
        guard let data = ctx.data else { return [] }
        return Array(UnsafeBufferPointer(start: data.bindMemory(to: UInt8.self, capacity: 200 * 200 * 4), count: 200 * 200 * 4))
    }

    @Test func `renderer ordering, default parity, glyph suppression, and view forwarding`() {
        let twoLine = makeTestLayout(testText("first line\nsecond line"), width: 200, height: 1000)
        let rec = RecordingRenderer(); rec.movesTextPosition = true; twoLine.lineRenderer = rec
        _ = Self.renderPixels(twoLine)
        #expect(rec.steps == [.background(0), .glyphs(0), .background(1), .glyphs(1)] && rec.glyphPositions == twoLine.layoutLines.map(\.baselineOrigin))

        let oneLine = makeTestLayout(testText("Hello, world"), width: 200, height: 1000)
        let expected = Self.renderPixels(oneLine)
        #expect(expected.contains { $0 != 0 })
        oneLine.lineRenderer = TextLabel.LineRenderer()
        #expect(Self.renderPixels(oneLine) == expected)
        let silent = RecordingRenderer(); silent.drawsGlyphs = false; oneLine.lineRenderer = silent
        #expect(!Self.renderPixels(oneLine).contains { $0 != 0 })

        #if !os(watchOS)
            let renderer = TextLabel.LineRenderer()
            for label in [TextLabelView(attributedText: NSAttributedString(string: "One")), ProbeLayoutLabel(attributedText: NSAttributedString(string: "One"))] {
                label.lineRenderer = renderer; #expect(label.textLayout.lineRenderer === renderer)
                label.attributedText = NSAttributedString(string: "Two")
                #expect(label.textLayout.lineRenderer === renderer && (!(label is ProbeLayoutLabel) || label.textLayout is ProbeLayoutLabel.ProbeLayout))
                label.lineRenderer = nil; #expect(label.textLayout.lineRenderer == nil)
            }
        #endif
    }
}
