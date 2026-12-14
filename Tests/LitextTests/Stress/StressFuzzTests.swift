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

extension NSAttributedString.Key { static let stressCoverage = NSAttributedString.Key("LitextStressCoverage") }

struct FuzzCase: CustomStringConvertible {
    enum Link { case url, string, invalidString, number }
    enum Paragraph { case left, center, right, justified, rightToLeft, indented(CGFloat, CGFloat), spaced(CGFloat, CGFloat), heights(CGFloat, CGFloat) }
    struct Segment {
        var units: [UInt16]; var fontSize: CGFloat; var bold: Bool; var colorIndex: Int?
        var link: Link?; var linkGroup: Int; var attachment: CGSize?; var paragraph: Paragraph?; var kern: CGFloat?; var baselineOffset: CGFloat?
    }

    var seed: UInt64; var segments: [Segment]; var widths: [CGFloat]; var height: CGFloat; var ranges: [NSRange]; var points: [CGPoint]

    var description: String {
        (["seed \(seed), widths \(widths), height \(height)"] + segments.enumerated().map { i, s in
            let text = escapedDescription(NSString(characters: s.units, length: s.units.count), limit: 120)
            let attrs: [String?] = ["size \(s.fontSize)", s.bold ? "bold" : nil, s.colorIndex.map { "color \($0)" }, s.link.map { "link \($0) #\(s.linkGroup)" }, s.attachment.map { "attachment \($0)" }, s.paragraph.map { "paragraph \($0)" }, s.kern.map { "kern \($0)" }, s.baselineOffset.map { "baseline \($0)" }]
            return "  [\(i)] \"\(text)\" \(attrs.compactMap(\.self).joined(separator: ", "))"
        } + ["  ranges \(ranges)"]).joined(separator: "\n")
    }

    static let pieces: [[UInt16]] = [
        "Hello", "world", "Litext", " ", "  ", "\t", "\n", "\r\n", "\u{2028}", "\u{2029}",
        "Ελληνικά", "кириллица", "中文字符", "日本語のテキスト", "한국어", "ไทยภาษา", "हिन्दी",
        "שלום", "مرحبا بالعالم", "\u{202E}", "\u{202C}", "\u{2067}", "\u{2069}", "\u{200F}", "\u{200E}",
        "👨‍👩‍👧‍👦", "🇯🇵", "🏳️‍🌈", "e\u{0301}", "\u{0301}\u{0302}", "\u{200D}", "\u{FE0F}", "\u{00AD}",
        "\u{FFFC}", "\u{0000}", "-", "—", "https://example.com/path?q=1", "supercalifragilistic",
        "0123456789", ".", ",", "!", "(", ")", "\"", "'",
    ].map { Array($0.utf16) } + [[0xD800], [0xDC00], [0xFFFF]]

    @MainActor
    static func generate(seed: UInt64) -> FuzzCase {
        var r = SeededGenerator(seed: seed)
        let segments = (0 ..< Int.random(in: 0 ... 24, using: &r)).map { _ -> Segment in
            let units = (0 ..< Int.random(in: 1 ... 6, using: &r)).flatMap { _ in pieces.randomElement(using: &r)! }
            let roll = Int.random(in: 0 ..< 100, using: &r)
            return Segment(
                units: units, fontSize: [0.5, 8, 12, 15, 17, 24, 48, 120].randomElement(using: &r)!, bold: .random(using: &r),
                colorIndex: roll < 50 ? .random(in: 0 ..< 4, using: &r) : nil,
                link: roll < 25 ? [.url, .string, .invalidString, .number].randomElement(using: &r)! : nil,
                linkGroup: .random(in: 0 ..< 3, using: &r),
                attachment: (30 ..< 40).contains(roll) ? CGSize(width: [0, 1, 20, 300, 5000].randomElement(using: &r)!, height: [0, 1, 20, 300].randomElement(using: &r)!) : nil,
                paragraph: (40 ..< 60).contains(roll) ? randomParagraph(&r) : nil,
                kern: roll % 7 == 0 ? .random(in: -20 ... 20, using: &r) : nil,
                baselineOffset: roll % 11 == 0 ? .random(in: -50 ... 50, using: &r) : nil,
            )
        }
        let widthChoices: [CGFloat] = [0.5, 1, 7, 33, 100, 200, 320, 375, 1000, 100_000]
        let widths = (0 ..< 2).map { _ in Bool.random(using: &r) ? widthChoices.randomElement(using: &r)! : CGFloat.random(in: 1 ... 800, using: &r) }
        var fuzzCase = FuzzCase(seed: seed, segments: segments, widths: widths, height: [0, 10, 100, 500, 5000].randomElement(using: &r)!, ranges: [], points: [])
        let len = fuzzCase.build().length
        fuzzCase.ranges = [
            NSRange(location: NSNotFound, length: 0), NSRange(location: NSNotFound, length: 5), NSRange(location: -3, length: 10),
            NSRange(location: 0, length: Int.max), NSRange(location: Int.max - 1, length: 1), NSRange(location: len, length: 1),
            NSRange(location: len + 10, length: 3), NSRange(location: 0, length: 0), NSRange(location: 0, length: len),
        ] + (0 ..< 6).map { _ in NSRange(location: .random(in: -2 ... max(0, len + 2), using: &r), length: .random(in: -1 ... max(0, len + 3), using: &r)) }
        fuzzCase.points = (0 ..< 12).map { _ in CGPoint(x: .random(in: -50 ... 900, using: &r), y: .random(in: -50 ... 900, using: &r)) }
            + [CGPoint(x: CGFloat.nan, y: 10), CGPoint(x: 10, y: CGFloat.nan), CGPoint(x: CGFloat.infinity, y: -CGFloat.infinity), CGPoint(x: -1e12, y: 1e12)]
        return fuzzCase
    }

