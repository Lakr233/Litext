//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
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

struct HostileString: CustomTestStringConvertible, Sendable {
    let name: String
    let units: [UInt16]
    var testDescription: String {
        name
    }

    var nsString: NSString {
        NSString(characters: units, length: units.count)
    }

    init(_ name: String, units: [UInt16]) {
        self.name = name; self.units = units
    }

    init(_ name: String, _ string: String) {
        self.init(name, units: Array(string.utf16))
    }

    static var all: [HostileString] {
        let repeats = StressMode.pick(1, full: 5)
        let combining = (0 ..< 3000 * repeats).map { UInt16(0x0300 + $0 % 0x70) }
        let zwjFamily = Array(repeating: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}", count: 300 * repeats).joined()
        let sep: [UInt16] = [0x0A, 0x0D, 0x0D, 0x0A, 0x0B, 0x0C, 0x85, 0x2028, 0x2029, 0x1C, 0x1D, 0x1E]
        return [
            HostileString("lone high surrogate", units: Array("start ".utf16) + [0xD83D] + Array(" end".utf16)),
            HostileString("lone low surrogate", units: Array("start ".utf16) + [0xDE00] + Array(" end".utf16)),
            HostileString("reversed surrogate pair", units: [0xDE00, 0xD83D, 0x41, 0xDBFF, 0xDBFF, 0xDFFF, 0xDC00]),
            HostileString("only lone surrogates", units: (0 ..< 200).map { $0 % 2 == 0 ? 0xD800 : 0xDFFF }),
            HostileString("unpaired bidi controls", "abc \u{202E}RLO without PDF \u{2067}RLI \u{2066}LRI \u{202C}\u{202C}\u{2069}\u{2069} \u{202B}\u{202A} שלום عربي end"),
            HostileString("200 nested embeddings", String(repeating: "\u{202B}a\u{202A}b", count: 100) + "x" + String(repeating: "\u{202C}", count: 50)),
            HostileString("combining marks on one base", units: [0x61] + combining + Array(" next word".utf16)),
            HostileString("combining marks with no base", units: combining),
            HostileString("chained zero-width joiners", "x" + String(repeating: "\u{200D}", count: 2000) + "y"),
            HostileString("long ZWJ family sequence", zwjFamily + " tail"),
            HostileString("long flag run", String(repeating: "\u{1F1EF}\u{1F1F5}\u{1F1FA}", count: 100 * repeats)),
            HostileString("variation selectors", String(repeating: "a\u{FE0F}\u{FE0E}\u{E0100}", count: 500)),
            HostileString("U+FFFC without an attachment", "before \u{FFFC}\u{FFFC} middle \u{FFFC}"),
            HostileString("NUL characters", units: [0x00, 0x41, 0x00, 0x00, 0x20, 0x42, 0x00]),
            HostileString("only NULs", units: Array(repeating: 0, count: 500)),
            HostileString("every separator", units: (0 ..< 30).flatMap { [UInt16(0x61 + $0 % 26)] + sep }),
            HostileString("only separators", units: Array((0 ..< 40).map { _ in sep }.joined())),
            HostileString("CRLF and lone CR", String(repeating: "line\r\nline\rline\n", count: 100)),
            HostileString("tabs and soft hyphens", String(repeating: "\t\u{00AD}a\u{00AD}\t", count: 300)),
            HostileString("noncharacters and private use", units: [0xFFFE, 0xFFFF, 0xDBFF, 0xDFFF, 0xE000, 0xF8FF, 0xFDD0, 0xFDEF, 0x20, 0x41]),
            HostileString("Zalgo", String(repeating: "Z\u{0351}\u{0352}\u{0357}\u{035B}\u{0346}a\u{0344}\u{0310}\u{0352}l\u{0350}g\u{0363}o", count: 200)),
            HostileString("Thai and Devanagari clusters", String(repeating: "क्षत्रिय ฟ้้้้้้ ", count: 200)),
            HostileString("empty", ""), HostileString("single space", " "), HostileString("single newline", "\n"),
        ]
    }
}

@MainActor
@Suite("Stress: hostile strings", .tags(.stress), StressMode.enabled)
struct StressHostileStringTests {
    private static let font = PlatformFont.systemFont(ofSize: 15)

