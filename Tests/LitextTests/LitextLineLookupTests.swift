//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreText
@testable import Litext
import Testing

@MainActor
@Suite("Line lookup")
struct LitextLineLookupTests {
    private static func referenceNearestLineIndex(_ layout: TextLabel.Layout, _ y: CGFloat) -> Int? {
        let lines = layout.layoutLines
        guard let first = lines.first, let last = lines.last else { return nil }
        return y > first.baselineOrigin.y ? 0 : (y < last.baselineOrigin.y ? lines.count - 1 : layout.linearNearestLineIndex(toLayoutY: y))
    }

    @discardableResult
    private static func expectBisectionMatchesScan(_ layout: TextLabel.Layout, probes: [CGFloat], context: String, sourceLocation: SourceLocation = #_sourceLocation) -> Int {
        var mismatches = 0
        func check<T: Equatable>(_ a: T, _ b: T, _ label: @autoclosure () -> String) {
            guard a != b else { return }
            mismatches += 1
            Issue.record("\(label()): \(a), scan \(b) — \(context)", sourceLocation: sourceLocation)
        }
        for y in probes {
            check(layout.lineIndex(containingLayoutY: y), layout.linearLineIndex(containingLayoutY: y), "line containing \(y)")
            check(layout.nearestLineIndex(toLayoutY: y), referenceNearestLineIndex(layout, y), "line nearest \(y)")
        }
        let rectProbes = Array(probes.prefix(24))
        for top in rectProbes {
            for bottom in rectProbes {
                let r = CGRect(x: 0, y: bottom, width: 10, height: top - bottom)
                check(layout.lineIndices(intersectingLayoutRect: r), layout.linearLineIndices(intersectingLayoutRect: r), "lines in \(r)")
            }
        }
        return mismatches
    }

    private static func probes(for layout: TextLabel.Layout, random: inout SeededGenerator) -> [CGFloat] {
        var edges = [CGFloat](), low = CGFloat.greatestFiniteMagnitude, high = -CGFloat.greatestFiniteMagnitude
        for i in 0 ..< layout.layoutLines.count {
            let box = layout.lineBox(at: i), base = layout.layoutLines[i].baselineOrigin.y
            for v in [box.minY, box.midY, box.maxY, base] where v.isFinite {
                edges += [v, v.nextUp, v.nextDown, v + 0.25, v - 0.25]; low = min(low, v); high = max(high, v)
            }
        }
        if low <= high {
            (0 ..< 60).forEach { _ in edges.append(.random(in: (low - 50) ... (high + 50), using: &random)) }
        }
        edges.shuffle(using: &random)
        return [.nan, .infinity, -.infinity, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, 0] + edges.prefix(400)
    }

    private static let words = ["word", "a", "longerword", "  ", "\t", "mixed", "中文", "😀", "x"]

    private static func makeRandomLayout(random: inout SeededGenerator) -> (TextLabel.Layout, String) {
        let text = NSMutableAttributedString(), count = Int.random(in: 0 ... 40, using: &random)
        var summary = [String]()
        for p in 0 ..< count {
            let fontSize: CGFloat = [1, 6, 12, 17, 30, 60].randomElement(using: &random)!, style = NSMutableParagraphStyle()
            style.lineSpacing = [0, 0, 3, 20].randomElement(using: &random)!
            style.paragraphSpacing = [0, 0, 8].randomElement(using: &random)!
            style.paragraphSpacingBefore = [0, 0, 5].randomElement(using: &random)!
            style.minimumLineHeight = [0, 0, 40].randomElement(using: &random)!
            style.maximumLineHeight = [0, 0, 2, 5, 14].randomElement(using: &random)!
            style.lineHeightMultiple = [0, 0, 0.1, 0.5, 2].randomElement(using: &random)!
            let attrs: [NSAttributedString.Key: Any] = [.font: PlatformFont.systemFont(ofSize: fontSize), .paragraphStyle: style]
            text.append(NSAttributedString(string: (0 ..< Int.random(in: 0 ... 25, using: &random)).map { _ in words.randomElement(using: &random)! + " " }.joined(), attributes: attrs))
            if Bool.random(using: &random), Int.random(in: 0 ... 3, using: &random) == 0 {
                let att = TextLabel.Attachment(size: CGSize(width: .random(in: 1 ... 80, using: &random), height: [0.5, 10, 40, 120].randomElement(using: &random)!))
                att.descent = [nil, 0, 5, 500].randomElement(using: &random)!
                text.append(att.attributedString(attributes: attrs))
            }
            if p < count - 1 {
                text.append(NSAttributedString(string: "\n", attributes: attrs))
            }
            summary.append("\(fontSize)pt/max\(style.maximumLineHeight)")
        }
        let layout = TextLabel.Layout(attributedString: text), w: CGFloat = [0, 40, 120, 320].randomElement(using: &random)!
        let m = layout.sizeThatFits(CGSize(width: w, height: 0))
        let h: CGFloat = [m.height, m.height / 2, 0, 1e7, 1e9].randomElement(using: &random)!
        layout.containerSize = CGSize(width: w, height: h)
        return (layout, "width \(w), height \(h), paragraphs \(summary)")
    }

