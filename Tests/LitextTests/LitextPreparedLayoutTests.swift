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
        let lhsRegions = lhs.highlightRegions.map(\.stringRange).sorted { $0.location < $1.location }
        let rhsRegions = rhs.highlightRegions.map(\.stringRange).sorted { $0.location < $1.location }
        #expect(lhsRegions == rhsRegions, sourceLocation: sourceLocation)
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

            let wide = TextLabelView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
            let narrow = TextLabelView(frame: CGRect(x: 0, y: 0, width: 160, height: 800))
            wide.setPreparedLayout(prepared)
            narrow.setPreparedLayout(prepared)
            performLayoutPass(wide)
            performLayoutPass(narrow)

            #expect(wide.textLayout.containerSize == CGSize(width: 300, height: 400))
            #expect(narrow.textLayout.containerSize == CGSize(width: 160, height: 800))
            #expect(narrow.layoutLines.count > wide.layoutLines.count)
        }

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
        #endif
    #endif
}