    private func audit(_ text: NSAttributedString, name: String) {
        let length = text.length, ctx = makeBitmapContext()
        for width: CGFloat in [1, 37, 320, 4000] {
            let layout = TextLabel.Layout(attributedString: text)
            let size = CGSize(width: width, height: max(layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height, 10))
            var audit = LayoutAudit()
            audit.audit(layout, containerSize: size, samplePoints: samplePoints(in: size, count: 36), ranges: [NSRange(location: 0, length: min(1, length)), NSRange(location: length / 2, length: 3), NSRange(location: max(0, length - 2), length: 2)], context: ctx, visibleRect: CGRect(x: 0, y: size.height / 3, width: width, height: 40))
            audit.record("\(name) at width \(width)")
            if length > 0, layout.visibleLineCount(in: nil) > 0 {
                for idx in stride(from: 0, to: length, by: max(1, length / 50)) {
                    if let c = layout.caretRect(at: idx, onLineOf: idx) {
                        #expect(c.isFiniteRect)
                    }
                }
            }
        }
        #if !os(watchOS)
            let label = makeLaidOutTestLabel(text, size: CGSize(width: 300, height: 200), selectable: true)
            label.selectAll()
            if length > 0 {
                #expect(label.selectionRange == NSRange(location: 0, length: length), "\(name)")
            }
            var selAudit = LayoutAudit()
            for idx in Set([0, 1, length / 3, length / 2, length - 2, length - 1, length, length + 5]).sorted() where idx >= 0 {
                label.selectWordAtIndex(idx); selAudit.checkSelection(label); label.selectLineAtIndex(idx); selAudit.checkSelection(label)
            }
            selAudit.record(name)
            _ = label.selectedAttributedText()
            for samplePoint in samplePoints(in: label.bounds.size, count: 16) {
                if let i = label.characterIndexAtPoint(samplePoint) {
                    #expect(i >= 0 && i <= length)
                }
                _ = label.hitTarget(at: samplePoint); _ = label.highlightRegionForTap(at: samplePoint)
            }
            drawView(label, rect: label.bounds)
        #endif
    }

    @Test(arguments: HostileString.all)
    func `hostile strings lay out safely`(_ hostile: HostileString) {
        let text = testText(hostile.nsString as String, font: Self.font)
        #expect(text.length == hostile.units.count)
        withinBudget("hostile: \(hostile.name)", seconds: StressMode.pick(2, full: 20)) { audit(text, name: hostile.name) }
    }

    @Test func `attributes splitting clusters`() {
        withinBudget("attributes splitting clusters", seconds: 4) {
            for hostile in HostileString.all where hostile.units.count < 2000 {
                let text = NSMutableAttributedString(string: hostile.nsString as String)
                for i in 0 ..< text.length {
                    text.addAttributes([.font: PlatformFont.systemFont(ofSize: CGFloat(10 + i % 13)), .link: URL(string: "https://example.com/\(i % 3)")!], range: NSRange(location: i, length: 1))
                }
                audit(text, name: "\(hostile.name), split")
            }
        }
    }

    @Test func `regional indicator run cost matches core text`() {
        let count = StressMode.pick(100, full: 200)
        let layout = measureCoreTextVsLitext(label: "\(count * 3) regional indicators", text: testText(String(repeating: "\u{1F1EF}\u{1F1F5}\u{1F1FA}", count: count), font: Self.font), width: 37)
        #expect(layout.visibleLineCount(in: nil) > 0)
    }

