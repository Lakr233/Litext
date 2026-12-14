//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreText
@testable import Litext
import QuartzCore
import Testing
#if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
    import UIKit
#endif

#if !os(watchOS)
    @MainActor
    private func regionIdentities(_ label: TextLabelView) -> Set<ObjectIdentifier> {
        Set(label.highlightRegions.map(ObjectIdentifier.init))
    }

    private final class IntrinsicSizeCountingLabel: TextLabelView {
        var invalidationCount = 0
        override func invalidateIntrinsicContentSize() {
            invalidationCount += 1; super.invalidateIntrinsicContentSize()
        }
    }

    @MainActor
    @Test func `frame moves, resizes, equal text, reload, and non-reflow invalidation`() {
        let linked = testLinkedText("Leading ", link: "link", url: "https://example.com/moved", suffix: " trailing")
        let label = makeLaidOutTestLabel(linked, size: CGSize(width: 200, height: 60))
        let layoutBefore = label.textLayout, idsBefore = regionIdentities(label), rectsBefore = label.highlightRegions.first?.rects
        #expect(!idsBefore.isEmpty)

        label.frame = CGRect(x: 37, y: 91, width: 200, height: 60); performLayoutPass(label)
        #expect(label.textLayout === layoutBefore && regionIdentities(label) == idsBefore && label.highlightRegions.first?.rects == rectsBefore)

        label.invalidateTextLayout(); performLayoutPass(label)
        #expect(regionIdentities(label) == idsBefore)

        label.reloadTextLayout(); #expect(label.flags.layoutIsDirty); performLayoutPass(label)
        #expect(regionIdentities(label).isDisjoint(with: idsBefore) && !regionIdentities(label).isEmpty)

        let idsReloaded = regionIdentities(label)
        label.frame = CGRect(x: 0, y: 0, width: 120, height: 90); performLayoutPass(label)
        #expect(label.textLayout.containerSize == CGSize(width: 120, height: 90) && regionIdentities(label).isDisjoint(with: idsReloaded))

        let plain = makeLaidOutTestLabel(testText("Hello Litext"), size: CGSize(width: 200, height: 60))
        let plainLayout = plain.textLayout
        plain.attributedText = testText("Hello Litext"); #expect(plain.textLayout === plainLayout && !plain.flags.layoutIsDirty)
        plain.attributedText = testText("Different"); #expect(plain.textLayout !== plainLayout && plain.textLayout.attributedString.string == "Different")
    }

    @MainActor
    @Test func `phase separation: stale bounds skip draw, height-only keeps intrinsic size, sibling selection & reflow`() {
        let wrapping = testText(String(repeating: "wrap me across several lines please. ", count: 12))
        let label = makeLaidOutTestLabel(wrapping, size: CGSize(width: 300, height: 200), selectable: true)
        #expect(label.canDrawTextLayout)
        label.frame = CGRect(x: 0, y: 0, width: 300, height: 420)
        #expect(label.textLayout.containerSize != label.bounds.size && !label.canDrawTextLayout)
        performLayoutPass(label); #expect(label.textLayout.containerSize == label.bounds.size && label.canDrawTextLayout)

        label.selectionBackgroundColor = .systemBlue; label.selectionRange = NSRange(location: 0, length: 40)
        let boxBefore = label.selectionLayer?.path?.boundingBox
        label.frame = CGRect(x: 0, y: 0, width: 200, height: 300); performLayoutPass(label)
        let boxAfter = label.selectionLayer?.path?.boundingBox
        #expect(boxBefore != nil && boxAfter != nil && boxAfter != boxBefore)

        let counting = IntrinsicSizeCountingLabel(attributedText: testText(String(repeating: "measure me. ", count: 20)))
        counting.preferredMaxLayoutWidth = 240; counting.frame = CGRect(x: 0, y: 0, width: 240, height: 100); performLayoutPass(counting)
        let intrinsic = counting.intrinsicContentSize; counting.invalidationCount = 0
        counting.frame = CGRect(x: 0, y: 0, width: 240, height: 400); performLayoutPass(counting)
        #expect(counting.intrinsicContentSize == intrinsic && counting.invalidationCount == 0)
        counting.preferredMaxLayoutWidth = 160; performLayoutPass(counting)
        #expect(counting.intrinsicContentSize.height > intrinsic.height)
        counting.invalidationCount = 0; counting.frame = CGRect(x: 0, y: 0, width: 180, height: 400); performLayoutPass(counting)
        #expect(counting.invalidationCount > 0)

        let first = makeLaidOutTestLabel(testText("first label text"), size: CGSize(width: 300, height: 60), selectable: true)
        let second = makeLaidOutTestLabel(testText("second label text"), size: CGSize(width: 300, height: 60), selectable: true)
        first.selectionRange = NSRange(location: 0, length: 5); #expect(first.selectionRange != nil)
        second.frame = CGRect(x: 0, y: 80, width: 260, height: 60); performLayoutPass(second); #expect(first.selectionRange != nil)
        second.selectionRange = NSRange(location: 0, length: 6); #expect(first.selectionRange == nil)
    }

    #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
        private final class DisplayCountingLabel: TextLabelView {
            var displayRequestCount = 0
            override func setNeedsDisplay() {
                displayRequestCount += 1; super.setNeedsDisplay()
            }
        }

        @MainActor
        @Test func `window moves preserve layout unless size, appearance, or display scale changed`() {
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 200)); TestWindows.keepAlive(window)
            let label = DisplayCountingLabel(attributedText: testLinkedText("Leading ", link: "link", url: "https://example.com/moved", suffix: " trailing"))
            label.frame = CGRect(x: 0, y: 0, width: 200, height: 60)
            func attachAndLayout() {
                window.addSubview(label); window.layoutIfNeeded(); label.layoutIfNeeded()
            }
            attachAndLayout()
            #expect(label.textLayout.containerSize == CGSize(width: 200, height: 60) && label.displayRequestCount > 0 && label.flags.laidOutDisplayScale == label.displayScale)

            let layoutBefore = label.textLayout, idsBefore = regionIdentities(label)
            label.displayRequestCount = 0; label.removeFromSuperview(); #expect(!label.flags.layoutIsDirty)
            window.addSubview(label); #expect(!label.flags.layoutIsDirty); window.layoutIfNeeded(); label.layoutIfNeeded()
            #expect(label.textLayout === layoutBefore && regionIdentities(label) == idsBefore && label.displayRequestCount == 0)

            label.removeFromSuperview(); label.displayRequestCount = 0; label.frame = CGRect(x: 0, y: 0, width: 120, height: 90); attachAndLayout()
            #expect(label.textLayout.containerSize == CGSize(width: 120, height: 90) && label.displayRequestCount > 0)

            window.overrideUserInterfaceStyle = .light; window.layoutIfNeeded(); label.layoutIfNeeded()
            label.removeFromSuperview(); label.displayRequestCount = 0; window.overrideUserInterfaceStyle = .dark; attachAndLayout()
            #expect(label.traitCollection.userInterfaceStyle == .dark && label.displayRequestCount > 0)

            label.removeFromSuperview(); label.displayRequestCount = 0; label.flags.laidOutDisplayScale = label.displayScale + 1
            window.addSubview(label); #expect(label.flags.layoutIsDirty); window.layoutIfNeeded(); label.layoutIfNeeded()
            #expect(label.flags.laidOutDisplayScale == label.displayScale && label.displayRequestCount > 0)
        }
    #endif
