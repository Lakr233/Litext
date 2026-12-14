//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreGraphics
import CoreText
import Foundation
@testable import Litext
import Testing

extension Tag { @Tag static var stress: Self }

enum StressMode {
    static let environment = ProcessInfo.processInfo.environment
    static let isEnabled: Bool = environment["LITEXT_STRESS"].map { !$0.isEmpty && $0 != "0" } ?? false
    static let isFull: Bool = environment["LITEXT_STRESS"] == "full"
    static var enabled: ConditionTrait {
        .enabled(if: isEnabled, "Set LITEXT_STRESS=1 (quick) or LITEXT_STRESS=full to run the stress tests")
    }

    static func pick<T>(_ standard: T, full: T) -> T {
        isFull ? full : standard
    }

    static let fuzzIterations: Int = environment["LITEXT_FUZZ_ITERATIONS"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil } ?? pick(2000, full: 20000)
    static let fuzzSeed: UInt64 = environment["LITEXT_FUZZ_SEED"].flatMap(UInt64.init) ?? 0x5EED_1A7E
}

@MainActor
@discardableResult
func withinBudget<T>(_ label: String, seconds budget: Double, sourceLocation: SourceLocation = #_sourceLocation, _ body: () throws -> T) rethrows -> T {
    let start = ContinuousClock().now
    let result = try body()
    let elapsed = seconds(of: ContinuousClock().now - start)
    print("[stress] \(label): \(String(format: "%.3f", elapsed)) s (budget \(budget) s)")
    #expect(elapsed <= budget, "\(label) took \(elapsed) s, over its \(budget) s budget", sourceLocation: sourceLocation)
    return result
}

@MainActor
struct LayoutAudit {
    private(set) var problems: [String] = []
    mutating func check(_ condition: Bool, _ message: @autoclosure () -> String) {
        if !condition {
            problems.append(message())
        }
    }

    mutating func audit(_ layout: TextLabel.Layout, containerSize: CGSize, samplePoints: [CGPoint], ranges: [NSRange] = [], context: CGContext? = nil, visibleRect: CGRect? = nil, drawsEverything: Bool = true) {
        let length = layout.attributedString.length
        for constraint in [containerSize, CGSize(width: containerSize.width, height: .greatestFiniteMagnitude), CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)] {
            let fit = layout.sizeThatFits(constraint)
            check(fit.isCleanFinite, "sizeThatFits(\(constraint)) = \(fit)")
        }
        layout.containerSize = containerSize
        layout.updateHighlightRegions()
        if let context {
            layout.draw(in: context, visibleRect: visibleRect)
            if drawsEverything {
                layout.draw(in: context, visibleRect: nil)
            }
        }
        for range in [NSRange(location: 0, length: length)] + ranges {
            for rect in layout.rects(for: range) {
                check(rect.isFiniteRect, "rects(for: \(range)) has \(rect)")
            }
        }
        for point in samplePoints {
            for (name, index) in [("textIndex", layout.textIndex(at: point)), ("nearestTextIndex", layout.nearestTextIndex(at: point)), ("characterIndex", layout.characterIndex(at: point))] where index != nil {
                check(index! >= 0 && index! <= length, "\(name)(at: \(point)) = \(index!), length \(length)")
            }
        }
        for region in layout.highlightRegions {
            check(region.stringRange.location >= 0 && NSMaxRange(region.stringRange) <= length, "highlight region \(region.stringRange) beyond length \(length)")
            for rect in region.rects {
                check(rect.isFiniteRect, "highlight region rect \(rect)")
            }
        }
    }

    mutating func checkLinesCoverString(_ layout: TextLabel.Layout, key: NSAttributedString.Key) {
        let length = layout.attributedString.length
        var lineRanges = [Int: (start: Int, end: Int, covered: Int)](), previousLine = -1
        for run in layout.layoutRuns(matching: key) {
            check(run.rect.isFiniteRect && run.lineRect.isFiniteRect, "run/line rect non-finite")
            check(run.lineIndex >= previousLine, "line \(run.lineIndex) after \(previousLine)")
            previousLine = run.lineIndex
            var entry = lineRanges[run.lineIndex] ?? (Int.max, Int.min, 0)
            entry = (min(entry.start, run.stringRange.location), max(entry.end, NSMaxRange(run.stringRange)), entry.covered + run.stringRange.length)
            lineRanges[run.lineIndex] = entry
        }
        var expectedStart = 0
        for lineIndex in lineRanges.keys.sorted() {
            let e = lineRanges[lineIndex]!
            check(e.start == expectedStart, "line \(lineIndex) starts at \(e.start), expected \(expectedStart)")
            check(e.covered == e.end - e.start, "line \(lineIndex) covers \(e.covered) of \(e.start)..<\(e.end)")
            expectedStart = e.end
        }
        check(expectedStart == length, "lines end at \(expectedStart), length \(length)")
    }

    #if !os(watchOS)
        mutating func checkSelection(_ label: TextLabelView) {
            let length = label.attributedText.length
            if let r = label.selectionRange {
                check(r.location >= 0 && r.length > 0 && NSMaxRange(r) <= length, "selectionRange \(r) outside length \(length)")
            } else {
                check(label.selectionLayer == nil, "selection layer without a selection")
            }
        }
    #endif

    func record(_ context: @autoclosure () -> String, sourceLocation: SourceLocation = #_sourceLocation) {
        problems.forEach { Issue.record("\(context()): \($0)", sourceLocation: sourceLocation) }
    }
}

