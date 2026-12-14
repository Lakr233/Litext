//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreText
import Foundation
@testable import Litext
import Testing

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

@MainActor
@Suite("Typesetting reuse")
struct LitextTypesettingReuseTests {
    private static let words = ["streaming", "text", "layout", "CoreText", "paragraph", "line", "glyph", "中文混排", "日本語の文章", "emoji 🎉", "👩‍👩‍👧", "a", "fine-grained", "tab\there"]

    private static func paragraph(_ rng: inout SeededGenerator, attachments: [TextLabel.Attachment]) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        var font = PlatformFont.systemFont(ofSize: 15)
        switch Int.random(in: 0 ..< 6, using: &rng) {
        case 0: font = PlatformFont.boldSystemFont(ofSize: 24); style.paragraphSpacingBefore = 12; style.paragraphSpacing = 6
        case 1: style.headIndent = 18; style.firstLineHeadIndent = 18; style.paragraphSpacing = 4
        case 2: style.lineHeightMultiple = 1.4; style.paragraphSpacing = 10
        case 3: style.minimumLineHeight = 22; style.maximumLineHeight = 22
        case 4: style.firstLineHeadIndent = 24; style.lineSpacing = 3
        default: style.paragraphSpacing = 8
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: style], text = NSMutableAttributedString()
        for _ in 0 ..< Int.random(in: 3 ..< 33, using: &rng) {
            let word = words.randomElement(using: &rng)! + " "
            switch Int.random(in: 0 ..< 12, using: &rng) {
            case 0: var a = attrs; a[.link] = URL(string: "https://example.com")!; text.append(NSAttributedString(string: word, attributes: a))
            case 1: var a = attrs; a[.font] = PlatformFont.monospacedSystemFont(ofSize: 14, weight: .regular); text.append(NSAttributedString(string: word, attributes: a))
            case 2 where !attachments.isEmpty: text.append(attachments.randomElement(using: &rng)!.attributedString(attributes: attrs))
            default: text.append(NSAttributedString(string: word, attributes: attrs))
            }
        }
        text.append(NSAttributedString(string: ["\n", "\n", "\n", "\r\n", "\u{2029}"].randomElement(using: &rng)!, attributes: attrs))
        return text
    }

    private static func layOut(_ layout: TextLabel.Layout, width: CGFloat) {
        layout.containerSize = CGSize(width: width, height: ceil(layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
        layout.updateHighlightRegions()
    }

    @discardableResult
    private static func expectSameLayout(_ reused: TextLabel.Layout, _ fresh: TextLabel.Layout, width: CGFloat, context: String, sourceLocation: SourceLocation = #_sourceLocation) -> Bool {
        let probe = CGSize(width: width, height: .greatestFiniteMagnitude)
        guard reused.sizeThatFits(probe) == fresh.sizeThatFits(probe) else { Issue.record("size mismatch — \(context)", sourceLocation: sourceLocation); return false }
        let rLines = reused.layoutLines, fLines = fresh.layoutLines
        guard rLines.count == fLines.count else { Issue.record("\(rLines.count) vs \(fLines.count) lines — \(context)", sourceLocation: sourceLocation); return false }
        for (l, r) in zip(rLines, fLines) {
            guard l.stringRange == r.stringRange, abs(l.baselineOrigin.x - r.baselineOrigin.x) < 1e-6, abs(l.baselineOrigin.y - r.baselineOrigin.y) < 1e-6, abs(l.rect.minY - r.rect.minY) < 1e-6, abs(l.rect.height - r.rect.height) < 1e-6, abs(l.rect.width - r.rect.width) < 1e-6 else {
                Issue.record("line \(l.index) differs — \(context)", sourceLocation: sourceLocation); return false
            }
        }
        guard reused.highlightRegions.map(\.stringRange).sorted(by: { $0.location < $1.location }) == fresh.highlightRegions.map(\.stringRange).sorted(by: { $0.location < $1.location }) else {
            Issue.record("highlight regions differ — \(context)", sourceLocation: sourceLocation); return false
        }
        return true
    }

    private static func checkReuse(from original: NSAttributedString, to updated: NSAttributedString, fromWidth: CGFloat = 200, toWidth: CGFloat = 200, expectReused: Bool? = nil, context: String, beforeReuse: () -> Void = {}, sourceLocation: SourceLocation = #_sourceLocation) {
        let previous = TextLabel.Layout(attributedString: original); layOut(previous, width: fromWidth)
        beforeReuse()
        let reused = TextLabel.Layout(attributedString: updated); reused.reuseTypesetting(from: previous); layOut(reused, width: toWidth)
        let fresh = TextLabel.Layout(attributedString: updated); layOut(fresh, width: toWidth)
        if let expectReused {
            #expect(expectReused ? reused.reusedLineCount > 0 : reused.reusedLineCount == 0, "\(context)", sourceLocation: sourceLocation)
        }
        expectSameLayout(reused, fresh, width: toWidth, context: context, sourceLocation: sourceLocation)
    }

    private static let onePass = TextLabel.Layout.PassPolicy(workPerPass: .max / 4, minimumPassLength: 0, maximumPasses: 1)

    private static func document(_ rng: inout SeededGenerator, paragraphs: Int, attachments: [TextLabel.Attachment]) -> NSMutableAttributedString {
        let doc = NSMutableAttributedString()
        (0 ..< paragraphs).forEach { _ in doc.append(paragraph(&rng, attachments: attachments)) }
        return doc
    }

    @Test func `streamed text lays out like text typeset whole`() async throws {
        let seeds = StressMode.environment["LITEXT_FUZZ_SEED"].flatMap(UInt64.init).map { [$0] } ?? Array(1 ... 6)
        let iterations = StressMode.environment["LITEXT_FUZZ_ITERATIONS"].flatMap(Int.init) ?? 1
        var reusedLines = 0
        for seed in seeds {
            for iter in 0 ..< iterations {
                await Task.yield()
                var rng = SeededGenerator(seed: seed &+ UInt64(iter) &* 7919)
                let attachments = [TextLabel.Attachment(size: CGSize(width: 18, height: 18)), TextLabel.Attachment(size: CGSize(width: 240, height: 64))]
                let doc = Self.document(&rng, paragraphs: 24, attachments: attachments)
                let width: CGFloat = try #require([180, 320, 375.5, 600].randomElement(using: &rng))
                var previous: TextLabel.Layout?, cut = 0
                while cut < doc.length {
                    cut = min(doc.length, cut + Int.random(in: 1 ... 60, using: &rng))
                    let prefix = doc.attributedSubstring(from: NSRange(location: 0, length: cut))
                    let reused = TextLabel.Layout(attributedString: prefix)
                    if let previous {
                        reused.reuseTypesetting(from: previous)
                    }
                    Self.layOut(reused, width: width); reusedLines += reused.reusedLineCount
                    let fresh = TextLabel.Layout(attributedString: prefix); Self.layOut(fresh, width: width)
                    guard Self.expectSameLayout(reused, fresh, width: width, context: "seed \(seed) iter \(iter) width \(width) len \(cut)") else { return }
                    previous = reused
                }
            }
        }
        #expect(reusedLines > 0)
    }

    @Test func `invalidation scenarios and retained-text memory bound`() {
        let paras = (0 ..< 12).map { "Paragraph \($0) with enough words to wrap at a narrow width.\n" }
        var edited = paras; edited[6] = "An edited paragraph in the middle.\n"
        Self.checkReuse(from: testText(paras.joined(), size: 15), to: testText(edited.joined(), size: 15), expectReused: true, context: "middle edit")

        let plain = testText((0 ..< 8).map { "Paragraph \($0) with some words.\n" }.joined(), size: 15)
        let restyled = NSMutableAttributedString(attributedString: plain)
        restyled.addAttribute(.font, value: PlatformFont.boldSystemFont(ofSize: 20), range: NSRange(location: 0, length: 9))
        restyled.append(testText("More.", size: 15))
        Self.checkReuse(from: plain, to: restyled, expectReused: false, context: "restyled prefix")

        let att = TextLabel.Attachment(size: CGSize(width: 40, height: 20)), font = PlatformFont.systemFont(ofSize: 15)
        let attText = NSMutableAttributedString(attributedString: testText("Before.\n", font: font))
        attText.append(att.attributedString(attributes: [.font: font])); attText.append(testText("\nAfter the attachment.\nTail paragraph.\n", font: font))
        let longerAtt = NSMutableAttributedString(attributedString: attText); longerAtt.append(testText("More.", font: font))
        Self.checkReuse(from: attText, to: longerAtt, context: "resized attachment") { att.size = CGSize(width: 40, height: 80) }

        let wrap = (0 ..< 8).map { "Paragraph \($0) with some words to wrap.\n" }.joined()
        Self.checkReuse(from: testText(wrap, size: 15), to: testText(wrap + "More.", size: 15), fromWidth: 200, toWidth: 260, expectReused: false, context: "other width")

        var memText = ""; var prev: TextLabel.Layout?
        for i in 0 ..< 300 {
            memText += "Paragraph \(i) streams in.\n"
            let l = TextLabel.Layout(attributedString: testText(memText, size: 15))
            if let prev {
                l.reuseTypesetting(from: prev)
            }
            Self.layOut(l, width: 300)
            #expect(l.retainedTextLength <= 4 * (memText as NSString).length)
            prev = l
        }

        #if !os(watchOS)
            let label = TextLabelView(); label.frame = CGRect(x: 0, y: 0, width: 320, height: 2000)
            var streamed = "", reusedUpdates = 0
            for i in 0 ..< 40 {
                streamed += "Paragraph \(i) streams onto the end of the label, one piece after another.\n"
                label.attributedText = testText(streamed, size: 15); _ = label.intrinsicContentSize; performLayoutPass(label)
                if label.textLayout.reusedLineCount > 0 {
                    reusedUpdates += 1
                }
            }
            #expect(reusedUpdates > 20)
            let fresh = makeTestLayout(label.attributedText, width: label.textLayout.containerSize.width, height: label.textLayout.containerSize.height)
            #expect(fresh.layoutLines.map(\.stringRange) == label.textLayout.layoutLines.map(\.stringRange))
        #endif
    }

    private static func layOutOnePass(_ text: NSAttributedString, width: CGFloat) -> TextLabel.Layout {
        let whole = TextLabel.Layout(attributedString: text); whole.passPolicy = onePass; layOut(whole, width: width); return whole
    }

    @Test func `multi-pass typesetting matches one-pass across widths, resizes, and invalidation`() async throws {
        let seeds = StressMode.environment["LITEXT_FUZZ_SEED"].flatMap(UInt64.init).map { [$0] } ?? Array(1 ... 3)
        let iterations = StressMode.environment["LITEXT_FUZZ_ITERATIONS"].flatMap(Int.init) ?? 1
        let attachments = [TextLabel.Attachment(size: CGSize(width: 18, height: 18)), TextLabel.Attachment(size: CGSize(width: 240, height: 64))]
        var mostStatic = 0, mostResized = 0
        for seed in seeds {
            for iter in 0 ..< iterations {
                await Task.yield()
                var rng = SeededGenerator(seed: seed &+ UInt64(iter) &* 104_729)
                let text = Self.document(&rng, paragraphs: 60 + Int.random(in: 0 ..< 120, using: &rng), attachments: attachments)
                if Int.random(in: 0 ..< 3, using: &rng) == 0 {
                    text.deleteCharacters(in: NSRange(location: text.length - 1, length: 1))
                }
                for width: CGFloat in [180, 375.5, 600] {
                    for work in [8, 40, 400, 4000] {
                        let passes = TextLabel.Layout(attributedString: text)
                        passes.passPolicy = try .init(workPerPass: work, minimumPassLength: Int.random(in: 0 ..< 3, using: &rng) * 40, maximumPasses: #require([3, 12, 1000].randomElement(using: &rng)))
                        Self.layOut(passes, width: width); mostStatic = max(mostStatic, passes.typesettingPassCount)
                        let whole = Self.layOutOnePass(text, width: width); #expect(whole.typesettingPassCount == 1)
                        guard Self.expectSameLayout(passes, whole, width: width, context: "seed \(seed) iter \(iter) width \(width) work \(work)") else { return }
                    }
                }
                await Task.yield()
                var rRng = SeededGenerator(seed: seed &+ UInt64(iter) &* 15_485_863)
                let resizeText = Self.document(&rRng, paragraphs: 60 + Int.random(in: 0 ..< 60, using: &rRng), attachments: attachments)
                let resized = TextLabel.Layout(attributedString: resizeText)
                resized.passPolicy = try .init(workPerPass: #require([8, 40, 400].randomElement(using: &rRng)), minimumPassLength: 40, maximumPasses: 12)
                let widths: [CGFloat] = [600, 596, 180, 375.5, 600] + (0 ..< 3).map { _ in CGFloat(160 + Int.random(in: 0 ..< 500, using: &rRng)) }
                for (step, width) in widths.enumerated() {
                    if step == 6 {
                        resized.invalidateLayout()
                    }
                    Self.layOut(resized, width: width); mostResized = max(mostResized, resized.typesettingPassCount)
                    guard Self.expectSameLayout(resized, Self.layOutOnePass(resizeText, width: width), width: width, context: "resize seed \(seed) iter \(iter) step \(step) width \(width)") else { return }
                }
            }
        }
        #expect(mostStatic > 8 && mostResized > 4)
    }

    @Test func `streamed multi-pass text matches one-pass, folds updates, and stays bounded`() async throws {
        let seeds = StressMode.environment["LITEXT_FUZZ_SEED"].flatMap(UInt64.init).map { [$0] } ?? [UInt64(1)]
        let iterations = StressMode.environment["LITEXT_FUZZ_ITERATIONS"].flatMap(Int.init) ?? 1
        var reusedLines = 0, foldedUpdates = 0
        for seed in seeds {
            for iter in 0 ..< iterations {
                await Task.yield()
                var rng = SeededGenerator(seed: seed &+ UInt64(iter) &* 15_485_863)
                let doc = Self.document(&rng, paragraphs: 110, attachments: [TextLabel.Attachment(size: CGSize(width: 18, height: 18)), TextLabel.Attachment(size: CGSize(width: 240, height: 64))])
                let width: CGFloat = try #require([180, 320, 375.5, 600].randomElement(using: &rng))
                let policy = try TextLabel.Layout.PassPolicy(workPerPass: #require([20, 200, 2000].randomElement(using: &rng)), minimumPassLength: Int.random(in: 0 ..< 2, using: &rng) * 60, maximumPasses: #require([4, 12, 1000].randomElement(using: &rng)))
                var prev: TextLabel.Layout?, cut = 0
                while cut < doc.length {
                    cut = min(doc.length, cut + Int.random(in: 1 ... 400, using: &rng))
                    let prefix = doc.attributedSubstring(from: NSRange(location: 0, length: cut))
                    let reused = TextLabel.Layout(attributedString: prefix); reused.passPolicy = policy
                    prev.map(reused.reuseTypesetting(from:)); Self.layOut(reused, width: width); reusedLines += reused.reusedLineCount
                    if let prev, reused.reusedLineCount > 0, reused.typesettingPassCount <= prev.typesettingPassCount {
                        foldedUpdates += 1
                    }
                    guard Self.expectSameLayout(reused, Self.layOutOnePass(prefix, width: width), width: width, context: "stream-pass seed \(seed) iter \(iter) width \(width) len \(cut) work \(policy.workPerPass)") else { return }
                    prev = reused
                }
            }
        }
        #expect(reusedLines > 0 && foldedUpdates > 0)

        var rng = SeededGenerator(seed: 42), doc = NSMutableAttributedString(), prev: TextLabel.Layout?, updatesFromScratch = 0
        let attachments = [TextLabel.Attachment(size: CGSize(width: 18, height: 18))]
        let policy = TextLabel.Layout.PassPolicy(workPerPass: 2000, minimumPassLength: 200, maximumPasses: 12)
        for _ in 0 ..< 240 {
            doc.append(Self.paragraph(&rng, attachments: attachments))
            let layout = TextLabel.Layout(attributedString: doc); layout.passPolicy = policy
            prev.map(layout.reuseTypesetting(from:)); Self.layOut(layout, width: 320)
            if doc.length > 12000, layout.reusedLineCount == 0 {
                updatesFromScratch += 1
            }
            #expect(layout.retainedTextLength <= (4 + 2 * policy.maximumPasses) * doc.length); prev = layout
        }
        let whole = TextLabel.Layout(attributedString: doc); whole.passPolicy = policy; Self.layOut(whole, width: 320)
        #expect(updatesFromScratch == 0 && whole.typesettingPassCount > 4 && whole.typesettingPassCount <= policy.maximumPasses)
    }
}
