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
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 3
        para.paragraphSpacing = 6

        let bulletAction = TextLabel.LineDrawingAction { context, _, origin in
            context.setFillColor(PlatformColor.systemBlue.cgColor)
            context.fill(CGRect(x: origin.x, y: origin.y, width: 3, height: 3))
        }

        let result = NSMutableAttributedString()
        for index in 0 ..< paragraphs {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: bodyFont,
                .foregroundColor: PlatformColor.label,
                .paragraphStyle: para,
            ]
            if index.isMultiple(of: 2) {
                attrs[.litextLineDrawingAction] = bulletAction
                result.append(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
            }
            result.append(NSAttributedString(
                string: "第 \(variant)-\(index) 段中文混排测试 with English words ",
                attributes: attrs,
            ))
            var codeAttrs = attrs
            codeAttrs[.font] = codeFont
            result.append(NSAttributedString(string: "inlineCode_\(index)", attributes: codeAttrs))
            if index.isMultiple(of: 3) {
                var linkAttrs = attrs
                linkAttrs[.link] = URL(string: "https://example.com/\(variant)/\(index)")!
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
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
            ) else { return }
            layout.draw(in: context)
        }
        return bytes
    }

    private static func expectEquivalentLayouts(
        _ lhs: TextLabel.Layout,
        _ rhs: TextLabel.Layout,
        sourceLocation: SourceLocation = #_sourceLocation,
    ) {
        let lhsLines = lhs.layoutLines
        let rhsLines = rhs.layoutLines
        #expect(lhsLines.count == rhsLines.count, sourceLocation: sourceLocation)
        for (a, b) in zip(lhsLines, rhsLines) {
            #expect(a.stringRange == b.stringRange, sourceLocation: sourceLocation)
            #expect(abs(a.baselineOrigin.x - b.baselineOrigin.x) < 1e-5, sourceLocation: sourceLocation)
            #expect(abs(a.baselineOrigin.y - b.baselineOrigin.y) < 1e-5, sourceLocation: sourceLocation)
            #expect(abs(a.rect.minY - b.rect.minY) < 1e-5, sourceLocation: sourceLocation)
            #expect(abs(a.rect.width - b.rect.width) < 1e-5, sourceLocation: sourceLocation)
            #expect(abs(a.rect.height - b.rect.height) < 1e-5, sourceLocation: sourceLocation)
        }
        let lhsRegions = lhs.highlightRegions.sorted {
            if $0.stringRange.location != $1.stringRange.location {
                return $0.stringRange.location < $1.stringRange.location
            }
            if $0.stringRange.length != $1.stringRange.length {
                return $0.stringRange.length < $1.stringRange.length
            }
            return ($0.kind == .link ? 0 : 1) < ($1.kind == .link ? 0 : 1)
        }
        let rhsRegions = rhs.highlightRegions.sorted {
            if $0.stringRange.location != $1.stringRange.location {
                return $0.stringRange.location < $1.stringRange.location
            }
            if $0.stringRange.length != $1.stringRange.length {
                return $0.stringRange.length < $1.stringRange.length
            }
            return ($0.kind == .link ? 0 : 1) < ($1.kind == .link ? 0 : 1)
        }
        #expect(lhsRegions.count == rhsRegions.count, sourceLocation: sourceLocation)
        for (a, b) in zip(lhsRegions, rhsRegions) {
            #expect(a.kind == b.kind, sourceLocation: sourceLocation)
            #expect(a.stringRange == b.stringRange, sourceLocation: sourceLocation)
            #expect(a.rects.count == b.rects.count, sourceLocation: sourceLocation)
            for (rectA, rectB) in zip(a.rects, b.rects) {
                #expect(abs(rectA.minX - rectB.minX) < 1e-4, sourceLocation: sourceLocation)
                #expect(abs(rectA.minY - rectB.minY) < 1e-4, sourceLocation: sourceLocation)
                #expect(abs(rectA.width - rectB.width) < 1e-4, sourceLocation: sourceLocation)
                #expect(abs(rectA.height - rectB.height) < 1e-4, sourceLocation: sourceLocation)
            }
        }
        #expect(renderLayout(lhs) == renderLayout(rhs), sourceLocation: sourceLocation)
    }

    // MARK: - adoptTypesetting(from:)

    @Test
    func `adoptTypesetting shares framesetter and lines without aliasing layout state`() throws {
        let doc = Self.makeRichCJKDocument()
        let width: CGFloat = 280
        let source = TextLabel.Layout(attributedString: doc)
        let measured = source.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))

        let first = TextLabel.Layout(attributedString: doc)
        first.adoptTypesetting(from: source)
        let second = TextLabel.Layout(attributedString: doc)
        second.adoptTypesetting(from: source)

        #expect(try layoutFramesetter(first) === layoutFramesetter(source))
        #expect(try layoutFramesetter(second) === layoutFramesetter(source))

        // Laying out at different container sizes must keep each layout independent.
        first.containerSize = CGSize(width: width, height: ceil(measured.height))
        first.updateHighlightRegions()
        second.containerSize = CGSize(width: 170, height: 600)
        second.updateHighlightRegions()

        #expect(source.containerSize == .zero)
        #expect(first.containerSize == CGSize(width: width, height: ceil(measured.height)))
        #expect(second.containerSize == CGSize(width: 170, height: 600))
        #expect(second.layoutLines.count > first.layoutLines.count)

        let fresh = TextLabel.Layout(attributedString: doc)
        fresh.containerSize = first.containerSize
        fresh.updateHighlightRegions()
        Self.expectEquivalentLayouts(first, fresh)
    }

    private final class DynamicAttachment: TextLabel.Attachment {
        var customWidth: CGFloat = 20

        override var size: CGSize {
            get { CGSize(width: customWidth, height: 18) }
            set {}
        }
    }

    @Test
    func `adoptTypesetting rejects stale caches when attachment metrics changed`() {
        let font = PlatformFont.systemFont(ofSize: 15)
        let attachment = DynamicAttachment()
        let text = NSMutableAttributedString(string: "Before ", attributes: [.font: font])
        text.append(attachment.attributedString(attributes: [.font: font]))
        text.append(NSAttributedString(string: " after", attributes: [.font: font]))

        let constraint = CGSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        let source = TextLabel.Layout(attributedString: text)
        let before = source.sizeThatFits(constraint)

        attachment.customWidth = 180
        let adopted = TextLabel.Layout(attributedString: text)
        adopted.adoptTypesetting(from: source)
        let after = adopted.sizeThatFits(constraint)
        let fresh = TextLabel.Layout(attributedString: text).sizeThatFits(constraint)

        #expect(after == fresh)
        #expect(after.width > before.width + 100)
    }

    // MARK: - PreparedLayout off main thread

    @Test
    func `PreparedLayout computes matching measurement and lines off the main thread`() async throws {
        let width: CGFloat = 300
        let prepared = await Task.detached {
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 3
            let text = NSMutableAttributedString()
            for index in 0 ..< 8 {
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: CTFontCreateWithName("Helvetica" as CFString, 15, nil),
                    .paragraphStyle: para,
                ]
                if index.isMultiple(of: 3) {
                    attrs[.link] = URL(string: "https://example.com/bg/\(index)")!
                }
                text.append(NSAttributedString(
                    string: "Background line \(index) with 中文排版 and mixed Latin text wrapping cleanly.\n",
                    attributes: attrs,
                ))
            }
            return TextLabel.PreparedLayout.prepare(attributedString: text, fittingWidth: width)
        }.value

        let measured = try #require(prepared.measuredSize)
        #expect(prepared.measuredWidth == width)

        let fromPrepared = TextLabel.Layout(prepared: prepared)
        let fresh = TextLabel.Layout(attributedString: prepared.attributedString)
        let freshMeasured = fresh.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        #expect(measured == freshMeasured)
        #expect(fromPrepared.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)) == freshMeasured)

        let container = CGSize(width: width, height: ceil(measured.height))
        fromPrepared.containerSize = container
        fromPrepared.updateHighlightRegions()
        fresh.containerSize = container
        fresh.updateHighlightRegions()

        Self.expectEquivalentLayouts(fromPrepared, fresh)
    }

    @Test
    func `PreparedLayout matches fresh layout for centered and RTL text`() {
        let centeredPara = NSMutableParagraphStyle()
        centeredPara.alignment = .center
        let centered = NSAttributedString(
            string: "Centered first line\nAnd a second longer centered line that wraps cleanly at narrow width",
            attributes: [.font: PlatformFont.systemFont(ofSize: 15), .paragraphStyle: centeredPara],
        )
        let rtl = NSAttributedString(
            string: "مرحبا بكم في اختبار الأداء السريع للنصوص العربية مع CoreText\nשלום עולם",
            attributes: [.font: PlatformFont.systemFont(ofSize: 15)],
        )

        for doc in [centered, rtl] {
            let width: CGFloat = 220
            let prepared = TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: width)
            let fromPrepared = TextLabel.Layout(prepared: prepared)
            let fresh = TextLabel.Layout(attributedString: doc)

            let expected = fresh.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            #expect(prepared.measuredSize == expected)
            #expect(fromPrepared.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)) == expected)

            let container = CGSize(width: width, height: ceil(expected.height))
            fromPrepared.containerSize = container
            fromPrepared.updateHighlightRegions()
            fresh.containerSize = container
            fresh.updateHighlightRegions()
            Self.expectEquivalentLayouts(fromPrepared, fresh)
        }
    }

    @Test
    func `PreparedLayout ignores invalid widths and deallocates with its layouts`() {
        let doc = Self.makeRichCJKDocument(paragraphs: 2)
        for invalid: CGFloat in [.nan, -10, .infinity, -.infinity] {
            let prepared = TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: invalid)
            #expect(prepared.measuredWidth == nil)
            #expect(prepared.measuredSize == nil)
        }

        weak var weakPrepared: TextLabel.PreparedLayout?
        weak var weakLayout: TextLabel.Layout?
        weak var weakFramesetter: CTFramesetter?
        autoreleasepool {
            let prepared = TextLabel.PreparedLayout.prepare(attributedString: uniqueText(length: 200), fittingWidth: 260)
            let layout = TextLabel.Layout(prepared: prepared)
            layout.containerSize = CGSize(width: 260, height: ceil(prepared.measuredSize?.height ?? 40))
            weakPrepared = prepared
            weakLayout = layout
            weakFramesetter = try? layoutFramesetter(layout)
        }
        #expect(weakPrepared == nil)
        #expect(weakLayout == nil)
        #expect(weakFramesetter == nil)
    }

    @Test
    func `PreparedLayout handles concurrent background batches with bare replacement chars and links`() async throws {
        let preparedBatch = await withTaskGroup(of: (Int, TextLabel.PreparedLayout).self) { group in
            for index in 0 ..< 16 {
                group.addTask {
                    let width: CGFloat = index.isMultiple(of: 2) ? 260 : 150
                    let font = CTFontCreateWithName(
                        (index.isMultiple(of: 3) ? "Times" : "Helvetica") as CFString,
                        CGFloat(13 + (index % 4)),
                        nil,
                    )
                    let para = NSMutableParagraphStyle()
                    para.lineSpacing = CGFloat(index % 4)
                    if index % 5 == 0 {
                        para.alignment = .right
                    }
                    let text = NSMutableAttributedString()
                    for line in 0 ..< 5 {
                        var attrs: [NSAttributedString.Key: Any] = [
                            .font: font,
                            .paragraphStyle: para,
                        ]
                        // Bare U+FFFC exercises concurrent replacementRunDelegates cache locking.
                        text.append(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
                        let content = index % 4 == 0
                            ? "فقرة عربية \(index)-\(line) مع نص إنجليزي mixed LTR "
                            : "并发预排任务 \(index)-\(line) mixed English & 日本語 "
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

        #expect(preparedBatch.count == 16)
        for (index, prepared) in preparedBatch {
            let width = try #require(prepared.measuredWidth)
            let measured = try #require(prepared.measuredSize)
            let fromPrepared = TextLabel.Layout(prepared: prepared)
            let fresh = TextLabel.Layout(attributedString: prepared.attributedString)
            let freshMeasured = fresh.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            #expect(measured == freshMeasured, "batch item \(index)")

            let container = CGSize(width: width, height: ceil(measured.height))
            fromPrepared.containerSize = container
            fromPrepared.updateHighlightRegions()
            fresh.containerSize = container
            fresh.updateHighlightRegions()
            Self.expectEquivalentLayouts(fromPrepared, fresh)
        }
    }

    @Test
    func `PreparedLayout handles nil zero unconstrained empty inputs mutable snapshots and mismatched adoption`() throws {
        // Mutable input snapshot isolation
        let mutable = NSMutableAttributedString(
            string: "Immutable snapshot check 中文",
            attributes: [.font: PlatformFont.systemFont(ofSize: 15)],
        )
        let snapshotPrepared = TextLabel.PreparedLayout.prepare(attributedString: mutable, fittingWidth: 240)
        mutable.append(NSAttributedString(string: " MUTATED AFTER PREPARE"))
        #expect(snapshotPrepared.attributedString.string == "Immutable snapshot check 中文")

        // Nil width prepares framesetter/metadata without measurement
        let nilWidth = TextLabel.PreparedLayout.prepare(attributedString: Self.makeRichCJKDocument(paragraphs: 2), fittingWidth: nil)
        #expect(nilWidth.measuredWidth == nil)
        #expect(nilWidth.measuredSize == nil)
        let fromNilWidth = TextLabel.Layout(prepared: nilWidth)
        #expect(try layoutFramesetter(fromNilWidth) === layoutFramesetter(TextLabel.Layout(prepared: nilWidth)))
        let freshNil = TextLabel.Layout(attributedString: nilWidth.attributedString)
        let measuredNil = fromNilWidth.sizeThatFits(CGSize(width: 240, height: CGFloat.greatestFiniteMagnitude))
        #expect(measuredNil == freshNil.sizeThatFits(CGSize(width: 240, height: CGFloat.greatestFiniteMagnitude)))
        fromNilWidth.containerSize = CGSize(width: 240, height: ceil(measuredNil.height))
        fromNilWidth.updateHighlightRegions()
        freshNil.containerSize = fromNilWidth.containerSize
        freshNil.updateHighlightRegions()
        Self.expectEquivalentLayouts(fromNilWidth, freshNil)

        // Zero, greatestFiniteMagnitude, and empty text
        let sample = Self.makeRichCJKDocument(paragraphs: 2)
        for width: CGFloat in [0, .greatestFiniteMagnitude] {
            let prepared = TextLabel.PreparedLayout.prepare(attributedString: sample, fittingWidth: width)
            let expected = TextLabel.Layout(attributedString: sample)
                .sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            #expect(prepared.measuredWidth == width)
            #expect(prepared.measuredSize == expected)
            let fromPrepared = TextLabel.Layout(prepared: prepared)
            #expect(fromPrepared.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)) == expected)
        }

        let emptyPrepared = TextLabel.PreparedLayout.prepare(attributedString: NSAttributedString(), fittingWidth: 200)
        #expect(emptyPrepared.measuredSize == .zero)
        let emptyLayout = TextLabel.Layout(prepared: emptyPrepared)
        emptyLayout.containerSize = CGSize(width: 200, height: 40)
        emptyLayout.updateHighlightRegions()
        #expect(emptyLayout.layoutLines.isEmpty)
        #expect(emptyLayout.highlightRegions.isEmpty)

        // adoptPreparedLayout ignores mismatched strings safely
        let other = TextLabel.Layout(attributedString: NSAttributedString(
            string: "Completely different text",
            attributes: [.font: PlatformFont.systemFont(ofSize: 15)],
        ))
        other.adoptPreparedLayout(snapshotPrepared)
        #expect(!other.hasReusableTypesetting)
        #expect(other.attributedString.string == "Completely different text")
    }

    @Test
    func `PreparedLayout matches fresh layout across wide narrow truncation attachments links and paragraph styles`() throws {
        let bodyFont = PlatformFont.systemFont(ofSize: 15)

        let truncatingStyle = NSMutableParagraphStyle()
        truncatingStyle.lineBreakMode = .byTruncatingTail
        truncatingStyle.lineSpacing = 2

        let clippingStyle = NSMutableParagraphStyle()
        clippingStyle.lineBreakMode = .byClipping

        let rightStyle = NSMutableParagraphStyle()
        rightStyle.alignment = .right

        let justifiedStyle = NSMutableParagraphStyle()
        justifiedStyle.alignment = .justified

        let negativeTailStyle = NSMutableParagraphStyle()
        negativeTailStyle.tailIndent = -24

        let attachment = TextLabel.Attachment(size: CGSize(width: 36, height: 22))
        let linkedAttachment = TextLabel.Attachment(size: CGSize(width: 28, height: 18))
        let rich = NSMutableAttributedString(
            string: "跨行链接与附件测试：点击访问 ",
            attributes: [.font: bodyFont],
        )
        try rich.append(NSAttributedString(
            string: "这是一段非常长而且会在窄容器下自动换行跨越多个物理行的超链接文本 with English tokens",
            attributes: [.font: bodyFont, .link: #require(URL(string: "https://example.com/multiline"))],
        ))
        rich.append(NSAttributedString(string: " 后面跟着普通附件 ", attributes: [.font: bodyFont]))
        rich.append(attachment.attributedString(attributes: [.font: bodyFont]))
        rich.append(NSAttributedString(string: " 以及带链接的附件 ", attributes: [.font: bodyFont]))
        try rich.append(linkedAttachment.attributedString(attributes: [
            .font: bodyFont,
            .link: #require(URL(string: "https://example.com/attached-link")),
        ]))
        rich.append(NSAttributedString(string: " 以及行尾空格   \n第二行 مرحبا بالعالم 混合 RTL 文本。", attributes: [.font: bodyFont]))

        let cases: [(NSAttributedString, [CGFloat], CGFloat?)] = try [
            (rich, [420, 150, 88], nil),
            (rich, [150], 34), // clipped / shorter height container
            (
                NSAttributedString(
                    string: "Long single paragraph with byTruncatingTail enabled for narrow width checking 中文截断测试文本内容很长很长",
                    attributes: [.font: bodyFont, .paragraphStyle: truncatingStyle, .link: #require(URL(string: "https://example.com/trunc"))],
                ),
                [140, 320],
                22,
            ),
            (
                NSAttributedString(
                    string: "Long text with byClipping line break mode and trailing spaces    \nSecond line",
                    attributes: [.font: bodyFont, .paragraphStyle: clippingStyle],
                ),
                [120, 280],
                nil,
            ),
            (
                NSAttributedString(
                    string: "Right aligned multi-line paragraph with 中文 and link",
                    attributes: [.font: bodyFont, .paragraphStyle: rightStyle, .link: #require(URL(string: "https://example.com/right"))],
                ),
                [160, 300],
                nil,
            ),
            (
                NSAttributedString(
                    string: "Justified paragraph text needs multiple words to expand inter-word spacing across several lines cleanly.",
                    attributes: [.font: bodyFont, .paragraphStyle: justifiedStyle],
                ),
                [170, 300],
                nil,
            ),
            (
                NSAttributedString(
                    string: "Paragraph with negative tail indent wrapping at a narrow width to verify framesetter fallback.",
                    attributes: [.font: bodyFont, .paragraphStyle: negativeTailStyle],
                ),
                [180, 320],
                nil,
            ),
        ]

        for (doc, widths, forcedHeight) in cases {
            for width in widths {
                let prepared = TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: width)
                let fromPrepared = TextLabel.Layout(prepared: prepared)
                let fresh = TextLabel.Layout(attributedString: doc)

                let expected = fresh.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
                #expect(prepared.measuredSize == expected)
                #expect(fromPrepared.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)) == expected)

                let container = CGSize(width: width, height: forcedHeight ?? ceil(expected.height))
                fromPrepared.containerSize = container
                fromPrepared.updateHighlightRegions()
                fresh.containerSize = container
                fresh.updateHighlightRegions()
                Self.expectEquivalentLayouts(fromPrepared, fresh)
            }
        }
    }

    @Test
    func `PreparedLayout rejects stale cache when dynamic attachment metrics change before adoption`() {
        let font = PlatformFont.systemFont(ofSize: 15)
        let attachment = DynamicAttachment()
        let text = NSMutableAttributedString(string: "Before ", attributes: [.font: font])
        text.append(attachment.attributedString(attributes: [.font: font]))
        text.append(NSAttributedString(string: " after", attributes: [.font: font]))

        let prepared = TextLabel.PreparedLayout.prepare(attributedString: text, fittingWidth: 400)
        let beforeWidth = prepared.measuredSize?.width ?? 0

        attachment.customWidth = 190
        let adopted = TextLabel.Layout(prepared: prepared)
        let after = adopted.sizeThatFits(CGSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        let fresh = TextLabel.Layout(attributedString: text)
            .sizeThatFits(CGSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        #expect(after == fresh)
        #expect(after.width > beforeWidth + 100)
    }

    @Test
    func `cached highlight templates stay accurate across height shifts and unwrapped width changes`() throws {
        let font = PlatformFont.systemFont(ofSize: 15)
        let attachment = TextLabel.Attachment(size: CGSize(width: 24, height: 18))
        let shortDoc = NSMutableAttributedString(string: "Short ", attributes: [.font: font])
        try shortDoc.append(NSAttributedString(
            string: "link",
            attributes: [.font: font, .link: #require(URL(string: "https://example.com/short"))],
        ))
        shortDoc.append(NSAttributedString(string: " ", attributes: [.font: font]))
        shortDoc.append(attachment.attributedString(attributes: [.font: font]))
        shortDoc.append(NSAttributedString(string: " tail   ", attributes: [.font: font]))

        let prepared = TextLabel.PreparedLayout.prepare(attributedString: shortDoc, fittingWidth: 320)
        let layout = TextLabel.Layout(prepared: prepared)

        // Same width, changing container height exercises offsetY materialization from cached templates.
        for height: CGFloat in [40, 120, 300] {
            layout.containerSize = CGSize(width: 320, height: height)
            layout.updateHighlightRegions()
            let fresh = TextLabel.Layout(attributedString: shortDoc)
            fresh.containerSize = CGSize(width: 320, height: height)
            fresh.updateHighlightRegions()
            Self.expectEquivalentLayouts(layout, fresh)
        }

        // Different widths that still fit without soft-wrap reuse the same FrameFill with different containerWidth.
        for width: CGFloat in [260, 190] {
            layout.containerSize = CGSize(width: width, height: 80)
            layout.updateHighlightRegions()
            let fresh = TextLabel.Layout(attributedString: shortDoc)
            fresh.containerSize = CGSize(width: width, height: 80)
            fresh.updateHighlightRegions()
            Self.expectEquivalentLayouts(layout, fresh)
        }
    }

    // MARK: - typesetsInPasses threshold & kCTRunDelegateAttributeName

    private nonisolated static func makeFixedRunDelegate(width: CGFloat = 20, height: CGFloat = 18) -> CTRunDelegate {
        final class Box {
            let width: CGFloat
            let height: CGFloat
            init(width: CGFloat, height: CGFloat) {
                self.width = width
                self.height = height
            }
        }
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateVersion1,
            dealloc: { refCon in Unmanaged<Box>.fromOpaque(refCon).release() },
            getAscent: { refCon in Unmanaged<Box>.fromOpaque(refCon).takeUnretainedValue().height * 0.8 },
            getDescent: { refCon in Unmanaged<Box>.fromOpaque(refCon).takeUnretainedValue().height * 0.2 },
            getWidth: { refCon in Unmanaged<Box>.fromOpaque(refCon).takeUnretainedValue().width },
        )
        let box = Unmanaged.passRetained(Box(width: width, height: height))
        return CTRunDelegateCreate(&callbacks, box.toOpaque())!
    }

    private nonisolated static func makeRunDelegateDocument(
        paragraphs: Int,
        delegateInterval: Int,
        fillerCount: Int,
    ) -> NSAttributedString {
        let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let runDelegateKey = NSAttributedString.Key(kCTRunDelegateAttributeName as String)
        let filler = String(repeating: "word ", count: fillerCount)
        let result = NSMutableAttributedString()
        for index in 0 ..< paragraphs {
            result.append(NSAttributedString(string: "P\(index) \(filler)", attributes: attrs))
            if delegateInterval > 0, index.isMultiple(of: delegateInterval) {
                var delegateAttrs = attrs
                delegateAttrs[runDelegateKey] = makeFixedRunDelegate()
                result.append(NSAttributedString(string: "\u{FFFC}", attributes: delegateAttrs))
            }
            result.append(NSAttributedString(string: "\n", attributes: attrs))
        }
        return result.copy() as! NSAttributedString
    }

    @Test
    func `typesetsInPasses respects longStringLength threshold and raw kCTRunDelegateAttributeName`() async throws {
        // Below longStringLength (10,240): many run delegates must still stay in a single pass.
        let shortDoc = Self.makeRunDelegateDocument(paragraphs: 80, delegateInterval: 1, fillerCount: 10)
        #expect(shortDoc.length < 10240)
        let shortLayout = TextLabel.Layout(attributedString: shortDoc)
        shortLayout.passPolicy = .init(workPerPass: 10, minimumPassLength: 10, maximumPasses: 12)
        shortLayout.containerSize = CGSize(width: 300, height: 10000)
        #expect(shortLayout.typesettingPassCount == 1)

        // Above longStringLength with <= 1 run delegate stays in a single pass.
        let singleDelegateDoc = Self.makeRunDelegateDocument(paragraphs: 160, delegateInterval: 200, fillerCount: 16)
        #expect(singleDelegateDoc.length > 10240)
        let singleDelegateLayout = TextLabel.Layout(attributedString: singleDelegateDoc)
        singleDelegateLayout.containerSize = CGSize(width: 300, height: 20000)
        #expect(singleDelegateLayout.typesettingPassCount == 1)

        // Above longStringLength with enough raw CTRunDelegates triggers multi-pass in both
        // Layout and background PreparedLayout, matching single-pass output line-for-line.
        let prepared = await Task.detached {
            let doc = Self.makeRunDelegateDocument(paragraphs: 180, delegateInterval: 4, fillerCount: 16)
            return TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: 300)
        }.value
        let longDoc = prepared.attributedString
        #expect(longDoc.length > 10240)
        let measured = try #require(prepared.measuredSize)

        let fromPrepared = TextLabel.Layout(prepared: prepared)
        fromPrepared.containerSize = CGSize(width: 300, height: ceil(measured.height))
        fromPrepared.updateHighlightRegions()
        #expect(fromPrepared.typesettingPassCount > 1)

        let onePass = TextLabel.Layout(attributedString: longDoc)
        onePass.passPolicy = .init(workPerPass: .max / 4, minimumPassLength: 0, maximumPasses: 1)
        let onePassSize = onePass.sizeThatFits(CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        onePass.containerSize = CGSize(width: 300, height: ceil(onePassSize.height))
        onePass.updateHighlightRegions()
        #expect(onePass.typesettingPassCount == 1)
        #expect(measured == onePassSize)

        let preparedLines = fromPrepared.layoutLines
        let singleLines = onePass.layoutLines
        #expect(preparedLines.count == singleLines.count)
        for (a, b) in zip(preparedLines, singleLines) {
            #expect(a.stringRange == b.stringRange)
            #expect(abs(a.baselineOrigin.x - b.baselineOrigin.x) < 1e-5)
            #expect(abs(a.baselineOrigin.y - b.baselineOrigin.y) < 1e-5)
            #expect(abs(a.rect.height - b.rect.height) < 1e-5)
        }
    }

    // MARK: - Shrink-wrap no-soft-wrap adoption & RTL detection

    @Test
    func `unwrapped text measured at max width adopts fill at shrink-wrapped width`() {
        let doc = NSAttributedString(
            string: "收到，已经处理完成！\n第二行简短回复。",
            attributes: [.font: PlatformFont.systemFont(ofSize: 15)],
        )
        let layout = TextLabel.Layout(attributedString: doc)
        let measured = layout.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
        let shrinkWidth = ceil(measured.width)
        #expect(shrinkWidth < 320)

        layout.containerSize = CGSize(width: shrinkWidth, height: ceil(measured.height))
        let fresh = TextLabel.Layout(attributedString: doc)
        fresh.containerSize = layout.containerSize
        Self.expectEquivalentLayouts(layout, fresh)
    }

    @Test
    func `RTL detection matches across ASCII, CJK, directional marks and supplementary scripts`() {
        let font = PlatformFont.systemFont(ofSize: 15)
        let ltrCases = [
            "Plain ASCII text for fast path",
            String(repeating: "中文与日本語と한국어混合文本🚀✨", count: 40),
            String(repeating: "a", count: 600) + "中文结尾",
        ]
        for text in ltrCases {
            let attributed = NSAttributedString(string: text, attributes: [.font: font])
            #expect(TextLabel.Layout.frameDerivedMeasurementIsSafe(in: attributed))
        }

        let rtlCases = [
            "Hello العربية",
            "Hello עברית",
            String(repeating: "中文填充", count: 140) + "\u{200F}",
            // Supplementary RTL script U+10800 (Cypriot / ancient RTL) across >512 UTF-16 boundary
            String(repeating: "中", count: 511) + "\u{10800}",
            String(repeating: "中", count: 512) + "\u{1E900}",
        ]
        for text in rtlCases {
            let attributed = NSAttributedString(string: text, attributes: [.font: font])
            #expect(!TextLabel.Layout.frameDerivedMeasurementIsSafe(in: attributed))
        }
    }

    // MARK: - TextLabelView integration

    #if !os(watchOS)
        private final class CountingLayoutLabel: TextLabelView {
            final class CustomLayout: TextLabel.Layout {}

            var makeLayoutCallCount = 0

            override func makeTextLayout(_ attributedText: NSAttributedString) -> TextLabel.Layout {
                makeLayoutCallCount += 1
                return CustomLayout(attributedString: attributedText)
            }
        }

        @Test
        func `convenience init invokes makeTextLayout once and preserves subclass layout`() {
            let nonEmpty = CountingLayoutLabel(attributedText: NSAttributedString(string: "Hello"))
            #expect(nonEmpty.makeLayoutCallCount == 1)
            #expect(nonEmpty.textLayout is CountingLayoutLabel.CustomLayout)

            let empty = CountingLayoutLabel(attributedText: NSAttributedString(string: ""))
            #expect(empty.makeLayoutCallCount == 1)
            #expect(empty.textLayout is CountingLayoutLabel.CustomLayout)
        }

        @Test
        func `setTextLayout and setPreparedLayout reuse typesetting and preserve subclass layout`() throws {
            let width: CGFloat = 280
            let docs = (0 ..< 4).map { Self.makeRichCJKDocument(variant: $0, paragraphs: 5) }
            let cachedLayouts = docs.map { doc -> TextLabel.Layout in
                let layout = TextLabel.Layout(attributedString: doc)
                _ = layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
                return layout
            }
            let preparedLayouts = docs.map { TextLabel.PreparedLayout.prepare(attributedString: $0, fittingWidth: width) }

            let label = CountingLayoutLabel(frame: CGRect(x: 0, y: 0, width: width, height: 300))
            for index in docs.indices {
                label.setTextLayout(cachedLayouts[index])
                #expect(label.textLayout is CountingLayoutLabel.CustomLayout)
                #expect(label.textLayout !== cachedLayouts[index])
                #expect(try layoutFramesetter(label.textLayout) === layoutFramesetter(cachedLayouts[index]))

                let size = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
                label.frame = CGRect(x: 0, y: 0, width: width, height: size.height)
                performLayoutPass(label)

                let reference = TextLabelView(attributedText: docs[index])
                reference.frame = label.frame
                performLayoutPass(reference)
                Self.expectEquivalentLayouts(label.textLayout, reference.textLayout)
            }

            for index in docs.indices.reversed() {
                label.setPreparedLayout(preparedLayouts[index])
                #expect(label.textLayout is CountingLayoutLabel.CustomLayout)
                let size = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
                label.frame = CGRect(x: 0, y: 0, width: width, height: size.height)
                performLayoutPass(label)

                let reference = TextLabelView(attributedText: docs[index])
                reference.frame = label.frame
                performLayoutPass(reference)
                Self.expectEquivalentLayouts(label.textLayout, reference.textLayout)
            }
        }

        @Test
        func `two views sharing one PreparedLayout at different widths stay independent`() {
            let doc = Self.makeRichCJKDocument(paragraphs: 6)
            let prepared = TextLabel.PreparedLayout.prepare(attributedString: doc, fittingWidth: 300)

            final class TintedBackgroundRenderer: TextLabel.LineRenderer {
                var drawnLineCount = 0

                override func drawBackground(
                    of _: CTLine,
                    at _: Int,
                    in context: CGContext,
                    layout _: TextLabel.Layout,
                ) {
                    drawnLineCount += 1
                    context.setFillColor(PlatformColor.systemYellow.withAlphaComponent(0.25).cgColor)
                    let origin = context.textPosition
                    context.fill(CGRect(x: origin.x, y: origin.y - 2, width: 20, height: 10))
                }
            }

            let wide = TextLabelView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
            let tallSameWidth = TextLabelView(frame: CGRect(x: 0, y: 0, width: 300, height: 650))
            let narrow = TextLabelView(frame: CGRect(x: 0, y: 0, width: 160, height: 800))

            let customRenderer = TintedBackgroundRenderer()
            tallSameWidth.lineRenderer = customRenderer
            wide.isSelectable = true

            wide.setPreparedLayout(prepared)
            tallSameWidth.setPreparedLayout(prepared)
            narrow.setPreparedLayout(prepared)
            performLayoutPass(wide)
            performLayoutPass(tallSameWidth)
            performLayoutPass(narrow)

            wide.selectionRange = NSRange(location: 0, length: 12)
            #expect(wide.selectionRange == NSRange(location: 0, length: 12))
            #expect(tallSameWidth.selectionRange == nil)
            #expect(narrow.selectionRange == nil)

            #expect(wide.textLayout !== tallSameWidth.textLayout)
            #expect(wide.textLayout !== narrow.textLayout)
            #expect(wide.textLayout.containerSize == CGSize(width: 300, height: 400))
            #expect(tallSameWidth.textLayout.containerSize == CGSize(width: 300, height: 650))
            #expect(narrow.textLayout.containerSize == CGSize(width: 160, height: 800))
            #expect(narrow.layoutLines.count > wide.layoutLines.count)

            // HighlightRegion instances must not alias across views even when sharing a FrameFill.
            let wideRegionIDs = Set(wide.highlightRegions.map(ObjectIdentifier.init))
            let tallRegionIDs = Set(tallSameWidth.highlightRegions.map(ObjectIdentifier.init))
            let narrowRegionIDs = Set(narrow.highlightRegions.map(ObjectIdentifier.init))
            #expect(!wideRegionIDs.isEmpty)
            #expect(wideRegionIDs.isDisjoint(with: tallRegionIDs))
            #expect(wideRegionIDs.isDisjoint(with: narrowRegionIDs))

            // Verify each cell matches an independent fresh TextLabelView.
            for cell in [wide, narrow] {
                let reference = TextLabelView(attributedText: doc)
                reference.frame = cell.frame
                performLayoutPass(reference)
                Self.expectEquivalentLayouts(cell.textLayout, reference.textLayout)
            }
            // tallSameWidth has a custom lineRenderer, so its rendering diverges from plain wide
            // without polluting wide's renderer.
            #expect(wide.textLayout.lineRenderer == nil)
            #expect(tallSameWidth.textLayout.lineRenderer === customRenderer)
            _ = Self.renderLayout(tallSameWidth.textLayout)
            #expect(customRenderer.drawnLineCount == tallSameWidth.layoutLines.count)
        }

        @Test(.tags(.memory))
        func `PreparedLayout with attachments links and views deallocates without leaks`() {
            weak var weakPrepared: TextLabel.PreparedLayout?
            weak var weakLabel: TextLabelView?
            weak var weakLayout: TextLabel.Layout?
            weak var weakFramesetter: CTFramesetter?
            weak var weakAttachment: TextLabel.Attachment?
            weak var weakAttachmentView: PlatformView?
            weak var weakAction: TextLabel.LineDrawingAction?

            autoreleasepool {
                let attachmentView = PlatformView(frame: CGRect(x: 0, y: 0, width: 24, height: 18))
                let attachment = TextLabel.Attachment(size: CGSize(width: 24, height: 18), view: attachmentView)
                let action = TextLabel.LineDrawingAction { _, _, _ in }

                let text = uniqueText("PreparedMem", length: 120)
                text.addAttribute(.litextLineDrawingAction, value: action, range: NSRange(location: 0, length: 10))
                appendLink(to: text, "click")
                appendAttachment(to: text, attachment)

                let prepared = TextLabel.PreparedLayout.prepare(attributedString: text, fittingWidth: 260)
                let label = TextLabelView(frame: CGRect(x: 0, y: 0, width: 260, height: 220))
                label.setPreparedLayout(prepared)
                performLayoutPass(label)
                render(label)

                weakPrepared = prepared
                weakLabel = label
                weakLayout = label.textLayout
                weakFramesetter = try? layoutFramesetter(label.textLayout)
                weakAttachment = attachment
                weakAttachmentView = attachmentView
                weakAction = action
            }

            evictCoreTextLastTypesetAttributes()
            #expect(weakPrepared == nil)
            #expect(weakLabel == nil)
            #expect(weakLayout == nil)
            #expect(weakFramesetter == nil)
            #expect(weakAttachment == nil)
            #expect(weakAttachmentView == nil)
            #expect(weakAction == nil)
        }

        #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
            private final class TrackingDisplayLabel: TextLabelView {
                var displayCount = 0
                var intrinsicInvalidationCount = 0

                override func setNeedsDisplay() {
                    displayCount += 1
                    super.setNeedsDisplay()
                }

                override func invalidateIntrinsicContentSize() {
                    intrinsicInvalidationCount += 1
                    super.invalidateIntrinsicContentSize()
                }
            }

            @Test
            func `UIKit appearance change redraws without invalidating text layout`() {
                let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
                TestWindows.keepAlive(window)
                window.overrideUserInterfaceStyle = .light

                let label = TrackingDisplayLabel(attributedText: Self.makeRichCJKDocument(paragraphs: 3))
                label.frame = CGRect(x: 0, y: 0, width: 260, height: 200)
                window.addSubview(label)
                window.layoutIfNeeded()
                label.layoutIfNeeded()

                let generationBefore = label.textLayout.generation
                let regionsBefore = Set(label.highlightRegions.map(ObjectIdentifier.init))
                label.displayCount = 0
                label.intrinsicInvalidationCount = 0

                window.overrideUserInterfaceStyle = .dark
                window.layoutIfNeeded()
                label.layoutIfNeeded()

                #expect(label.traitCollection.userInterfaceStyle == .dark)
                #expect(label.displayCount > 0)
                #expect(!label.flags.layoutIsDirty)
                #expect(label.textLayout.generation == generationBefore)
                #expect(Set(label.highlightRegions.map(ObjectIdentifier.init)) == regionsBefore)
                #expect(label.intrinsicInvalidationCount == 0)
            }
        #endif

        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            @Test
            func `AppKit returning to a window at the same display scale keeps layout`() {
                let window = makeWindow()
                let label = TextLabelView(attributedText: Self.makeRichCJKDocument(paragraphs: 3))
                label.frame = CGRect(x: 0, y: 0, width: 260, height: 180)
                addToWindow(label, window)
                #expect(!label.flags.layoutIsDirty)
                let layoutBefore = label.textLayout

                label.removeFromSuperview()
                #expect(!label.flags.layoutIsDirty)
                window.contentView?.addSubview(label)
                #expect(!label.flags.layoutIsDirty)
                #expect(label.textLayout === layoutBefore)
            }

            private final class TrackingAppKitLabel: TextLabelView {
                var displayRequestCount = 0
                var intrinsicInvalidationCount = 0

                override var needsDisplay: Bool {
                    get { super.needsDisplay }
                    set {
                        super.needsDisplay = newValue
                        if newValue {
                            displayRequestCount += 1
                        }
                    }
                }

                override func invalidateIntrinsicContentSize() {
                    intrinsicInvalidationCount += 1
                    super.invalidateIntrinsicContentSize()
                }
            }

            @Test
            func `AppKit display scale changes invalidate layout while appearance changes only redraw`() {
                let window = makeWindow()
                let label = TrackingAppKitLabel(attributedText: Self.makeRichCJKDocument(paragraphs: 3))
                label.frame = CGRect(x: 0, y: 0, width: 260, height: 180)
                addToWindow(label, window)
                #expect(!label.flags.layoutIsDirty)
                let generationBefore = label.textLayout.generation
                let regionsBefore = Set(label.highlightRegions.map(ObjectIdentifier.init))

                // Effective appearance change must request redraw without invalidating layout.
                label.displayRequestCount = 0
                label.intrinsicInvalidationCount = 0
                label.viewDidChangeEffectiveAppearance()
                #expect(label.displayRequestCount > 0)
                #expect(label.intrinsicInvalidationCount == 0)
                #expect(!label.flags.layoutIsDirty)
                #expect(label.textLayout.generation == generationBefore)
                #expect(Set(label.highlightRegions.map(ObjectIdentifier.init)) == regionsBefore)

                // Backing properties at identical scale must leave layout clean.
                label.viewDidChangeBackingProperties()
                #expect(!label.flags.layoutIsDirty)

                // Backing properties at a different scale must invalidate layout.
                label.flags.laidOutDisplayScale = label.displayScale + 1
                label.viewDidChangeBackingProperties()
                #expect(label.flags.layoutIsDirty)
                performLayoutPass(label)
                #expect(!label.flags.layoutIsDirty)
                #expect(label.flags.laidOutDisplayScale == label.displayScale)

                // Returning to a window at a different display scale must invalidate layout.
                label.removeFromSuperview()
                label.flags.laidOutDisplayScale = label.displayScale + 1
                window.contentView?.addSubview(label)
                #expect(label.flags.layoutIsDirty)
                performLayoutPass(label)
                #expect(!label.flags.layoutIsDirty)
                #expect(label.flags.laidOutDisplayScale == label.displayScale)
            }
        #endif
    #endif
}