#endif

@MainActor
@Test func `measurement cache, highlight guards, subrange rects, and changed attachment metrics`() throws {
    let layout = TextLabel.Layout(attributedString: testText(String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 8)))
    let cWide = CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude), cNarrow = CGSize(width: 140, height: CGFloat.greatestFiniteMagnitude)
    let wide = layout.sizeThatFits(cWide), narrow = layout.sizeThatFits(cNarrow)
    #expect(narrow.height > wide.height)
    (0 ..< 4).forEach { _ in #expect(layout.sizeThatFits(cWide) == wide && layout.sizeThatFits(cNarrow) == narrow) }
    layout.invalidateLayout()
    #expect(layout.sizeThatFits(cWide) == wide && layout.sizeThatFits(cNarrow) == narrow)

    let evict = TextLabel.Layout(attributedString: testText(String(repeating: "Litext measures text with CoreText. ", count: 10)))
    let widths: [CGFloat] = [320, 280, 240, 200, 160, 120]
    let expected = widths.map { evict.sizeThatFits(CGSize(width: $0, height: .greatestFiniteMagnitude)) }
    #expect(zip(widths, expected).allSatisfy { evict.sizeThatFits(CGSize(width: $0, height: .greatestFiniteMagnitude)) == $1 })

    // Highlight guards.
    #expect(makeTestLayout(testText("Plain text carries no links and no attachments."), width: 200, height: 80, updateHighlights: true).highlightRegions.isEmpty)
    let url = try #require(URL(string: "https://example.com/kept"))
    let urlRegion = try #require(makeTestLayout(testLinkedText("See ", link: "this link", url: url.absoluteString), width: 200, height: 80, updateHighlights: true).highlightRegions.first)
    #expect(urlRegion.kind == .link && urlRegion.attributes[.link] as? URL == url && !urlRegion.rects.isEmpty)
    #expect(makeTestLayout(TextLabel.Attachment(size: CGSize(width: 24, height: 16)).attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16)]), width: 200, height: 80, updateHighlights: true).highlightRegions.contains { $0.kind == .attachment })
    let strLink = NSMutableAttributedString(attributedString: testText("See "))
    strLink.append(NSAttributedString(string: "this link", attributes: [.font: PlatformFont.systemFont(ofSize: 16), .link: "https://example.com/string"]))
    let strRegion = try #require(makeTestLayout(strLink, width: 200, height: 80, updateHighlights: true).highlightRegions.first)
    #expect(strRegion.kind == .link && strRegion.linkURL == URL(string: "https://example.com/string"))

    // Selection rects for subranges match their lines.
    let subText = testText(String(repeating: "wrap me across several lines please. ", count: 12))
    let subLayout = makeTestLayout(subText, width: 200, height: 2000), lineRects = subLayout.rects(for: NSRange(location: 0, length: subText.length))
    #expect(lineRects.count > 3)
    for loc in stride(from: 0, to: subText.length, by: 7) {
        let rs = subLayout.rects(for: NSRange(location: loc, length: 1))
        #expect(rs.count == 1 && lineRects.contains { $0.minY == rs[0].minY && $0.contains(CGPoint(x: rs[0].midX, y: rs[0].midY)) })
    }
    #expect(subLayout.rects(for: NSRange(location: subText.length - 1, length: 1)).first?.minY == lineRects.last?.minY && subLayout.rects(for: NSRange(location: 10, length: 0)).isEmpty)

    // Stored and computed attachment metrics after invalidateLayout.
    let stored = TextLabel.Attachment(size: CGSize(width: 60, height: 40)), storedText = NSMutableAttributedString(attributedString: testText("before "))
    storedText.append(stored.attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16)])); storedText.append(testText(" after"))
    let c300 = CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude), sLayout = TextLabel.Layout(attributedString: storedText), before = sLayout.sizeThatFits(c300)
    stored.size = CGSize(width: 200, height: 120); sLayout.invalidateLayout(); let after = sLayout.sizeThatFits(c300)
    #expect(after == TextLabel.Layout(attributedString: storedText).sizeThatFits(c300) && after.height > before.height && after.width > before.width)

    let comp = ComputedTestAttachment(width: 20, height: 20), compText = NSMutableAttributedString(attributedString: testText("A"))
    compText.append(comp.attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16)]))
    let unc = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude), cLayout = TextLabel.Layout(attributedString: compText), beforeC = cLayout.sizeThatFits(unc)
    comp.dynamicSize.width = 200; cLayout.invalidateLayout()
    #expect(cLayout.sizeThatFits(unc).width > beforeC.width + 100 && TextLabel.Layout(attributedString: compText).sizeThatFits(unc).width > beforeC.width + 100)
}