    @Test func `odd link values`() throws {
        let values: [(String, Any)] = try [
            ("NSNumber", NSNumber(value: 42)), ("empty", ""), ("invalid URL", "ht tp://exa mple .com/%%%"), ("whitespace", "   "),
            ("NSNull", NSNull()), ("date", Date(timeIntervalSince1970: 0)), ("relative URL", #require(URL(string: "relative/path"))),
            ("file URL", URL(fileURLWithPath: "/tmp/x")), ("data", Data([0xFF, 0x00])), ("attributed string", NSAttributedString(string: "nested")),
        ]
        for (name, value) in values {
            let text = NSMutableAttributedString(attributedString: testText("Tap ", font: Self.font))
            text.append(NSAttributedString(string: "this odd link", attributes: [.font: Self.font, .link: value]))
            text.append(testText(" please", font: Self.font))
            audit(text, name: "link \(name)")
            let region = try #require(makeTestLayout(text, width: 300, height: 50, updateHighlights: true).highlightRegions.first { $0.kind == .link })
            #expect(region.stringRange == NSRange(location: 4, length: 13))
            _ = region.linkURL
            #if canImport(AppKit) && !targetEnvironment(macCatalyst)
                let window = makeTestWindow(size: CGSize(width: 300, height: 100))
                let label = TextLabelView(attributedText: text)
                label.frame = CGRect(x: 0, y: 0, width: 300, height: 100)
                hostInWindow(label, in: window); label.layoutSubtreeIfNeeded()
                let recorder = TapRecorderDelegate(); label.delegate = recorder
                let rect = try label.viewRect(fromLayoutRect: #require(label.layoutRuns(matching: .link).first).rect)
                let pt = CGPoint(x: rect.midX, y: rect.midY)
                try label.mouseDown(with: mouseEvent(.leftMouseDown, at: pt, in: label, window: window))
                try label.mouseUp(with: mouseEvent(.leftMouseUp, at: pt, in: label, window: window))
                #expect(recorder.tapCount == 1 && !label.isInteractionInProgress)
                var opened = [URL]()
                let coord = TextLabel.Coordinator(onTapLink: { opened.append($0) }, onSelectionChange: nil)
                recorder.tappedRegions.forEach { _ = $0.linkURL; coord.textLabelView(label, didTapHighlightRegion: $0, at: .zero) }
                #expect(opened.count == recorder.tappedRegions.compactMap(\.linkURL).count)
            #endif
        }
    }

    @Test func `attachment attribute on longer ranges`() {
        let att = TextLabel.Attachment(size: CGSize(width: 24, height: 18))
        #if !os(watchOS)
            att.view = PlatformView(frame: .zero)
        #endif
        let rdKey = kCTRunDelegateAttributeName as NSAttributedString.Key
        func mk(_ s: String, _ cfg: (NSMutableAttributedString) -> Void) -> NSAttributedString {
            let t = NSMutableAttributedString(attributedString: testText(s, font: Self.font)); cfg(t); return t
        }
        let twice = NSMutableAttributedString(attributedString: att.attributedString(attributes: [.font: Self.font]))
        twice.append(testText(" and ", font: Self.font)); twice.append(att.attributedString(attributes: [.font: Self.font]))
        let cases: [(String, NSAttributedString)] = [
            ("over 3 letters", mk("ab cde fg") { $0.addAttribute(.litextAttachment, value: att, range: NSRange(location: 3, length: 3)) }),
            ("att+delegate 3 letters", mk("ab cde fg") { $0.addAttributes([.litextAttachment: att, rdKey: att.runDelegate], range: NSRange(location: 3, length: 3)) }),
            ("whole string", mk("line one\nline two\n\u{FFFC}") { $0.addAttribute(.litextAttachment, value: att, range: NSRange(location: 0, length: $0.length)) }),
            ("delegate only", mk("x\u{FFFC}y") { $0.addAttribute(rdKey, value: att.runDelegate, range: NSRange(location: 0, length: 3)) }),
            ("string value", mk("x\u{FFFC}y") { $0.addAttribute(.litextAttachment, value: "not an attachment", range: NSRange(location: 1, length: 1)) }),
            ("twice", twice),
        ]
        for (name, text) in cases {
            audit(text, name: name)
            #if !os(watchOS)
                let label = makeLaidOutTestLabel(text, size: CGSize(width: 300, height: 100))
                #expect(label.attachmentViews.count <= 1)
                if let view = att.view, label.attachmentViews.contains(view) {
                    #expect(view.frame.isFiniteRect && view.superview === label)
                }
                label.attributedText = NSAttributedString(string: "plain"); performLayoutPass(label)
                #expect(label.attachmentViews.isEmpty)
            #endif
        }
    }
}
