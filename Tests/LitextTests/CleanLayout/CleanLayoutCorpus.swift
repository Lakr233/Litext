//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreText
import Foundation
@testable import Litext
import Testing

enum CleanLayoutCorpus: String, CaseIterable, Sendable, CustomTestStringConvertible {
    case empty, singleCharacter, whitespaceOnly, trailingNewline, blankLines, crlf
    case longUnbreakableWord, latinParagraphs, cjk, arabic, hebrew, mixedBidi, emoji, combiningMarks
    case mixedFontSizes, fontWithLeading, paragraphSpacing, indents
    case centered, rightAligned, justified, lineHeightMultiple, minimumLineHeight, maximumLineHeight
    case links, attachments, attachmentsOnly

    var testDescription: String {
        rawValue
    }

    var drawsInk: Bool {
        ![.empty, .whitespaceOnly, .attachmentsOnly].contains(self)
    }

    var hasGlyphOverhang: Bool {
        [.fontWithLeading, .maximumLineHeight, .arabic, .mixedBidi, .emoji, .rightAligned].contains(self)
    }

    var checkedAlignment: NSTextAlignment? {
        switch self {
        case .centered: .center
        case .rightAligned: .right
        case .justified: .justified
        default: nil
        }
    }

    @MainActor
    var topSpacingAllowance: CGFloat {
        switch self {
        case .paragraphSpacing: return 8
        case .lineHeightMultiple:
            let font = PlatformFont.systemFont(ofSize: 15) as CTFont
            return 0.6 * (CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font))
        default: return 0
        }
    }

    @MainActor
    func makeText() -> NSAttributedString {
        let body = PlatformFont.systemFont(ofSize: 15)
        let latin = "The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs, then sphinx of black quartz, judge my vow."
        func plain(_ s: String, font: CTFont? = nil) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: font ?? body])
        }
        func styled(_ s: String, _ cfg: (NSMutableParagraphStyle) -> Void) -> NSAttributedString {
            let style = NSMutableParagraphStyle()
            cfg(style)
            return testText(s, font: body, style: style)
        }

        switch self {
        case .empty: return NSAttributedString()
        case .singleCharacter: return plain("W")
        case .whitespaceOnly: return plain("   \t  ")
        case .trailingNewline: return plain("Hello world, this line ends with a newline\n")
        case .blankLines: return plain("\nFirst paragraph\n\n\nLast paragraph after blank lines\n\n")
        case .crlf: return plain("Line one ends with CRLF\r\nLine two too\r\n\r\nLine four after a blank one")
        case .longUnbreakableWord: return plain("See https://example.com/averyveryverylongpathsegmentwithoutanybreakopportunityABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789abcdefghijklmnopqrstuvwxyz for details")
        case .latinParagraphs: return plain(latin + "\n" + latin + " Waltz, bad nymph, for quick jigs vex.")
        case .cjk: return plain("日本語のテキストは単語の間にスペースを入れません。中文排版也是如此，标点符号「引号」需要避头尾。한국어 문장도 함께 포함합니다.")
        case .arabic: return plain("مرحبا بالعالم، هذا نص عربي طويل لاختبار التفاف الأسطر في التخطيط. لا إله إلا الله")
        case .hebrew: return plain("שלום עולם, זהו טקסט עברי ארוך לבדיקת שבירת שורות בפריסה.")
        case .mixedBidi: return plain("Hello שלום world עולם 123 مرحبا end. (Parentheses) [עברית 42] done")
        case .emoji: return plain("Family 👨‍👩‍👧‍👦 thumbs 👍🏽 flag 🇯🇵 fire ❤️‍🔥 rainbow 🏳️‍🌈 done 😀😀😀")
        case .combiningMarks: return plain("Cafe\u{301} na\u{308}ive cre\u{300}me bru\u{302}le\u{301}e n\u{303} a\u{30A}ngstro\u{308}m")
        case .mixedFontSizes:
            let text = NSMutableAttributedString()
            for i in 0 ..< 3 {
                text.append(testText("Heading \(i) ", font: PlatformFont.boldSystemFont(ofSize: 32)))
                text.append(testText("followed by small body text that keeps going for a while. ", size: 11))
            }
            return text
        case .fontWithLeading: return plain(latin + "\n日本語の行間テスト。" + latin, font: leadingFont(size: 16))
        case .paragraphSpacing: return styled(latin + "\n" + latin + "\nShort last paragraph.") { $0.lineSpacing = 6; $0.paragraphSpacing = 10; $0.paragraphSpacingBefore = 8 }
        case .indents: return styled(latin + "\n" + latin) { $0.firstLineHeadIndent = 24; $0.headIndent = 12; $0.tailIndent = -16 }
        case .centered: return styled(latin + "\nShort centered line\n" + latin) { $0.alignment = .center }
        case .rightAligned: return styled(latin + "\nShort right line\n" + latin) { $0.alignment = .right }
        case .justified: return styled(latin + " " + latin + "\n" + latin) { $0.alignment = .justified }
        case .lineHeightMultiple: return styled(latin + "\n" + latin) { $0.lineHeightMultiple = 1.6 }
        case .minimumLineHeight: return styled(latin + "\n" + latin) { $0.minimumLineHeight = 30 }
        case .maximumLineHeight: return styled(latin + "\n" + latin) { $0.maximumLineHeight = 13 }
        case .links:
            let text = NSMutableAttributedString(attributedString: plain("Read the "))
            text.append(NSAttributedString(string: "documentation", attributes: [.font: body, .link: "https://example.com/docs"]))
            text.append(plain(" or follow "))
            text.append(NSAttributedString(string: "this considerably longer link that is likely to wrap across several lines", attributes: [.font: body, .link: URL(string: "https://example.com/long")!]))
            text.append(plain(" before the end."))
            return text
        case .attachments:
            let text = NSMutableAttributedString(attributedString: plain("Small "))
            for (sz, tail) in [(CGSize(width: 10, height: 10), " then a tall one "), (CGSize(width: 40, height: 60), " and a wide flat one "), (CGSize(width: 90, height: 6), " closing the paragraph.")] {
                text.append(TextLabel.Attachment(size: sz).attributedString(attributes: [.font: body]))
                text.append(plain(tail))
            }
            return text
        case .attachmentsOnly:
            let text = NSMutableAttributedString()
            for sz in [CGSize(width: 20, height: 20), CGSize(width: 30, height: 45), CGSize(width: 12, height: 8)] {
                text.append(TextLabel.Attachment(size: sz).attributedString())
            }
            return text
        }
    }
}
