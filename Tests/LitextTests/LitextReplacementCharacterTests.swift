//
//  Created by Litext Team.
//  Copyright (c) 2026 Litext Team. All rights reserved.
//

import CoreText
import Foundation
@testable import Litext
import Testing

@MainActor
@Suite("Bare object replacement characters")
struct LitextReplacementCharacterTests {
    private static let replacement = TextLabel.Attachment.replacementText
    private static let fontKey = NSAttributedString.Key(kCTFontAttributeName as String)
    private static let paragraphStyleKey = NSAttributedString.Key(kCTParagraphStyleAttributeName as String)
    private static let runDelegateKey = NSAttributedString.Key(kCTRunDelegateAttributeName as String)

    enum FontCase: String, CaseIterable, CustomTestStringConvertible {
        case missingGlyph, wideGlyph, noFont
        var testDescription: String {
            rawValue
        }
    }

    private nonisolated static func replacementGlyph(in font: CTFont) -> CGFloat? {
        var character: UniChar = 0xFFFC, glyph: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1) else { return nil }
        return CGFloat(CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1))
    }

    private static func fontWithoutReplacementGlyph(size: CGFloat = 17) -> CTFont? {
        ["PingFangSC-Regular", "Helvetica"].map { CTFontCreateWithName($0 as CFString, size, nil) }.first { replacementGlyph(in: $0) == nil }
    }

    private static func fontWithWideReplacementGlyph(size: CGFloat = 17) -> CTFont? {
        ["ArialMT", "TimesNewRomanPSMT"].map { CTFontCreateWithName($0 as CFString, size, nil) }.first { (replacementGlyph(in: $0) ?? 0) > 0 }
    }

    private nonisolated static let systemFontShowsReplacementAsEmpty: Bool = {
        guard let font = CTFontCreateUIFontForLanguage(.system, 17, nil) else { return false }
        return replacementGlyph(in: font) == 0
    }()

    private static func layOut(_ layout: TextLabel.Layout, width: CGFloat = 300) {
        layout.containerSize = CGSize(width: width, height: ceil(layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height))
    }

    private static func layOut(_ string: NSAttributedString, width: CGFloat = 300) -> TextLabel.Layout {
        let layout = TextLabel.Layout(attributedString: string); layOut(layout, width: width); return layout
    }

    private static func listItem(_ text: String, font: CTFont, indent: CGFloat = 24) -> NSAttributedString {
        var headIndent = indent
        let settings = withUnsafeBytes(of: &headIndent) { bytes in
            [CTParagraphStyleSetting(spec: .firstLineHeadIndent, valueSize: bytes.count, value: bytes.baseAddress!),
             CTParagraphStyleSetting(spec: .headIndent, valueSize: bytes.count, value: bytes.baseAddress!)]
        }
        return NSAttributedString(string: replacement + text, attributes: [fontKey: font, paragraphStyleKey: CTParagraphStyleCreate(settings, settings.count)])
    }

    private static func firstRunAttributes(of line: CTLine) -> NSDictionary {
        CTRunGetAttributes((CTLineGetGlyphRuns(line) as! [CTRun])[0]) as NSDictionary
    }

    @Test(arguments: FontCase.allCases)
    func `bare replacement character takes no width regardless of font`(fontCase: FontCase) throws {
        let attrs: [NSAttributedString.Key: Any] = switch fontCase {
        case .missingGlyph: try [Self.fontKey: #require(Self.fontWithoutReplacementGlyph())]
        case .wideGlyph: try [Self.fontKey: #require(Self.fontWithWideReplacementGlyph())]
        case .noFont: [:]
        }
        let layout = Self.layOut(NSAttributedString(string: Self.replacement + "Text", attributes: attrs))
        #expect(try CTLineGetOffsetForStringIndex(#require(layout.layoutLines.first).line, 1, nil) == 0)
    }

    @Test func `list alignment, run metrics, string preservation, drawing, and real attachments`() throws {
        let font = try #require(Self.fontWithoutReplacementGlyph())

        let list = Self.layOut(Self.listItem("打开后默认是前置镜头，对准脸就会自动盖上鬼脸，鬼脸会随脸移动、缩放和歪头。", font: font), width: 240)
        let listLines = list.layoutLines
        try #require(listLines.count >= 2)
        #expect(listLines[0].baselineOrigin.x + CTLineGetOffsetForStringIndex(listLines[0].line, 1, nil) == listLines[1].baselineOrigin.x)

        let bareString = NSAttributedString(string: Self.replacement, attributes: [Self.fontKey: font])
        let bareLayout = Self.layOut(bareString)
        let bareLine = try #require(bareLayout.layoutLines.first)
        #expect(abs(bareLine.rect.height - (CTFontGetAscent(font) + CTFontGetDescent(font))) < 0.001)
        let runFont = try #require(Self.firstRunAttributes(of: bareLine.line)[kCTFontAttributeName] as CFTypeRef?)
        #expect(CFEqual(runFont, font))
        #expect(bareLayout.attributedString.isEqual(to: bareString) && bareLayout.attributedString.attribute(Self.runDelegateKey, at: 0, effectiveRange: nil) == nil)
        #expect(inkedPixels(viewSize: bareLayout.containerSize) { bareLayout.draw(in: $0) } == 0)

        let attachment = TextLabel.Attachment(size: CGSize(width: 40, height: 10))
        let attText = NSMutableAttributedString(attributedString: attachment.attributedString(attributes: [Self.fontKey: font]))
        attText.append(NSAttributedString(string: "Text", attributes: [Self.fontKey: font]))
        #expect(try CTLineGetOffsetForStringIndex(#require(Self.layOut(attText).layoutLines.first).line, 1, nil) == 40)
    }

    @Test(.enabled(if: systemFontShowsReplacementAsEmpty))
    func `a replacement character the font already shows as empty is left to the font`() throws {
        let font = try #require(CTFontCreateUIFontForLanguage(.system, 17, nil))
        let layout = Self.layOut(NSAttributedString(string: Self.replacement + "Text", attributes: [Self.fontKey: font]))
        #expect(try Self.firstRunAttributes(of: #require(layout.layoutLines.first).line)[kCTRunDelegateAttributeName] == nil)
    }

    @Test func `a streamed list reuses the lines before its last item`() throws {
        let font = try #require(Self.fontWithoutReplacementGlyph(size: 15))
        let items = (0 ..< 8).map { Self.listItem("Item \($0) has enough words in it to wrap onto a second line.\n", font: font) }
        func document(_ count: Int) -> NSAttributedString {
            let text = NSMutableAttributedString(); items.prefix(count).forEach(text.append); return text
        }
        let previous = Self.layOut(document(6), width: 220)
        let reused = TextLabel.Layout(attributedString: document(8))
        reused.reuseTypesetting(from: previous); Self.layOut(reused, width: 220)
        let fresh = Self.layOut(document(8), width: 220)
        #expect(reused.reusedLineCount > 0 && reused.layoutLines.count == fresh.layoutLines.count)
        #expect(zip(reused.layoutLines, fresh.layoutLines).allSatisfy { $0.stringRange == $1.stringRange && $0.baselineOrigin == $1.baselineOrigin })
        #expect(reused.layoutLines.filter { (reused.attributedString.string as NSString).character(at: $0.stringRange.location) == 0xFFFC }.allSatisfy { CTLineGetOffsetForStringIndex($0.line, $0.stringRange.location + 1, nil) == 0 })
    }
}
