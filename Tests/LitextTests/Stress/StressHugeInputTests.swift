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

struct HugeInput: CustomTestStringConvertible, Sendable {
    let name: String
    let make: @MainActor @Sendable (_ full: Bool) -> NSAttributedString
    let typesetBudget: (standard: Double, full: Double)
    let queryBudget: (standard: Double, full: Double)
    var testDescription: String {
        name
    }

    static let all: [HugeInput] = [
        HugeInput(name: "100k lines", make: { testText((0 ..< ($0 ? 100_000 : 20000)).map { "Line \($0) of the document" }.joined(separator: "\n"), size: 14) }, typesetBudget: (2, 5), queryBudget: (3, 15)),
        HugeInput(name: "1 MB paragraph", make: { full in
            let target = full ? 1_000_000 : 50000, words = ["lorem", "ipsum", "dolor", "sit", "amet,", "consectetur", "adipiscing", "elit"]
            var s = "", i = 0; s.reserveCapacity(target + 16)
            while s.utf16.count < target {
                s += words[i % words.count] + " "; i += 1
            }
            return testText(s, size: 14)
        }, typesetBudget: (3, 600), queryBudget: (2, 5)),
        HugeInput(name: "50k-character token", make: { testText(String(repeating: "x", count: $0 ? 50000 : 10000), size: 14) }, typesetBudget: (2, 3), queryBudget: (2, 3)),
        HugeInput(name: "10k links", make: { full in
            let font = PlatformFont.systemFont(ofSize: 14), result = NSMutableAttributedString()
            for i in 0 ..< (full ? 10000 : 2000) {
                result.append(NSAttributedString(string: "see ", attributes: [.font: font]))
                result.append(NSAttributedString(string: "link \(i)", attributes: [.font: font, .link: URL(string: "https://example.com/\(i)")!]))
                result.append(NSAttributedString(string: i % 7 == 0 ? "\n" : " ", attributes: [.font: font]))
            }
            return result
        }, typesetBudget: (2, 4), queryBudget: (2, 4)),
        HugeInput(name: "2k attachments", make: { full in
            let font = PlatformFont.systemFont(ofSize: 14), result = NSMutableAttributedString()
            for i in 0 ..< (full ? 2000 : 500) {
                let a = TextLabel.Attachment(size: CGSize(width: CGFloat(8 + i % 20), height: CGFloat(8 + i % 30)))
                #if !os(watchOS)
                    if i % 10 == 0 {
                        a.view = PlatformView(frame: .zero)
                    }
                #endif
                result.append(a.attributedString(attributes: [.font: font]))
                result.append(NSAttributedString(string: " a ", attributes: [.font: font]))
            }
            return result
        }, typesetBudget: (2, 4), queryBudget: (2, 4)),
        HugeInput(name: "per-character attributes", make: { mixedAttributeString(length: $0 ? 50000 : 10000, link: nil) }, typesetBudget: (2, 4), queryBudget: (2, 4)),
        HugeInput(name: "per-character attributes inside one link", make: { mixedAttributeString(length: $0 ? 50000 : 10000, link: URL(string: "https://example.com")!) }, typesetBudget: (2, 4), queryBudget: (2, 4)),
    ]

    @MainActor
    static func mixedAttributeString(length: Int, link: URL?) -> NSAttributedString {
        let alphabet = Array("abcdefghij klmnopqrstuvwxyz ABCDEFGHIJ 0123456789")
        let colors: [PlatformColor] = [.red, .green, .blue, .orange, .purple, .brown, .gray]
        let result = NSMutableAttributedString()
        result.beginEditing()
        for i in 0 ..< length {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: i % 2 == 0 ? PlatformFont.systemFont(ofSize: CGFloat(10 + i % 9)) : PlatformFont.boldSystemFont(ofSize: CGFloat(10 + i % 11)),
                .foregroundColor: colors[i % colors.count],
            ]
            if let link {
                attrs[.link] = link
            }
            result.append(NSAttributedString(string: String(alphabet[i % alphabet.count]), attributes: attrs))
        }
        result.endEditing()
        return result
    }
}