    @Test func `bisection matches the scan on random layouts`() {
        let iterations = StressMode.environment["LITEXT_FUZZ_ITERATIONS"].flatMap(Int.init) ?? (StressMode.isEnabled ? StressMode.fuzzIterations : 80)
        var ordered = 0, unordered = 0, mismatches = 0
        for i in 0 ..< iterations {
            let seed = StressMode.fuzzSeed &+ UInt64(i); var random = SeededGenerator(seed: seed)
            let (layout, desc) = Self.makeRandomLayout(random: &random)
            if layout.lineBoxesAreOrdered {
                ordered += 1
            } else {
                unordered += 1
            }
            mismatches += Self.expectBisectionMatchesScan(layout, probes: Self.probes(for: layout, random: &random), context: "seed \(seed): \(desc)")
            if mismatches > 20 {
                break
            }
        }
        print("[line lookup] fuzz: \(ordered) ordered layouts, \(unordered) out of order")
        #expect(ordered > iterations / 4 && (unordered > 0 || iterations < 50))
    }

    private static func paragraphs(_ fontSizes: [CGFloat], maximumLineHeight: CGFloat = 0, lineHeightMultiple: CGFloat = 0, text: String = "Line") -> NSAttributedString {
        let style = NSMutableParagraphStyle(); style.maximumLineHeight = maximumLineHeight; style.lineHeightMultiple = lineHeightMultiple
        let result = NSMutableAttributedString()
        fontSizes.enumerated().forEach { result.append(testText($0.offset == fontSizes.count - 1 ? text : text + "\n", size: $0.element, style: style)) }
        return result
    }

    private static func fitLayout(_ text: NSAttributedString, width: CGFloat = 300, height: CGFloat? = nil) -> TextLabel.Layout {
        let layout = TextLabel.Layout(attributedString: text)
        layout.containerSize = CGSize(width: width, height: height ?? layout.sizeThatFits(CGSize(width: width, height: 0)).height)
        return layout
    }

    @Test(arguments: [
        ("uniform", [CGFloat](repeating: 16, count: 50), CGFloat(0), CGFloat(0)),
        ("tiny fonts", [CGFloat](repeating: 0.5, count: 50), 0, 0),
        ("squeezed uniform", [CGFloat](repeating: 30, count: 50), 3, 0),
        ("tight multiple", [CGFloat](repeating: 20, count: 50), 0, 0.3),
        ("growing", (1 ... 40).map { CGFloat($0) }, 0, 0),
        ("shrinking", (1 ... 40).reversed().map { CGFloat($0) }, 0, 0),
    ])
    func `bisection matches the scan on hostile ordered layouts`(name: String, sizes: [CGFloat], maximumLineHeight: CGFloat, lineHeightMultiple: CGFloat) {
        let text = Self.paragraphs(sizes, maximumLineHeight: maximumLineHeight, lineHeightMultiple: lineHeightMultiple)
        for height in [nil, 0, 1e7, 1e8, 1e9] as [CGFloat?] {
            let layout = Self.fitLayout(text, height: height); var random = SeededGenerator(seed: 7)
            Self.expectBisectionMatchesScan(layout, probes: Self.probes(for: layout, random: &random), context: "\(name), height \(String(describing: height)), ordered \(layout.lineBoxesAreOrdered)")
        }
    }