func samplePoints(in size: CGSize, count: Int) -> [CGPoint] {
    let w = size.width.isFinite ? size.width : 1000, h = size.height.isFinite ? size.height : 1000
    let side = max(1, Int(Double(count).squareRoot()))
    return (0 ..< side).flatMap { r in (0 ..< side).map { c in CGPoint(x: w * CGFloat(c) / CGFloat(side), y: h * CGFloat(r) / CGFloat(side)) } }
        + [CGPoint(x: -100, y: -100), CGPoint(x: w + 100, y: h + 100), CGPoint(x: w / 2, y: -1e6), CGPoint(x: w / 2, y: h + 1e6), CGPoint(x: -1e9, y: h / 2), CGPoint(x: 1e9, y: h / 2)]
}

func escapedDescription(_ string: NSString, limit: Int = 400) -> String {
    let body = (0 ..< min(string.length, limit)).map { i -> String in
        let u = string.character(at: i)
        return u >= 0x20 && u < 0x7F ? String(Character(Unicode.Scalar(UInt8(u)))) : String(format: "\\u{%04X}", u)
    }.joined()
    return string.length > limit ? body + "... (\(string.length) UTF-16 units)" : body
}

@MainActor
@discardableResult
func measureCoreTextVsLitext(label: String, text: NSAttributedString, width: CGFloat, checkHeight: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) -> TextLabel.Layout {
    let constraint = CGSize(width: width, height: .greatestFiniteMagnitude)
    let clock = ContinuousClock()
    let ctStart = clock.now
    let suggested = CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterCreateWithAttributedString(text), CFRange(), nil, constraint, nil)
    let coreText = seconds(of: clock.now - ctStart)
    let ltxStart = clock.now
    let layout = TextLabel.Layout(attributedString: text)
    let fit = layout.sizeThatFits(constraint)
    layout.containerSize = CGSize(width: width, height: fit.height)
    let litext = seconds(of: clock.now - ltxStart)
    print("[stress] \(label): CoreText \(coreText) s, Litext \(litext) s")
    if checkHeight {
        #expect(abs(fit.height - suggested.height) <= 1, sourceLocation: sourceLocation)
    }
    #expect(litext <= coreText * 1.5 + 0.05, sourceLocation: sourceLocation)
    return layout
}

@MainActor
func checkLinearScaling(_ label: String, sizes: [Int], sourceLocation: SourceLocation = #_sourceLocation, measure: (Int) throws -> Void) rethrows {
    let timings = try sizes.map { size -> Double in
        let start = ContinuousClock().now
        try measure(size)
        return seconds(of: ContinuousClock().now - start)
    }
    print("[stress] \(label) at \(sizes): \(timings) s")
    #expect(timings[2] <= timings[0] * 10 + 0.05, "4x \(label) took \(timings[2] / timings[0])x as long", sourceLocation: sourceLocation)
}
