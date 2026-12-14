//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreGraphics
import CoreText
@testable import Litext
import Testing

@MainActor
@Suite("Layout lifetime", .tags(.memory))
struct LitextLayoutLifetimeTests {
    private func exercise(_ layout: TextLabel.Layout, width: CGFloat = 240) {
        let size = layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        layout.containerSize = CGSize(width: width, height: size.height)
        layout.updateHighlightRegions()
        layout.draw(in: makeBitmapContext(width: max(1, Int(size.width.rounded(.up))), height: max(1, Int(size.height.rounded(.up))), alphaInfo: .premultipliedLast))
        _ = layout.layoutRuns(matching: .link); _ = layout.rects(for: NSRange(location: 0, length: 4))
    }

    @Test func `layouts, framesetters, lines, attachments, and highlight regions deallocate`() throws {
        var wl: WeakBox<TextLabel.Layout>?, wf: WeakBox<CTFramesetter>?, wn: WeakBox<CTLine>?
        try autoreleasepool {
            let text = uniqueText(length: 300); appendLink(to: text)
            let layout = TextLabel.Layout(attributedString: text); exercise(layout)
            wl = WeakBox(layout); wf = try WeakBox(layoutFramesetter(layout)); wn = try WeakBox(#require(layoutLines(layout).first))
        }
        #expect(wl?.value == nil && wf?.value == nil && wn?.value == nil)

        let rebuilt = TextLabel.Layout(attributedString: uniqueText(length: 200)); exercise(rebuilt)
        var oldFS: [WeakBox<CTFramesetter>] = []
        for _ in 0 ..< 100 {
            try autoreleasepool { try oldFS.append(WeakBox(layoutFramesetter(rebuilt))); rebuilt.invalidateLayout() }
        }
        let current = try layoutFramesetter(rebuilt)
        #expect(oldFS.allSatisfy { $0.value == nil && $0.value !== current })

        var layouts: [WeakBox<TextLabel.Layout>] = [], framesetters: [WeakBox<CTFramesetter>] = []
        try autoreleasepool {
            for _ in 0 ..< 200 {
                let text = uniqueText(length: 120); appendLink(to: text)
                let l = TextLabel.Layout(attributedString: text); exercise(l, width: .random(in: 80 ... 400))
                layouts.append(WeakBox(l)); try framesetters.append(WeakBox(layoutFramesetter(l)))
            }
        }
        #expect(layouts.allSatisfy { $0.value == nil } && framesetters.allSatisfy { $0.value == nil })

        var wa: WeakBox<TextLabel.Attachment>?, wal: WeakBox<TextLabel.Layout>?
        autoreleasepool {
            let att = TextLabel.Attachment(size: CGSize(width: 30, height: 20)), text = uniqueText(); appendAttachment(to: text, att)
            let l = TextLabel.Layout(attributedString: text); exercise(l)
            #expect(l.highlightRegions.contains { $0.kind == .attachment })
            wal = WeakBox(l); wa = WeakBox(att)
        }
        #expect(wal?.value == nil); evictCoreTextLastTypesetAttributes(); #expect(wa?.value == nil)

        var regions: [TextLabel.HighlightRegion] = [], wreg: WeakBox<TextLabel.Layout>?
        autoreleasepool {
            let text = uniqueText(); appendLink(to: text)
            let l = TextLabel.Layout(attributedString: text); exercise(l); regions = l.highlightRegions; wreg = WeakBox(l)
        }
        #expect(!regions.isEmpty && wreg?.value == nil)
    }

    @Test func `measurement cache stays capped across 1,000 widths`() throws {
        let layout = TextLabel.Layout(attributedString: uniqueText(length: 400))
        for i in 0 ..< 1000 {
            _ = layout.sizeThatFits(CGSize(width: 100 + CGFloat(i) * 0.5, height: .greatestFiniteMagnitude))
            _ = layout.sizeThatFits(CGSize(width: 100 + CGFloat(i) * 0.5, height: 10 + CGFloat(i)))
        }
        let count = try measurementHistoryCount(layout)
        #expect(count > 0 && count <= 4)

        #if !os(watchOS)
            let label = makeLaidOutTestLabel(uniqueText(length: 400))
            for i in 0 ..< 1000 {
                label.preferredMaxLayoutWidth = 100 + CGFloat(i); _ = label.intrinsicContentSize
                if i.isMultiple(of: 10) {
                    label.frame.size.width = 100 + CGFloat(i); performLayoutPass(label)
                }
            }
            #expect(try measurementHistoryCount(label.textLayout) <= 4)
        #endif
    }

    @Test func `computed, shared, and off-main attachments maintain retain counts and deallocate`() async throws {
        var weakComp: WeakBox<ComputedTestAttachment>?
        try autoreleasepool {
            let att = ComputedTestAttachment(width: 10, height: 12), l = TextLabel.Layout(attributedString: att.attributedString())
            exercise(l)
            let firstRun = try #require(l.layoutRuns(matching: .litextAttachment).first)
            #expect(firstRun.rect.width == 10)
            att.dynamicSize.width = 44; l.invalidateLayout()
            let secondRun = try #require(l.layoutRuns(matching: .litextAttachment).first)
            #expect(secondRun.rect.width == 44)
            weakComp = WeakBox(att)
        }
        evictCoreTextLastTypesetAttributes(); #expect(weakComp?.value == nil)

        let shared = TextLabel.Attachment(size: CGSize(width: 21, height: 13)), baseCount = try runMetricsRetainCount(shared), del = shared.runDelegate
        #expect(try runMetricsRetainCount(shared) == baseCount + 1)
        autoreleasepool {
            let ls = (0 ..< 100).map { _ -> TextLabel.Layout in
                let t = uniqueText(); appendAttachment(to: t, shared); appendAttachment(to: t, shared)
                let l = TextLabel.Layout(attributedString: t); exercise(l); return l
            }
            ls.shuffled().forEach { $0.invalidateLayout() }
        }
        #expect(try shared.runDelegate === del && runMetricsRetainCount(shared) == baseCount + 1)
        shared.size = CGSize(width: 33, height: 17)
        let check = TextLabel.Layout(attributedString: shared.attributedString()); exercise(check)
        let run = try #require(check.layoutRuns(matching: .litextAttachment).first)
        #expect(run.rect.width == 33 && abs(run.rect.height - 17) < 0.001)

        let holder = autoreleasepool { Locked<NSAttributedString?>(TextLabel.Attachment(size: CGSize(width: 21, height: 13)).attributedString()) }
        let width = await Task.detached {
            let w = autoreleasepool { holder.withLock { $0 }.map { CTLineGetTypographicBounds(CTLineCreateWithAttributedString($0), nil, nil, nil) } ?? 0.0 }
            autoreleasepool { _ = holder.take() }
            return w
        }.value
        #expect(width == 21 && holder.withLock { $0 } == nil)
    }
}

#if !os(watchOS)
    @MainActor
    @Suite("Attachment lifetime in labels", .tags(.memory))
    struct LitextAttachmentLifetimeTests {
        private func textWith(_ attachment: TextLabel.Attachment, link: Bool = false) -> NSAttributedString {
            let text = uniqueText(); appendAttachment(to: text, attachment); if link {
                appendLink(to: text)
            }; return text
        }