@MainActor
@Suite("Stress: huge inputs", .tags(.stress), StressMode.enabled, .serialized)
struct StressHugeInputTests {
    @Test(arguments: HugeInput.all)
    func `huge input stays bounded`(_ input: HugeInput) {
        let full = StressMode.isFull, name = input.name, width: CGFloat = 320
        let tBudget = full ? input.typesetBudget.full : input.typesetBudget.standard
        let qBudget = full ? input.queryBudget.full : input.queryBudget.standard
        let string = input.make(full), length = string.length

        let layout = withinBudget("\(name): init", seconds: tBudget) { TextLabel.Layout(attributedString: string) }
        let fit = withinBudget("\(name): sizeThatFits", seconds: tBudget) { layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)) }
        #expect(fit.isFiniteSize && fit.height > 0)

        let containerSize = CGSize(width: width, height: fit.height)
        withinBudget("\(name): lay out", seconds: tBudget) { layout.containerSize = containerSize }
        withinBudget("\(name): highlight regions", seconds: qBudget) { layout.updateHighlightRegions() }
        #expect(!layout.rects(for: NSRange(location: length - 1, length: 1)).isEmpty)

        let ctx = makeBitmapContext(width: Int(width), height: 400)
        withinBudget("\(name): draw visible rects", seconds: qBudget) {
            [0.0, 0.5, 0.97].forEach { layout.draw(in: ctx, visibleRect: CGRect(x: 0, y: fit.height * $0, width: width, height: 400)) }
        }
        let rects = withinBudget("\(name): rects(for: full range)", seconds: qBudget) { layout.rects(for: NSRange(location: 0, length: length)) }
        #expect(!rects.isEmpty && rects.allSatisfy(\.isFiniteRect))

        let points = samplePoints(in: containerSize, count: 64)
        withinBudget("\(name): index lookups at \(points.count) points", seconds: qBudget) {
            for p in points {
                #expect([layout.textIndex(at: p), layout.nearestTextIndex(at: p), layout.characterIndex(at: p)].compactMap(\.self).allSatisfy { $0 >= 0 && $0 <= length })
            }
        }
        #expect((!input.name.contains("link") || !layout.highlightRegions.isEmpty) && layout.highlightRegions.allSatisfy { NSMaxRange($0.stringRange) <= length })

        #if !os(watchOS)
            let label = TextLabelView(attributedText: string)
            label.isSelectable = true
            withinBudget("\(name): view layout", seconds: tBudget) { label.frame = CGRect(origin: .zero, size: containerSize); performLayoutPass(label) }
            withinBudget("\(name): select all", seconds: qBudget) { label.selectAll() }
            #expect(label.selectionRange == NSRange(location: 0, length: length))
            withinBudget("\(name): select word and line", seconds: qBudget) {
                [0.0, 0.5, 0.99].forEach { let idx = min(length - 1, Int(Double(length) * $0)); label.selectWordAtIndex(idx); label.selectLineAtIndex(idx) }
            }
            label.clearSelection()
            #expect(label.selectionLayer == nil)
            if let region = label.highlightRegions.first(where: { $0.kind == .link }) {
                withinBudget("\(name): press a link", seconds: qBudget) { label.addActiveHighlightRegion(region) }
                label.deactivateHighlightRegion()
            }
        #endif
    }

    @Test func `long paragraph cost matches core text`() {
        let length = StressMode.pick(30000, full: 120_000)
        var s = ""; while s.utf16.count < length {
            s += "lorem ipsum dolor sit amet "
        }
        measureCoreTextVsLitext(label: "\(length)-character paragraph", text: testText(s, size: 14), width: 320, checkHeight: true)
    }

    @Test func `highlight extraction scales linearly`() throws {
        let base = StressMode.pick(5000, full: 20000), url = try #require(URL(string: "https://example.com"))
        checkLinearScaling("highlight extraction", sizes: [base, base * 2, base * 4]) { length in
            let layout = makeTestLayout(HugeInput.mixedAttributeString(length: length, link: url), width: 320, height: 100, updateHighlights: true)
            #expect(layout.highlightRegions.count == 1 && layout.highlightRegions.first?.stringRange == NSRange(location: 0, length: length))
        }
    }

    @Test func `text taller than A million points is laid out in full`() throws {
        let count = 3000, text = NSMutableAttributedString(attributedString: testText((0 ..< count).map { "L\($0)" }.joined(separator: "\n"), size: 400))
        try text.addAttribute(.link, value: #require(URL(string: "https://example.com/last")), range: NSRange(location: text.length - 2, length: 2))
        let layout = withinBudget("layout taller than 1e6 points", seconds: 1) {
            let l = TextLabel.Layout(attributedString: text)
            l.containerSize = CGSize(width: 2000, height: l.sizeThatFits(CGSize(width: 2000, height: CGFloat.greatestFiniteMagnitude)).height)
            l.updateHighlightRegions()
            return l
        }
        #expect(layout.containerSize.height > 1_000_000 && layout.visibleLineCount(in: nil) == count && !layout.rects(for: NSRange(location: text.length - 1, length: 1)).isEmpty && layout.highlightRegions.count == 1)
    }

    @Test func `line count scales linearly`() {
        let base = StressMode.pick(5000, full: 12000)
        checkLinearScaling("layout of lines", sizes: [base, base * 2, base * 4]) { count in
            let s = testText((0 ..< count).map { "Line \($0)" }.joined(separator: "\n"), size: 14)
            let l = TextLabel.Layout(attributedString: s)
            l.containerSize = CGSize(width: 320, height: l.sizeThatFits(CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)).height)
            _ = l.rects(for: NSRange(location: 0, length: s.length))
            #expect(l.visibleLineCount(in: nil) == count)
        }
    }
}