    private static func randomParagraph(_ r: inout SeededGenerator) -> Paragraph {
        switch Int.random(in: 0 ..< 8, using: &r) {
        case 0: .left
        case 1: .center
        case 2: .right
        case 3: .justified
        case 4: .rightToLeft
        case 5: .indented(.random(in: -200 ... 400, using: &r), .random(in: -400 ... 400, using: &r))
        case 6: .spaced(.random(in: 0 ... 100, using: &r), .random(in: 0 ... 100, using: &r))
        default: .heights(.random(in: 0 ... 80, using: &r), .random(in: 0 ... 80, using: &r))
        }
    }

    @MainActor
    func build() -> NSAttributedString {
        let colors: [PlatformColor] = [.red, .blue, .green, .gray]
        let result = NSMutableAttributedString()
        for s in segments {
            var attrs: [NSAttributedString.Key: Any] = [.font: s.bold ? PlatformFont.boldSystemFont(ofSize: s.fontSize) : PlatformFont.systemFont(ofSize: s.fontSize)]
            if let c = s.colorIndex {
                attrs[.foregroundColor] = colors[c]
            }
            switch s.link {
            case .url: attrs[.link] = URL(string: "https://example.com/\(s.linkGroup)")!
            case .string: attrs[.link] = "https://example.org/\(s.linkGroup)"
            case .invalidString: attrs[.link] = "not a url \(s.linkGroup) %%"
            case .number: attrs[.link] = NSNumber(value: s.linkGroup)
            case nil: break
            }
            if let p = s.paragraph {
                let style = NSMutableParagraphStyle()
                switch p {
                case .left: style.alignment = .left
                case .center: style.alignment = .center
                case .right: style.alignment = .right
                case .justified: style.alignment = .justified
                case .rightToLeft: style.baseWritingDirection = .rightToLeft
                case let .indented(h, t): style.headIndent = h; style.firstLineHeadIndent = h / 2; style.tailIndent = t
                case let .spaced(l, sp): style.lineSpacing = l; style.paragraphSpacing = sp; style.paragraphSpacingBefore = sp / 2
                case let .heights(mn, mx): style.minimumLineHeight = mn; style.maximumLineHeight = mx
                }
                attrs[.paragraphStyle] = style
            }
            if let k = s.kern {
                attrs[.kern] = k
            }
            if let b = s.baselineOffset {
                attrs[.baselineOffset] = b
            }
            if let size = s.attachment {
                result.append(TextLabel.Attachment(size: size).attributedString(attributes: attrs))
            }
            result.append(NSAttributedString(string: NSString(characters: s.units, length: s.units.count) as String, attributes: attrs))
        }
        if result.length > 0 {
            result.addAttribute(.stressCoverage, value: true, range: NSRange(location: 0, length: result.length))
        }
        return result
    }