        @Test func `attachment view ownership across removal, reuse, and sharing`() async throws {
            let v1 = PlatformView(), a1 = TextLabel.Attachment(size: CGSize(width: 26, height: 18), view: v1)
            let weakFirst = autoreleasepool { () -> WeakBox<TextLabelView> in
                let l = makeLaidOutTestLabel(textWith(a1))
                #expect(v1.superview === l && l.attachmentViews.contains(v1))
                l.attributedText = uniqueText(); performLayoutPass(l)
                #expect(v1.superview == nil && l.attachmentViews.isEmpty && !l.subviews.contains(v1))
                l.attributedText = textWith(a1); performLayoutPass(l)
                #expect(v1.superview === l && v1.frame.size == CGSize(width: 26, height: 18))
                return WeakBox(l)
            }
            #expect(weakFirst.value == nil && v1.superview == nil)

            await yieldToMainActor()
            let reused = makeLaidOutTestLabel(textWith(a1))
            #expect(v1.superview === reused && v1.frame.size == CGSize(width: 26, height: 18))
            #expect(try #require(reused.highlightRegions.first { $0.kind == .attachment }).attributes[.litextAttachment] as? TextLabel.Attachment === a1)

            // Dropping a shared attachment leaves its view in the other label.
            let second = makeLaidOutTestLabel(textWith(a1))
            #expect(v1.superview === second)
            reused.attributedText = uniqueText(); performLayoutPass(reused)
            #expect(v1.superview === second && second.attachmentViews.contains(v1))

            // 100 labels sharing one attachment.
            let v2 = PlatformView(), a2 = TextLabel.Attachment(size: CGSize(width: 19, height: 15), view: v2), base = try runMetricsRetainCount(a2)
            let weakLabels = autoreleasepool {
                let ls = (0 ..< 100).map { i -> TextLabelView in let l = makeLaidOutTestLabel(textWith(a2, link: i.isMultiple(of: 2))); render(l); return l }
                #expect(v2.superview === ls.last)
                ls.shuffled().forEach { $0.reloadTextLayout(); performLayoutPass($0) }
                return ls.map(WeakBox.init)
            }
            #expect(try weakLabels.allSatisfy { $0.value == nil } && v2.superview == nil && runMetricsRetainCount(a2) == base + 1)
            await yieldToMainActor()
            a2.size = CGSize(width: 31, height: 15)
            let final = makeLaidOutTestLabel(textWith(a2)); render(final)
            #expect(try v2.superview === final && v2.frame.width == 31 && (#require(final.layoutRuns(matching: .litextAttachment).first).rect.width) == 31)
        }
    }
#endif