    @Test func `squeezed, empty, blank, and long documents match scan and hit testing`() throws {
        let squeezed = Self.fitLayout(Self.paragraphs([6, 60, 6, 60, 6], lineHeightMultiple: 0.1))
        #expect(!squeezed.lineBoxesAreOrdered)
        var r1 = SeededGenerator(seed: 1)
        Self.expectBisectionMatchesScan(squeezed, probes: Self.probes(for: squeezed, random: &r1), context: "squeezed")

        let empty = Self.fitLayout(NSAttributedString())
        #expect(empty.lineIndex(containingLayoutY: 0) == nil && empty.nearestLineIndex(toLayoutY: 0) == nil && empty.lineIndices(intersectingLayoutRect: CGRect(x: 0, y: -100, width: 10, height: 200)).isEmpty)
        let blank = Self.fitLayout(testText(String(repeating: "\n", count: 30), size: 14)); var r3 = SeededGenerator(seed: 3)
        Self.expectBisectionMatchesScan(blank, probes: Self.probes(for: blank, random: &r3), context: "blank lines")

        let long = Self.fitLayout(Self.paragraphs([CGFloat](repeating: 14, count: 400), text: "Some words on a line"))
        #expect(long.lineBoxesAreOrdered)
        let lines = long.layoutLines
        for i in stride(from: 0, to: lines.count, by: 37) {
            let line = lines[i], pt = CGPoint(x: 20, y: line.rect.midY)
            #expect(try long.lineIndex(containingLayoutY: pt.y) == i && NSLocationInRange(#require(long.nearestTextIndex(at: pt)), line.stringRange) && NSLocationInRange(#require(long.characterIndex(at: pt)), line.stringRange))
        }
        #expect(try long.textIndex(at: CGPoint(x: 5, y: #require(lines.last).rect.minY - 50)) == long.attributedString.length)
    }

    private static let longDocument = fitLayout(paragraphs([CGFloat](repeating: 12, count: 10000)))
    private static let shortDocument = fitLayout(paragraphs([CGFloat](repeating: 12, count: 100)))

    private static func fastest(trials: Int = 5, repetitions: Int, _ body: () -> Void) -> Double {
        (0 ..< trials).map { _ in let s = ContinuousClock().now; (0 ..< repetitions).forEach { _ in body() }; return seconds(of: ContinuousClock().now - s) }.min()! / Double(repetitions)
    }

    private static func timePerLookup(_ layout: TextLabel.Layout, repetitions: Int, _ lookup: (CGFloat) -> Int?) -> Double {
        let lines = layout.layoutLines, ys = (0 ..< 50).map { lines[lines.count - 1 - $0 * max(lines.count / 500, 1)].rect.midY }
        var sink = 0
        let time = fastest(repetitions: repetitions) { ys.forEach { sink &+= lookup($0) ?? 0 } }
        #expect(sink != -1)
        return time / Double(ys.count)
    }

    @Test func `bisection is logarithmic and beats scan for lookups, hit testing, and culling`() {
        let small = Self.shortDocument, large = Self.longDocument
        #expect(small.lineBoxesAreOrdered && large.lineBoxesAreOrdered)
        let bSmall = Self.timePerLookup(small, repetitions: 200) { small.lineIndex(containingLayoutY: $0) }
        let bLarge = Self.timePerLookup(large, repetitions: 200) { large.lineIndex(containingLayoutY: $0) }
        let sSmall = Self.timePerLookup(small, repetitions: 40) { small.linearLineIndex(containingLayoutY: $0) }
        let sLarge = Self.timePerLookup(large, repetitions: 1) { large.linearLineIndex(containingLayoutY: $0) }
        print("[line lookup] 100: bisect \(bSmall) scan \(sSmall); 10k: bisect \(bLarge) scan \(sLarge)")
        #expect(sLarge / sSmall > 20 && bLarge / bSmall < 6 && sLarge / bLarge > 30)

        let nSmall = Self.timePerLookup(small, repetitions: 40) { small.nearestTextIndex(at: CGPoint(x: 20, y: $0)) }
        let nLarge = Self.timePerLookup(large, repetitions: 40) { large.nearestTextIndex(at: CGPoint(x: 20, y: $0)) }
        print("[line lookup] nearestTextIndex 100: \(nSmall), 10k: \(nLarge)")
        #expect(nLarge / nSmall < 4)

        let bottom = CGRect(x: 0, y: large.containerSize.height - 900, width: 300, height: 900), layoutBottom = large.layoutRect(fromViewRect: bottom)
        #expect(large.lineIndices(intersectingLayoutRect: layoutBottom) == large.linearLineIndices(intersectingLayoutRect: layoutBottom))
        let culled = Self.fastest(repetitions: 500) { _ = large.lineIndices(intersectingLayoutRect: layoutBottom) }
        let scanned = Self.fastest(repetitions: 5) { _ = large.linearLineIndices(intersectingLayoutRect: layoutBottom) }
        print("[line lookup] culling 10k: bisect \(culled), scan \(scanned)")
        #expect(scanned / culled > 30 && large.visibleLineCount(in: bottom) < 100)
    }
}
