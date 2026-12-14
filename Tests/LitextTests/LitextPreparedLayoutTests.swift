//
//  Created by Litext Team.
//  Copyright (c) 2026 Litext Team. All rights reserved.
//

import CoreGraphics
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
@Suite("Prepared layout and typesetting adoption")
struct LitextPreparedLayoutTests {
    private static func makeRichCJKDocument(variant: Int = 0, paragraphs: Int = 6) -> NSAttributedString {
        let bodyFont = PlatformFont.systemFont(ofSize: 15)
        let codeFont = PlatformFont.monospacedSystemFont(ofSize: 13.5, weight: .regular)
        let para = NSMutableParagraphStyle(); para.lineSpacing = 3; para.paragraphSpacing = 6
        let bulletAction = TextLabel.LineDrawingAction { context, _, origin in
            context.setFillColor(PlatformColor.systemBlue.cgColor)
            context.fill(CGRect(x: origin.x, y: origin.y, width: 3, height: 3))
        }
        let result = NSMutableAttributedString()
        for index in 0 ..< paragraphs {
            var attrs: [NSAttributedString.Key: Any] = [.font: bodyFont, .foregroundColor: PlatformColor.label, .paragraphStyle: para]
            if index.isMultiple(of: 2) {
                attrs[.litextLineDrawingAction] = bulletAction
                result.append(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
            }
            result.append(NSAttributedString(string: "第 \(variant)-\(index) 段中文混排测试 with English words ", attributes: attrs))
            var codeAttrs = attrs; codeAttrs[.font] = codeFont
            result.append(NSAttributedString(string: "inlineCode_\(index)", attributes: codeAttrs))
            if index.isMultiple(of: 3) {
                var linkAttrs = attrs; linkAttrs[.link] = URL(string: "https://example.com/\(variant)/\(index)")!
                result.append(NSAttributedString(string: " 链接文本", attributes: linkAttrs))
            }
            result.append(NSAttributedString(string: "\n", attributes: attrs))
        }
        return result.copy() as! NSAttributedString
    }

    private static func renderLayout(_ layout: TextLabel.Layout) -> [UInt8] {
        let width = max(1, Int(layout.containerSize.width.rounded(.up)))
        let height = max(1, Int(layout.containerSize.height.rounded(.up)))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            layout.draw(in: ctx)
        }
        return bytes
    }

    private static func sortedRegions(_ layout: TextLabel.Layout) -> [TextLabel.HighlightRegion] {
        layout.highlightRegions.sorted {
            ($0.stringRange.location, $0.stringRange.length, $0.kind == .link ? 0 : 1) < ($1.stringRange.location, $1.stringRange.length, $1.kind == .link ? 0 : 1)
        }
    }