    @MainActor
    func problems() -> [String] {
        let text = build(), length = text.length, layout = TextLabel.Layout(attributedString: text), ctx = makeBitmapContext(width: 16, height: 16)
        var audit = LayoutAudit()
        for width in widths {
            let fit = layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            audit.check(fit.isCleanFinite, "sizeThatFits at width \(width) = \(fit)")
            audit.audit(layout, containerSize: CGSize(width: width, height: height), samplePoints: points, ranges: ranges, context: ctx, visibleRect: CGRect(x: 0, y: 20, width: width, height: 50), drawsEverything: width == widths[0])
            if length > 0 {
                audit.checkLinesCoverString(layout, key: .stressCoverage)
            }
        }
        #if !os(watchOS)
            let label = makeLaidOutTestLabel(text, size: CGSize(width: widths[0], height: max(height, 1)), selectable: true)
            for range in ranges {
                label.selectionRange = range; audit.checkSelection(label); _ = label.selectedAttributedText()
                points.prefix(2).forEach { _ = label.selectionContains($0) }
            }
            for (i, point) in points.enumerated() {
                guard let idx = label.characterIndexAtPoint(point) else { continue }
                audit.check(idx >= 0 && idx <= length, "characterIndexAtPoint(\(point)) = \(idx)")
                if i % 3 == 0 {
                    label.selectWordAtIndex(idx); audit.checkSelection(label); label.selectLineAtIndex(idx); audit.checkSelection(label)
                }
            }
            points.forEach { _ = label.hitTarget(at: $0) }
            label.frame = CGRect(x: 0, y: 0, width: widths[1], height: max(height, 1))
            performLayoutPass(label); audit.checkSelection(label); label.clearSelection()
            audit.check(label.selectionLayer == nil, "selection layer left after clearSelection()")
        #endif
        return audit.problems
    }

    @MainActor
    func shrunk(while stillFails: (FuzzCase) -> Bool) -> FuzzCase {
        var current = self
        func shrinkArray(_ kp: WritableKeyPath<FuzzCase, [some Any]>) -> Bool {
            var changed = false, i = 0
            while i < current[keyPath: kp].count {
                var c = current; c[keyPath: kp].remove(at: i)
                if stillFails(c) {
                    current = c; changed = true
                } else {
                    i += 1
                }
            }
            return changed
        }
        let drops: [(inout Segment) -> Void] = [{ $0.link = nil }, { $0.attachment = nil }, { $0.paragraph = nil }, { $0.kern = nil }, { $0.baselineOffset = nil }, { $0.colorIndex = nil }, { $0.bold = false }]
        var improved = true
        while improved {
            improved = shrinkArray(\.segments)
            for i in current.segments.indices {
                while current.segments[i].units.count > 1 {
                    var c = current; c.segments[i].units.removeLast((c.segments[i].units.count + 1) / 2)
                    guard stillFails(c) else { break }
                    current = c; improved = true
                }
                for drop in drops {
                    var c = current; drop(&c.segments[i])
                    if c.description != current.description, stillFails(c) {
                        current = c; improved = true
                    }
                }
            }
            improved = shrinkArray(\.ranges) || improved
        }
        return current
    }
}

@MainActor
@Suite("Stress: fuzz", .tags(.stress), StressMode.enabled)
struct StressFuzzTests {
    @Test func `random attributed strings`() {
        let iterations = StressMode.fuzzIterations, base = StressMode.fuzzSeed
        var failures = 0
        withinBudget("fuzz, \(iterations) iterations", seconds: Double(iterations) * 0.04) {
            for i in 0 ..< iterations {
                let seed = base &+ UInt64(i), fuzzCase = FuzzCase.generate(seed: seed), start = ContinuousClock().now
                var problems = autoreleasepool { fuzzCase.problems() }
                let elapsed = seconds(of: ContinuousClock().now - start)
                if elapsed > 2 {
                    problems.append("one iteration took \(elapsed) s")
                }
                guard !problems.isEmpty else { continue }
                failures += 1
                let minimal = fuzzCase.shrunk { c in autoreleasepool { !c.problems().isEmpty } }
                Issue.record("Fuzz failure with seed \(seed) (reproduce with LITEXT_FUZZ_SEED=\(seed) LITEXT_FUZZ_ITERATIONS=1).\nProblems: \(minimal.problems().prefix(5).joined(separator: "; "))\nMinimal input:\n\(minimal)")
                if failures >= 5 {
                    break
                }
            }
        }
    }

    @Test func `shrinker finds A minimal input and seeds reproduce`() throws {
        let seed = try #require((0 ..< 500).map { StressMode.fuzzSeed &+ UInt64($0) }.first { FuzzCase.generate(seed: $0).segments.count { $0.link != nil } >= 2 })
        let minimal = FuzzCase.generate(seed: seed).shrunk { $0.segments.contains { $0.link != nil } }
        #expect(minimal.segments.count == 1 && minimal.segments.first?.units.count == 1 && minimal.segments.first?.attachment == nil && minimal.ranges.isEmpty)

        for s: UInt64 in [0, 1, 42, StressMode.fuzzSeed] {
            let a = FuzzCase.generate(seed: s), b = FuzzCase.generate(seed: s)
            #expect(a.description == b.description && (a.build().isEqual(to: b.build()) || a.build().string == b.build().string))
        }
    }
}
