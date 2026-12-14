//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreGraphics
import Foundation
@testable import Litext
import Testing

@MainActor
@Suite("Repo policy invariants")
struct RepoPolicyTests {
    @Test func `zero width is unconstrained for measurement and layout`() {
        let text = testText("First line wraps when constrained to a narrow width\nSecond paragraph")
        let layout = TextLabel.Layout(attributedString: text)
        let unconstrained = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let natural = layout.sizeThatFits(unconstrained)
        #expect(natural.isCleanFinite && natural.width > 0 && natural.height > 0)
        #expect(layout.sizeThatFits(.zero) == natural)
        #expect(layout.sizeThatFits(CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude)) == natural)

        layout.containerSize = CGSize(width: 0, height: 200)
        let ref = makeTestLayout(text, width: .greatestFiniteMagnitude, height: 200)
        #expect(layout.visibleLineCount(in: nil) == 2 && layout.visibleLineCount(in: nil) == ref.visibleLineCount(in: nil))

        #if !os(watchOS)
            let label = TextLabelView(attributedText: text)
            let labelNatural = label.sizeThatFits(unconstrained)
            #expect(label.sizeThatFits(.zero) == labelNatural)
            #expect(label.sizeThatFits(CGSize(width: -10, height: 0)) == labelNatural)
        #endif
    }

    @Test func `invalid sizes skip measurement, layout, and drawing cleanly`() {
        let text = testText("Invalid size handling check")
        let invalidSizes = [
            CGSize(width: CGFloat.nan, height: 100),
            CGSize(width: 100, height: CGFloat.nan),
            CGSize(width: -1, height: 100),
            CGSize(width: 100, height: -1),
            CGSize(width: CGFloat.infinity, height: 100),
            CGSize(width: 100, height: -CGFloat.infinity),
        ]
        for size in invalidSizes {
            #expect(!size.isValidLayoutSize)
            let layout = makeTestLayout(text, width: 200, height: 100)
            #expect(layout.visibleLineCount(in: nil) > 0)
            #expect(layout.sizeThatFits(size) == .zero)
            layout.containerSize = size
            #expect(layout.visibleLineCount(in: nil) == 0)
            #expect(layout.rects(for: NSRange(location: 0, length: text.length)).isEmpty)
            #expect(layout.textIndex(at: CGPoint(x: 10, y: 10)) == nil)
            #expect(layout.characterIndex(at: CGPoint(x: 10, y: 10)) == nil)
            #expect(inkedPixels { layout.draw(in: $0, visibleRect: nil) } == 0)
        }
    }

    @Test func `reloading layout after in-place attachment mutation refreshes metrics without leaking`() {
        #if !os(watchOS)
            let label = TextLabelView()
            label.frame = CGRect(x: 0, y: 0, width: 320, height: 120)
            var weakAttachment: WeakBox<TextLabel.Attachment>?
            var weakView: WeakBox<PlatformView>?
            autoreleasepool {
                let attachment = TextLabel.Attachment(size: CGSize(width: 20, height: 16))
                let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 20, height: 16))
                attachment.view = view
                attachment.descent = 0
                weakAttachment = WeakBox(attachment)
                weakView = WeakBox(view)

                let text = NSMutableAttributedString(string: "Tall ", attributes: [.font: PlatformFont.systemFont(ofSize: 32)])
                appendAttachment(to: text, attachment)
                label.attributedText = text
                let before = label.sizeThatFits(CGSize(width: 320, height: 0))

                attachment.size = CGSize(width: 120, height: 56)
                attachment.descent = 12
                label.reloadTextLayout()
                let after = label.sizeThatFits(CGSize(width: 320, height: 0))
                #expect(after.width > before.width + 60 && after.height > before.height + 10)

                label.attributedText = NSAttributedString(string: "Cleared")
                label.reloadTextLayout()
                evictCoreTextLastTypesetAttributes()
            }
            evictCoreTextLastTypesetAttributes()
            #expect(weakAttachment?.value == nil)
            #expect(weakView?.value == nil)
        #endif
    }

    @Test func `unbounded heights produce finite geometry on very tall text`() {
        let lines = 600
        let text = testText(Array(repeating: "A", count: lines).joined(separator: "\n"), size: 2000)
        let layout = TextLabel.Layout(attributedString: text)
        let measured = layout.sizeThatFits(CGSize(width: 4000, height: CGFloat.greatestFiniteMagnitude))
        #expect(measured.isCleanFinite && measured.height > 1_000_000)

        layout.containerSize = CGSize(width: 4000, height: CGFloat.greatestFiniteMagnitude)
        let layoutLines = layout.layoutLines
        #expect(layoutLines.count == lines)
        #expect(layoutLines.allSatisfy { $0.rect.isCleanFinite && $0.baselineOrigin.x.isFinite && $0.baselineOrigin.y.isFinite })
    }

    @Test func `evictCoreTextLastTypesetAttributes allows attachment deallocation`() {
        var weakAttachment: WeakBox<TextLabel.Attachment>?
        autoreleasepool {
            let attachment = TextLabel.Attachment(size: CGSize(width: 24, height: 24))
            let text = uniqueText()
            appendAttachment(to: text, attachment)
            let layout = makeTestLayout(text, width: 240, height: 100, updateHighlights: true)
            #expect(layout.highlightRegions.contains { $0.kind == .attachment })
            weakAttachment = WeakBox(attachment)
        }
        evictCoreTextLastTypesetAttributes()
        #expect(weakAttachment?.value == nil)
    }
}