    private static func expectEquivalentLayouts(_ lhs: TextLabel.Layout, _ rhs: TextLabel.Layout, sourceLocation: SourceLocation = #_sourceLocation) {
        let lLines = lhs.layoutLines, rLines = rhs.layoutLines
        #expect(lLines.count == rLines.count && zip(lLines, rLines).allSatisfy { a, b in
            a.stringRange == b.stringRange && abs(a.baselineOrigin.x - b.baselineOrigin.x) < 1e-5 && abs(a.baselineOrigin.y - b.baselineOrigin.y) < 1e-5 && abs(a.rect.minY - b.rect.minY) < 1e-5 && abs(a.rect.width - b.rect.width) < 1e-5 && abs(a.rect.height - b.rect.height) < 1e-5
        }, sourceLocation: sourceLocation)
        let lRegions = sortedRegions(lhs), rRegions = sortedRegions(rhs)
        #expect(lRegions.count == rRegions.count && zip(lRegions, rRegions).allSatisfy { a, b in
            a.kind == b.kind && a.stringRange == b.stringRange && a.rects.count == b.rects.count && zip(a.rects, b.rects).allSatisfy { ra, rb in
                abs(ra.minX - rb.minX) < 1e-4 && abs(ra.minY - rb.minY) < 1e-4 && abs(ra.width - rb.width) < 1e-4 && abs(ra.height - rb.height) < 1e-4
            }
        }, sourceLocation: sourceLocation)
        #expect(renderLayout(lhs) == renderLayout(rhs), sourceLocation: sourceLocation)
    }

    private static func layOut(_ layout: TextLabel.Layout, _ size: CGSize) {
        layout.containerSize = size; layout.updateHighlightRegions()
    }

    private static func expectPreparedMatchesFresh(_ prepared: TextLabel.PreparedLayout, width: CGFloat, forcedHeight: CGFloat? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
        let fromPrepared = TextLabel.Layout(prepared: prepared), fresh = TextLabel.Layout(attributedString: prepared.attributedString)
        let probe = CGSize(width: width, height: .greatestFiniteMagnitude), expected = fresh.sizeThatFits(probe)
        #expect((prepared.measuredWidth == nil || prepared.measuredSize == expected) && fromPrepared.sizeThatFits(probe) == expected, sourceLocation: sourceLocation)
        let container = CGSize(width: width, height: forcedHeight ?? ceil(expected.height))
        layOut(fromPrepared, container); layOut(fresh, container)
        expectEquivalentLayouts(fromPrepared, fresh, sourceLocation: sourceLocation)
    }

    private final class DynamicAttachment: TextLabel.Attachment {
        var customWidth: CGFloat = 20
        override var size: CGSize {
            get { CGSize(width: customWidth, height: 18) } set {}
        }
    }

    @Test func `adoptTypesetting shares framesetter without aliasing and rejects stale dynamic attachment caches`() throws {
        let doc = Self.makeRichCJKDocument(), width: CGFloat = 280
        let source = TextLabel.Layout(attributedString: doc)
        let measured = source.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let first = TextLabel.Layout(attributedString: doc), second = TextLabel.Layout(attributedString: doc)
        first.adoptTypesetting(from: source); second.adoptTypesetting(from: source)
        #expect(try layoutFramesetter(first) === layoutFramesetter(source) && layoutFramesetter(second) === layoutFramesetter(source))

        first.containerSize = CGSize(width: width, height: ceil(measured.height)); first.updateHighlightRegions()
        second.containerSize = CGSize(width: 170, height: 600); second.updateHighlightRegions()
        #expect(source.containerSize == .zero && first.containerSize == CGSize(width: width, height: ceil(measured.height)) && second.containerSize == CGSize(width: 170, height: 600) && second.layoutLines.count > first.layoutLines.count)

        let fresh = TextLabel.Layout(attributedString: doc)
        fresh.containerSize = first.containerSize; fresh.updateHighlightRegions()
        Self.expectEquivalentLayouts(first, fresh)

        let font = PlatformFont.systemFont(ofSize: 15), constraint = CGSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        for usePrepared in [false, true] {
            let attachment = DynamicAttachment(), text = NSMutableAttributedString(string: "Before ", attributes: [.font: font])
            text.append(attachment.attributedString(attributes: [.font: font])); text.append(NSAttributedString(string: " after", attributes: [.font: font]))
            let beforeWidth: CGFloat, adopted: TextLabel.Layout
            if usePrepared {
                let p = TextLabel.PreparedLayout.prepare(attributedString: text, fittingWidth: 400)
                beforeWidth = p.measuredSize?.width ?? 0; attachment.customWidth = 190; adopted = TextLabel.Layout(prepared: p)
            } else {
                let src = TextLabel.Layout(attributedString: text)
                beforeWidth = src.sizeThatFits(constraint).width; attachment.customWidth = 180; adopted = TextLabel.Layout(attributedString: text); adopted.adoptTypesetting(from: src)
            }
            let after = adopted.sizeThatFits(constraint)
            #expect(after == TextLabel.Layout(attributedString: text).sizeThatFits(constraint) && after.width > beforeWidth + 100)
        }
    }

    @Test func `PreparedLayout computes matching measurement off main thread and across concurrent batches`() async throws {
        let prepared = await Task.detached {
            let para = NSMutableParagraphStyle(); para.lineSpacing = 3
            let text = NSMutableAttributedString()
            for index in 0 ..< 8 {
                var attrs: [NSAttributedString.Key: Any] = [.font: CTFontCreateWithName("Helvetica" as CFString, 15, nil), .paragraphStyle: para]
                if index.isMultiple(of: 3) {
                    attrs[.link] = URL(string: "https://example.com/bg/\(index)")!
                }
                text.append(NSAttributedString(string: "Background line \(index) with 中文排版 and mixed Latin text wrapping cleanly.\n", attributes: attrs))
            }
            return TextLabel.PreparedLayout.prepare(attributedString: text, fittingWidth: 300)
        }.value
        #expect(prepared.measuredWidth == 300 && prepared.measuredSize != nil)
        Self.expectPreparedMatchesFresh(prepared, width: 300)

        let batch = await withTaskGroup(of: (Int, TextLabel.PreparedLayout).self) { group in
            for index in 0 ..< 16 {
                group.addTask {
                    let width: CGFloat = index.isMultiple(of: 2) ? 260 : 150
                    let font = CTFontCreateWithName((index.isMultiple(of: 3) ? "Times" : "Helvetica") as CFString, CGFloat(13 + index % 4), nil)
                    let para = NSMutableParagraphStyle(); para.lineSpacing = CGFloat(index % 4)
                    if index % 5 == 0 {
                        para.alignment = .right
                    }
                    let text = NSMutableAttributedString()
                    for line in 0 ..< 5 {
                        var attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: para]
                        text.append(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
                        let content = index % 4 == 0 ? "فقرة عربية \(index)-\(line) مع نص إنجليزي mixed LTR " : "并发预排任务 \(index)-\(line) mixed English & 日本語 "
                        text.append(NSAttributedString(string: content, attributes: attrs))
                        if line.isMultiple(of: 2) {
                            attrs[.link] = URL(string: "https://example.com/batch/\(index)/\(line)")!
                            text.append(NSAttributedString(string: "https://link-\(index)-\(line).test", attributes: attrs))
                        }
                        text.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: para]))
                    }
                    return (index, TextLabel.PreparedLayout.prepare(attributedString: text, fittingWidth: width))
                }
            }
            var results: [(Int, TextLabel.PreparedLayout)] = []
            for await item in group {
                results.append(item)
            }
            return results.sorted { $0.0 < $1.0 }
        }
        #expect(batch.count == 16)
        for (_, item) in batch {
            try Self.expectPreparedMatchesFresh(item, width: #require(item.measuredWidth))
        }
    }

    @Test func `PreparedLayout matches fresh layout across alignments, RTL, truncation, clipping, attachments, and links`() throws {
        let font = PlatformFont.systemFont(ofSize: 15)
        func styled(_ string: String, link: String? = nil, configure: (NSMutableParagraphStyle) -> Void) throws -> NSAttributedString {
            let p = NSMutableParagraphStyle(); configure(p)
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: p]
            if let link {
                let url = try #require(URL(string: link))
                attrs[.link] = url
            }
            return NSAttributedString(string: string, attributes: attrs)
        }
        let rich = NSMutableAttributedString(string: "跨行链接与附件测试：点击访问 ", attributes: [.font: font])
        let multiURL = try #require(URL(string: "https://example.com/multiline"))
        let attURL = try #require(URL(string: "https://example.com/attached-link"))
        rich.append(NSAttributedString(string: "这是一段非常长而且会在窄容器下自动换行跨越多个物理行的超链接文本 with English tokens", attributes: [.font: font, .link: multiURL]))
        rich.append(NSAttributedString(string: " 后面跟着普通附件 ", attributes: [.font: font]))
        rich.append(TextLabel.Attachment(size: CGSize(width: 36, height: 22)).attributedString(attributes: [.font: font]))
        rich.append(NSAttributedString(string: " 以及带链接的附件 ", attributes: [.font: font]))
        rich.append(TextLabel.Attachment(size: CGSize(width: 28, height: 18)).attributedString(attributes: [.font: font, .link: attURL]))
        rich.append(NSAttributedString(string: " 以及行尾空格   \n第二行 مرحبا بالعالم 混合 RTL 文本。", attributes: [.font: font]))

        let cases: [(NSAttributedString, [CGFloat], CGFloat?)] = try [
            (styled("Centered first line\nAnd a second longer centered line that wraps cleanly at narrow width") { $0.alignment = .center }, [220], nil),
            (NSAttributedString(string: "مرحبا بكم في اختبار الأداء السريع للنصوص العربية مع CoreText\nשלום עולם", attributes: [.font: font]), [220], nil),
            (rich, [420, 150, 88], nil),
            (rich, [150], 34),
            (styled("Long single paragraph with byTruncatingTail enabled for narrow width checking 中文截断测试文本内容很长很长", link: "https://example.com/trunc") { $0.lineBreakMode = .byTruncatingTail; $0.lineSpacing = 2 }, [140, 320], 22),
            (styled("Long text with byClipping line break mode and trailing spaces    \nSecond line") { $0.lineBreakMode = .byClipping }, [120, 280], nil),
            (styled("Right aligned multi-line paragraph with 中文 and link", link: "https://example.com/right") { $0.alignment = .right }, [160, 300], nil),
            (styled("Justified paragraph text needs multiple words to expand inter-word spacing across several lines cleanly.") { $0.alignment = .justified }, [170, 300], nil),
            (styled("Paragraph with negative tail indent wrapping at a narrow width to verify framesetter fallback.") { $0.tailIndent = -24 }, [180, 320], nil),
        ]
        for (doc, widths, forcedHeight) in cases {
            widths.forEach { Self.expectPreparedMatchesFresh(TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: $0), width: $0, forcedHeight: forcedHeight) }
        }
    }

    @Test func `PreparedLayout edge inputs, cached highlights, shrink-wrap adoption, RTL detection, and lifetime`() throws {
        let doc = Self.makeRichCJKDocument(paragraphs: 2)
        for invalid in [.nan, -10, .infinity, -.infinity] as [CGFloat] {
            let p = TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: invalid)
            #expect(p.measuredWidth == nil && p.measuredSize == nil)
        }

        let mutable = NSMutableAttributedString(string: "Immutable snapshot check 中文", attributes: [.font: PlatformFont.systemFont(ofSize: 15)])
        let snapshotPrepared = TextLabel.PreparedLayout.prepare(attributedString: mutable, fittingWidth: 240)
        mutable.append(NSAttributedString(string: " MUTATED AFTER PREPARE"))
        #expect(snapshotPrepared.attributedString.string == "Immutable snapshot check 中文")

        let nilWidth = TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: nil)
        #expect(nilWidth.measuredWidth == nil && nilWidth.measuredSize == nil)
        #expect(try layoutFramesetter(TextLabel.Layout(prepared: nilWidth)) === layoutFramesetter(TextLabel.Layout(prepared: nilWidth)))
        Self.expectPreparedMatchesFresh(nilWidth, width: 240)

        for width in [0, .greatestFiniteMagnitude] as [CGFloat] {
            let prepared = TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: width)
            let expected = TextLabel.Layout(attributedString: doc).sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            #expect(prepared.measuredWidth == width && prepared.measuredSize == expected && TextLabel.Layout(prepared: prepared).sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)) == expected)
        }

        let emptyPrepared = TextLabel.PreparedLayout.prepare(attributedString: NSAttributedString(), fittingWidth: 200)
        let emptyLayout = TextLabel.Layout(prepared: emptyPrepared); Self.layOut(emptyLayout, CGSize(width: 200, height: 40))
        #expect(emptyPrepared.measuredSize == .zero && emptyLayout.layoutLines.isEmpty && emptyLayout.highlightRegions.isEmpty)

        let other = TextLabel.Layout(attributedString: testText("Completely different text", size: 15))
        other.adoptPreparedLayout(snapshotPrepared)
        #expect(!other.hasReusableTypesetting && other.attributedString.string == "Completely different text")

        let font = PlatformFont.systemFont(ofSize: 15), shortURL = try #require(URL(string: "https://example.com/short"))
        let shortDoc = NSMutableAttributedString(string: "Short ", attributes: [.font: font])
        shortDoc.append(NSAttributedString(string: "link", attributes: [.font: font, .link: shortURL]))
        shortDoc.append(NSAttributedString(string: " ", attributes: [.font: font]))
        shortDoc.append(TextLabel.Attachment(size: CGSize(width: 24, height: 18)).attributedString(attributes: [.font: font]))
        shortDoc.append(NSAttributedString(string: " tail   ", attributes: [.font: font]))
        let cachedLayout = TextLabel.Layout(prepared: TextLabel.PreparedLayout.prepare(attributedString: shortDoc, fittingWidth: 320))
        for size in [CGSize(width: 320, height: 40), CGSize(width: 320, height: 120), CGSize(width: 320, height: 300), CGSize(width: 260, height: 80), CGSize(width: 190, height: 80)] {
            Self.layOut(cachedLayout, size)
            Self.expectEquivalentLayouts(cachedLayout, makeTestLayout(shortDoc, width: size.width, height: size.height, updateHighlights: true))
        }

        let shrinkDoc = testText("收到，已经处理完成！\n第二行简短回复。", size: 15), shrinkLayout = TextLabel.Layout(attributedString: shrinkDoc)
        let shrinkMeasured = shrinkLayout.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
        #expect(ceil(shrinkMeasured.width) < 320)
        shrinkLayout.containerSize = CGSize(width: ceil(shrinkMeasured.width), height: ceil(shrinkMeasured.height))
        Self.expectEquivalentLayouts(shrinkLayout, makeTestLayout(shrinkDoc, width: shrinkLayout.containerSize.width, height: shrinkLayout.containerSize.height))

        #expect(["Plain ASCII text for fast path", String(repeating: "中文与日本語と한국어混合文本🚀✨", count: 40), String(repeating: "a", count: 600) + "中文结尾"].allSatisfy { TextLabel.Layout.frameDerivedMeasurementIsSafe(in: testText($0, size: 15)) })
        #expect(["Hello العربية", "Hello עברית", String(repeating: "中文填充", count: 140) + "\u{200F}", String(repeating: "中", count: 511) + "\u{10800}", String(repeating: "中", count: 512) + "\u{1E900}"].allSatisfy { !TextLabel.Layout.frameDerivedMeasurementIsSafe(in: testText($0, size: 15)) })

        weak var weakPrepared: TextLabel.PreparedLayout?, weakLayout: TextLabel.Layout?, weakFramesetter: CTFramesetter?
        autoreleasepool {
            let p = TextLabel.PreparedLayout.prepare(attributedString: uniqueText(length: 200), fittingWidth: 260)
            let l = TextLabel.Layout(prepared: p); l.containerSize = CGSize(width: 260, height: ceil(p.measuredSize?.height ?? 40))
            weakPrepared = p; weakLayout = l; weakFramesetter = try? layoutFramesetter(l)
        }
        #expect(weakPrepared == nil && weakLayout == nil && weakFramesetter == nil)
    }

    private nonisolated static func makeRunDelegateDocument(paragraphs: Int, delegateInterval: Int, fillerCount: Int) -> NSAttributedString {
        final class Box {
            let width: CGFloat, height: CGFloat
            init(width: CGFloat = 20, height: CGFloat = 18) {
                self.width = width; self.height = height
            }
        }
        func makeDelegate() -> CTRunDelegate {
            var cb = CTRunDelegateCallbacks(
                version: kCTRunDelegateVersion1,
                dealloc: { Unmanaged<Box>.fromOpaque($0).release() },
                getAscent: { Unmanaged<Box>.fromOpaque($0).takeUnretainedValue().height * 0.8 },
                getDescent: { Unmanaged<Box>.fromOpaque($0).takeUnretainedValue().height * 0.2 },
                getWidth: { Unmanaged<Box>.fromOpaque($0).takeUnretainedValue().width },
            )
            return CTRunDelegateCreate(&cb, Unmanaged.passRetained(Box()).toOpaque())!
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: CTFontCreateWithName("Helvetica" as CFString, 14, nil)]
        let runDelegateKey = NSAttributedString.Key(kCTRunDelegateAttributeName as String)
        let filler = String(repeating: "word ", count: fillerCount), result = NSMutableAttributedString()
        for index in 0 ..< paragraphs {
            result.append(NSAttributedString(string: "P\(index) \(filler)", attributes: attrs))
            if delegateInterval > 0, index.isMultiple(of: delegateInterval) {
                var delegateAttrs = attrs; delegateAttrs[runDelegateKey] = makeDelegate()
                result.append(NSAttributedString(string: "\u{FFFC}", attributes: delegateAttrs))
            }
            result.append(NSAttributedString(string: "\n", attributes: attrs))
        }
        return result.copy() as! NSAttributedString
    }

    @Test func `typesetsInPasses respects longStringLength threshold and raw kCTRunDelegateAttributeName`() async throws {
        let shortDoc = Self.makeRunDelegateDocument(paragraphs: 80, delegateInterval: 1, fillerCount: 10)
        let shortLayout = TextLabel.Layout(attributedString: shortDoc)
        shortLayout.passPolicy = .init(workPerPass: 10, minimumPassLength: 10, maximumPasses: 12); shortLayout.containerSize = CGSize(width: 300, height: 10000)
        let singleDoc = Self.makeRunDelegateDocument(paragraphs: 160, delegateInterval: 200, fillerCount: 16)
        #expect(shortDoc.length < 10240 && shortLayout.typesettingPassCount == 1 && singleDoc.length > 10240 && makeTestLayout(singleDoc, width: 300, height: 20000).typesettingPassCount == 1)

        let prepared = await Task.detached { TextLabel.PreparedLayout.prepare(attributedString: Self.makeRunDelegateDocument(paragraphs: 180, delegateInterval: 4, fillerCount: 16), fittingWidth: 300) }.value
        let longDoc = prepared.attributedString, measured = try #require(prepared.measuredSize)
        let fromPrepared = TextLabel.Layout(prepared: prepared); Self.layOut(fromPrepared, CGSize(width: 300, height: ceil(measured.height)))
        let onePass = TextLabel.Layout(attributedString: longDoc); onePass.passPolicy = .init(workPerPass: .max / 4, minimumPassLength: 0, maximumPasses: 1)
        let onePassSize = onePass.sizeThatFits(CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        Self.layOut(onePass, CGSize(width: 300, height: ceil(onePassSize.height)))
        #expect(longDoc.length > 10240 && fromPrepared.typesettingPassCount > 1 && onePass.typesettingPassCount == 1 && measured == onePassSize && fromPrepared.layoutLines.count == onePass.layoutLines.count)
        #expect(zip(fromPrepared.layoutLines, onePass.layoutLines).allSatisfy { a, b in
            a.stringRange == b.stringRange && abs(a.baselineOrigin.x - b.baselineOrigin.x) < 1e-5 && abs(a.baselineOrigin.y - b.baselineOrigin.y) < 1e-5 && abs(a.rect.height - b.rect.height) < 1e-5
        })
    }

    #if !os(watchOS)
        private final class CountingLayoutLabel: TextLabelView {
            final class CustomLayout: TextLabel.Layout {}
            var makeLayoutCallCount = 0
            override func makeTextLayout(_ attributedText: NSAttributedString) -> TextLabel.Layout {
                makeLayoutCallCount += 1; return CustomLayout(attributedString: attributedText)
            }
        }

        @Test func `TextLabelView preserves subclass layout, isolates shared PreparedLayout views, and avoids leaks`() throws {
            for str in ["Hello", ""] {
                let l = CountingLayoutLabel(attributedText: NSAttributedString(string: str))
                #expect(l.makeLayoutCallCount == 1 && l.textLayout is CountingLayoutLabel.CustomLayout)
            }

            let width: CGFloat = 280, docs = (0 ..< 4).map { Self.makeRichCJKDocument(variant: $0, paragraphs: 5) }
            let cached = docs.map { d -> TextLabel.Layout in let l = TextLabel.Layout(attributedString: d); _ = l.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)); return l }
            let prepareds = docs.map { TextLabel.PreparedLayout.prepare(attributedString: $0, fittingWidth: width) }
            let label = CountingLayoutLabel(frame: CGRect(x: 0, y: 0, width: width, height: 300))
            func verify(_ doc: NSAttributedString) {
                #expect(label.textLayout is CountingLayoutLabel.CustomLayout)
                let size = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
                label.frame = CGRect(x: 0, y: 0, width: width, height: size.height); performLayoutPass(label)
                Self.expectEquivalentLayouts(label.textLayout, makeLaidOutTestLabel(doc, size: label.frame.size).textLayout)
            }
            for i in docs.indices {
                label.setTextLayout(cached[i])
                #expect(try label.textLayout !== cached[i] && layoutFramesetter(label.textLayout) === layoutFramesetter(cached[i]))
                verify(docs[i])
            }
            for i in docs.indices.reversed() {
                label.setPreparedLayout(prepareds[i]); verify(docs[i])
            }

            final class TintedRenderer: TextLabel.LineRenderer {
                var drawnLineCount = 0
                override func drawBackground(of _: CTLine, at _: Int, in context: CGContext, layout _: TextLabel.Layout) {
                    drawnLineCount += 1; context.setFillColor(PlatformColor.systemYellow.withAlphaComponent(0.25).cgColor)
                    context.fill(CGRect(x: context.textPosition.x, y: context.textPosition.y - 2, width: 20, height: 10))
                }
            }
            let sharedDoc = Self.makeRichCJKDocument(paragraphs: 6), sharedPrepared = TextLabel.PreparedLayout.prepare(attributedString: sharedDoc, fittingWidth: 300)
            let wide = TextLabelView(frame: CGRect(x: 0, y: 0, width: 300, height: 400)), tall = TextLabelView(frame: CGRect(x: 0, y: 0, width: 300, height: 650)), narrow = TextLabelView(frame: CGRect(x: 0, y: 0, width: 160, height: 800))
            let customRenderer = TintedRenderer(); tall.lineRenderer = customRenderer; wide.isSelectable = true
            [wide, tall, narrow].forEach { $0.setPreparedLayout(sharedPrepared); performLayoutPass($0) }
            wide.selectionRange = NSRange(location: 0, length: 12)
            #expect(wide.selectionRange == NSRange(location: 0, length: 12) && tall.selectionRange == nil && narrow.selectionRange == nil)
            #expect(wide.textLayout !== tall.textLayout && wide.textLayout !== narrow.textLayout && narrow.layoutLines.count > wide.layoutLines.count)
            #expect(wide.textLayout.containerSize == CGSize(width: 300, height: 400) && tall.textLayout.containerSize == CGSize(width: 300, height: 650) && narrow.textLayout.containerSize == CGSize(width: 160, height: 800))
            let wIDs = Set(wide.highlightRegions.map(ObjectIdentifier.init)), tIDs = Set(tall.highlightRegions.map(ObjectIdentifier.init)), nIDs = Set(narrow.highlightRegions.map(ObjectIdentifier.init))
            #expect(!wIDs.isEmpty && wIDs.isDisjoint(with: tIDs) && wIDs.isDisjoint(with: nIDs))
            [wide, narrow].forEach { Self.expectEquivalentLayouts($0.textLayout, makeLaidOutTestLabel(sharedDoc, size: $0.frame.size).textLayout) }
            #expect(wide.textLayout.lineRenderer == nil && tall.textLayout.lineRenderer === customRenderer)
            _ = Self.renderLayout(tall.textLayout); #expect(customRenderer.drawnLineCount == tall.layoutLines.count)
        }

        @Test(.tags(.memory))
        func `PreparedLayout with attachments links and views deallocates without leaks`() {
            weak var wP: TextLabel.PreparedLayout?, wL: TextLabelView?, wLay: TextLabel.Layout?, wF: CTFramesetter?, wA: TextLabel.Attachment?, wV: PlatformView?, wAct: TextLabel.LineDrawingAction?
            autoreleasepool {
                let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 24, height: 18))
                let att = TextLabel.Attachment(size: CGSize(width: 24, height: 18), view: view)
                let act = TextLabel.LineDrawingAction { _, _, _ in }
                let text = uniqueText("PreparedMem", length: 120)
                text.addAttribute(.litextLineDrawingAction, value: act, range: NSRange(location: 0, length: 10))
                appendLink(to: text, "click"); appendAttachment(to: text, att)
                let p = TextLabel.PreparedLayout.prepare(attributedString: text, fittingWidth: 260)
                let l = TextLabelView(frame: CGRect(x: 0, y: 0, width: 260, height: 220))
                l.setPreparedLayout(p); performLayoutPass(l); render(l)
                wP = p; wL = l; wLay = l.textLayout; wF = try? layoutFramesetter(l.textLayout); wA = att; wV = view; wAct = act
            }
            evictCoreTextLastTypesetAttributes()
            #expect(wP == nil && wL == nil && wLay == nil && wF == nil && wA == nil && wV == nil && wAct == nil)
        }

        #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
            private final class TrackingDisplayLabel: TextLabelView {
                var displayCount = 0, intrinsicInvalidationCount = 0
                override func setNeedsDisplay() {
                    displayCount += 1; super.setNeedsDisplay()
                }

                override func invalidateIntrinsicContentSize() {
                    intrinsicInvalidationCount += 1; super.invalidateIntrinsicContentSize()
                }
            }

            @Test func `UIKit appearance change redraws without invalidating text layout`() {
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
                TestWindows.keepAlive(window); window.overrideUserInterfaceStyle = .light
                let label = TrackingDisplayLabel(attributedText: Self.makeRichCJKDocument(paragraphs: 3))
                label.frame = CGRect(x: 0, y: 0, width: 260, height: 200)
                window.addSubview(label); window.layoutIfNeeded(); label.layoutIfNeeded()
                let gen = label.textLayout.generation, regions = Set(label.highlightRegions.map(ObjectIdentifier.init))
                label.displayCount = 0; label.intrinsicInvalidationCount = 0
                window.overrideUserInterfaceStyle = .dark; window.layoutIfNeeded(); label.layoutIfNeeded()
                #expect(label.traitCollection.userInterfaceStyle == .dark && label.displayCount > 0 && !label.flags.layoutIsDirty && label.textLayout.generation == gen && Set(label.highlightRegions.map(ObjectIdentifier.init)) == regions && label.intrinsicInvalidationCount == 0)
            }
        #endif

        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            private final class TrackingAppKitLabel: TextLabelView {
                var displayRequestCount = 0, intrinsicInvalidationCount = 0
                override var needsDisplay: Bool {
                    get { super.needsDisplay }
                    set {
                        super.needsDisplay = newValue; if newValue {
                            displayRequestCount += 1
                        }
                    }
                }

                override func invalidateIntrinsicContentSize() {
                    intrinsicInvalidationCount += 1; super.invalidateIntrinsicContentSize()
                }
            }

            @Test func `AppKit window return, appearance change, and display scale invalidation`() {
                let window = makeTestWindow()
                let label = TrackingAppKitLabel(attributedText: Self.makeRichCJKDocument(paragraphs: 3))
                label.frame = CGRect(x: 0, y: 0, width: 260, height: 180)
                hostInWindow(label, in: window); performLayoutPass(label)
                let layoutBefore = label.textLayout, gen = label.textLayout.generation, regions = Set(label.highlightRegions.map(ObjectIdentifier.init))
                #expect(!label.flags.layoutIsDirty)

                label.removeFromSuperview(); #expect(!label.flags.layoutIsDirty)
                window.contentView?.addSubview(label); #expect(!label.flags.layoutIsDirty && label.textLayout === layoutBefore)

                label.displayRequestCount = 0; label.intrinsicInvalidationCount = 0
                label.viewDidChangeEffectiveAppearance()
                #expect(label.displayRequestCount > 0 && label.intrinsicInvalidationCount == 0 && !label.flags.layoutIsDirty && label.textLayout.generation == gen && Set(label.highlightRegions.map(ObjectIdentifier.init)) == regions)

                label.viewDidChangeBackingProperties(); #expect(!label.flags.layoutIsDirty)

                label.flags.laidOutDisplayScale = label.displayScale + 1
                label.viewDidChangeBackingProperties(); #expect(label.flags.layoutIsDirty)
                performLayoutPass(label); #expect(!label.flags.layoutIsDirty && label.flags.laidOutDisplayScale == label.displayScale)

                label.removeFromSuperview(); label.flags.laidOutDisplayScale = label.displayScale + 1
                window.contentView?.addSubview(label); #expect(label.flags.layoutIsDirty)
                performLayoutPass(label); #expect(!label.flags.layoutIsDirty && label.flags.laidOutDisplayScale == label.displayScale)
            }
        #endif
    #endif
}
