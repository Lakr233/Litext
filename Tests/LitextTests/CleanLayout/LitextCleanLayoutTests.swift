//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreText
import Foundation
@testable import Litext
import Testing

#if canImport(UIKit) && !os(watchOS)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

enum CleanLayout {
    static let probeKey = NSAttributedString.Key("LitextCleanLayoutProbe")
    static let pixel: CGFloat = 0.5
    static let epsilon: CGFloat = 0.01
    static let widths: [CGFloat] = [1, 20, 57.3, 120, 320, 1000, .greatestFiniteMagnitude]
    static func isUnconstrained(_ w: CGFloat) -> Bool {
        w >= 1e12
    }

    static func proposal(_ w: CGFloat) -> CGSize {
        CGSize(width: w, height: .greatestFiniteMagnitude)
    }

    static func pixelCeil(_ v: CGFloat, scale: CGFloat = 2) -> CGFloat {
        ceil(v * scale) / scale
    }

    static func probed(_ text: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        result.addAttribute(probeKey, value: true, range: NSRange(location: 0, length: result.length))
        return result
    }
}

@MainActor
private struct PreparedLayout {
    let layout: TextLabel.Layout
    let measured: CGSize
    let overflows: Bool

    init(_ text: NSAttributedString, width: CGFloat) {
        layout = TextLabel.Layout(attributedString: CleanLayout.probed(text))
        measured = layout.sizeThatFits(CleanLayout.proposal(width))
        overflows = !CleanLayout.isUnconstrained(width) && measured.width > width + CleanLayout.epsilon
        layout.containerSize = CGSize(width: overflows ? width : CleanLayout.pixelCeil(measured.width), height: CleanLayout.pixelCeil(measured.height))
        layout.updateHighlightRegions()
    }
}

private struct CleanLayoutLine: Equatable { var index: Int; var range: NSRange; var lineRect: CGRect }

@MainActor
private final class CleanLayoutLog {
    let context: String
    let sourceLocation: SourceLocation
    private(set) var count = 0

    init(_ context: String, sourceLocation: SourceLocation) {
        self.context = context; self.sourceLocation = sourceLocation
    }

    func check(_ condition: Bool, _ message: @autoclosure () -> String) {
        guard !condition else { return }
        count += 1
        if count <= 12 {
            Issue.record("[\(context)] \(message())", sourceLocation: sourceLocation)
        } else if count == 13 {
            Issue.record("[\(context)] further violations suppressed", sourceLocation: sourceLocation)
        }
    }
}

@MainActor
private func cleanLayoutLines(_ layout: TextLabel.Layout, log: CleanLayoutLog) -> [CleanLayoutLine] {
    let runs = layout.layoutRuns(matching: CleanLayout.probeKey)
    var lines = [CleanLayoutLine]()
    for run in runs {
        if let last = lines.last, last.index == run.lineIndex {
            log.check(last.lineRect == run.lineRect, "line \(run.lineIndex): runs disagree on lineRect")
            let start = min(last.range.location, run.stringRange.location)
            lines[lines.count - 1].range = NSRange(location: start, length: max(NSMaxRange(last.range), NSMaxRange(run.stringRange)) - start)
        } else {
            lines.append(CleanLayoutLine(index: run.lineIndex, range: run.stringRange, lineRect: run.lineRect))
        }
    }
    let runLengths = Dictionary(grouping: runs, by: \.lineIndex).mapValues { $0.reduce(0) { $0 + $1.stringRange.length } }
    lines.forEach { log.check(runLengths[$0.index] == $0.range.length, "line \($0.index): runs overlap/gap") }
    return lines
}

@MainActor
private struct CleanLayoutSnapshot: Equatable {
    struct Region: Equatable { var isLink: Bool; var range: NSRange; var rects: [CGRect] }
    var containerSize: CGSize
    var lines: [CleanLayoutLine]
    var runRects: [CGRect]
    var selection: [CGRect]
    var regions: [Region]

    init(_ layout: TextLabel.Layout) {
        containerSize = layout.containerSize
        lines = cleanLayoutLines(layout, log: CleanLayoutLog("snapshot", sourceLocation: #_sourceLocation))
        runRects = layout.layoutRuns(matching: CleanLayout.probeKey).map(\.rect)
        selection = layout.rects(for: NSRange(location: 0, length: layout.attributedString.length))
        regions = layout.highlightRegions.map { Region(isLink: $0.kind == .link, range: $0.stringRange, rects: $0.rects) }
            .sorted { ($0.range.location, $0.isLink ? 0 : 1) < ($1.range.location, $1.isLink ? 0 : 1) }
    }
}

@MainActor
private func assertCleanLayout(_ layout: TextLabel.Layout, width: CGFloat, corpus: CleanLayoutCorpus, context: String = "", sourceLocation: SourceLocation = #_sourceLocation) {
    let log = CleanLayoutLog("\(corpus) @ \(width)\(context)", sourceLocation: sourceLocation)
    let string = layout.attributedString.string as NSString
    let container = CGRect(origin: .zero, size: layout.containerSize)
    let px = CleanLayout.pixel, eps = CleanLayout.epsilon
    func checkInContainer(_ r: CGRect, exempt: Bool, _ label: @autoclosure () -> String) {
        log.check(r.minY >= -px && r.maxY <= container.maxY + px && (exempt || (r.minX >= -px && r.maxX <= container.maxX + px)), "\(label()) \(r) leaves \(container.size)")
    }

    // 1. Finite geometry.
    let measured = layout.sizeThatFits(CleanLayout.proposal(width))
    log.check(layout.containerSize.isCleanFinite && measured.isCleanFinite, "non-finite container/measured")
    let overflows = !CleanLayout.isUnconstrained(width) && measured.width > width + eps
    let lines = cleanLayoutLines(layout, log: log)
    if string.length == 0 {
        log.check(lines.isEmpty && layout.visibleLineCount(in: nil) == 0 && measured == .zero && layout.rects(for: NSRange(location: 0, length: 0)).isEmpty, "empty text non-empty")
        return
    }

    // 3. Completeness.
    log.check(!lines.isEmpty && layout.visibleLineCount(in: nil) == lines.count && layout.visibleLineCount(in: container) == lines.count, "line count mismatch")
    var expectedLoc = 0
    for (pos, line) in lines.enumerated() {
        log.check(line.index == pos && line.range.location == expectedLoc && line.range.length > 0, "line \(line.index) range \(line.range) @ \(pos)/\(expectedLoc)")
        expectedLoc = NSMaxRange(line.range)
    }
    log.check(expectedLoc == string.length, "lines end at \(expectedLoc) != \(string.length)")

    // 4. Line boxes & single-cluster overflow.
    func line(containing idx: Int) -> CleanLayoutLine? {
        lines.first { NSLocationInRange(idx, $0.range) }
    }
    let noBreak = CharacterSet(charactersIn: "。、，．！？：；」』）】〉》「『（【〈《・ー")
    var clustersByLine = [Int: [(range: NSRange, isNewline: Bool, isWhitespace: Bool, isNoBreak: Bool, rects: [CGRect])]]()
    var ci = 0
    while ci < string.length {
        let range = string.rangeOfComposedCharacterSequence(at: ci)
        let scalars = string.substring(with: range).unicodeScalars
        if let owner = line(containing: range.location) {
            log.check(NSMaxRange(range) <= NSMaxRange(owner.range), "cluster \(range) split across lines")
            clustersByLine[owner.index, default: []].append((range, scalars.allSatisfy(CharacterSet.newlines.contains), scalars.allSatisfy(CharacterSet.whitespacesAndNewlines.contains), scalars.allSatisfy(noBreak.contains), layout.rects(for: range)))
        }
        ci = NSMaxRange(range)
    }

    var overflowingLines = Set<Int>()
    for line in lines {
        let visible = (clustersByLine[line.index] ?? []).filter { !$0.isWhitespace }
        let extent = unionRect(visible.flatMap(\.rects))
        guard !extent.isNull, extent.minX < -px || extent.maxX > container.maxX + px else { continue }
        overflowingLines.insert(line.index)
        var units = [CGRect]()
        for entry in visible where !entry.isNoBreak {
            let rect = unionRect(entry.rects)
            if !units.contains(where: { $0.isApproximatelyEqual(to: rect, tolerance: eps) }) {
                units.append(rect)
            }
        }
        log.check(overflows && units.count <= 1, "line \(line.index) overflows with \(units.count) units")
    }
    log.check(overflows ? !overflowingLines.isEmpty : measured.width <= width + eps, "overflow/measured mismatch \(measured.width) vs \(width)")

    for (pos, line) in lines.enumerated() {
        log.check(line.lineRect.isCleanFinite && line.lineRect.height > 0, "line \(line.index) invalid box")
        checkInContainer(line.lineRect, exempt: overflowingLines.contains(line.index), "line \(line.index)")
        if pos > 0 {
            let prev = lines[pos - 1]
            log.check(line.lineRect.midY < prev.lineRect.midY && line.lineRect.maxY <= prev.lineRect.minY + px, "line \(line.index) order/overlap vs \(prev.index)")
        }
    }
    if let first = lines.first {
        let topGap = container.maxY - first.lineRect.maxY
        log.check(topGap >= -px && topGap <= corpus.topSpacingAllowance + 1, "first line topGap \(topGap)")
    }
    if let last = lines.last {
        let bottomGap = last.lineRect.minY - container.minY
        log.check(bottomGap >= -px && bottomGap <= 1 + px, "last line bottomGap \(bottomGap)")
    }

    // 5. Selection geometry, 6. Hit testing, 7. Alignment.
    for rect in layout.rects(for: NSRange(location: 0, length: string.length)) {
        log.check(rect.isCleanFinite, "selection rect \(rect) not finite")
        checkInContainer(rect, exempt: overflowingLines.contains { lines[$0].lineRect.minY < rect.maxY && rect.minY < lines[$0].lineRect.maxY }, "selection")
    }

    for line in lines {
        let entries = clustersByLine[line.index] ?? []
        let band = unionRect(layout.rects(for: line.range))
        log.check(!band.isNull && abs(band.maxY - line.lineRect.maxY) <= eps && band.minY <= line.lineRect.minY + eps, "line \(line.index) band \(band)")
        let lastVisible = entries.lastIndex { !$0.isWhitespace } ?? -1
        for (pos, e) in entries.enumerated() {
            let isHanging = pos > lastVisible && e.isWhitespace
            if e.isNewline || isHanging {
                log.check(!isHanging || e.isNewline || !e.rects.isEmpty, "hanging whitespace empty")
                log.check(e.rects.allSatisfy { $0.minX >= line.lineRect.minX - eps && $0.maxX <= line.lineRect.maxX + eps }, "hanging leaves line")
                if e.isNewline {
                    log.check(e.rects.allSatisfy { $0.width <= eps }, "newline wide rect")
                }
                continue
            }
            log.check(!e.rects.isEmpty, "\(e.range) has no rects")
            for r in e.rects {
                log.check(r.isCleanFinite && r.width > 0 && r.minX >= line.lineRect.minX - eps && r.maxX <= line.lineRect.maxX + eps && r.minY >= band.minY - eps && r.maxY <= band.maxY + eps, "\(e.range) rect \(r) invalid")
            }
        }

        let drawn = entries.filter { !$0.isNewline && !$0.rects.isEmpty }
        for i in drawn.indices {
            for j in drawn.indices where j > i {
                for lhs in drawn[i].rects {
                    for rhs in drawn[j].rects where !lhs.isApproximatelyEqual(to: rhs, tolerance: eps) {
                        log.check(lhs.horizontalOverlap(with: rhs) <= px, "rects \(drawn[i].range) and \(drawn[j].range) overlap")
                    }
                }
            }
        }

        for entry in drawn {
            guard let rect = entry.rects.max(by: { $0.width < $1.width }), rect.width > px else { continue }
            let center = CGPoint(x: rect.midX, y: rect.midY), range = entry.range
            func sharesGlyph(_ idx: Int) -> Bool {
                idx >= 0 && idx < string.length && layout.rects(for: string.rangeOfComposedCharacterSequence(at: idx)).contains { $0.contains(center) }
            }
            log.check(layout.characterIndex(at: center).map { NSLocationInRange($0, range) || sharesGlyph($0) } ?? false, "characterIndex mismatch at \(range)")
            log.check(layout.textIndex(at: center).map { ($0 >= range.location && $0 <= NSMaxRange(range)) || sharesGlyph($0) || sharesGlyph($0 - 1) } ?? false, "textIndex mismatch at \(range)")
        }

        let visible = entries.filter { !$0.isWhitespace }
        let extent = unionRect(visible.flatMap(\.rects))
        guard !extent.isNull, !overflowingLines.contains(line.index) else { continue }
        switch corpus.checkedAlignment {
        case .center: log.check(abs(extent.midX - container.midX) <= 1, "centered line \(line.index)")
        case .right: log.check(abs(extent.maxX - container.maxX) <= 1, "right line \(line.index)")
        case .justified:
            let isEnd = line.index == lines.count - 1 || (entries.last?.isNewline ?? false)
            let interior = visible.first.map { f in entries.contains { $0.isWhitespace && $0.range.location > f.range.location && $0.range.location < (visible.last?.range.location ?? 0) } } ?? false
            if !isEnd, interior {
                log.check(extent.minX <= container.minX + 1 && extent.maxX >= container.maxX - 1, "justified line \(line.index)")
            }
        default: break
        }
    }

    // 8. Links & highlight regions.
    let attributed = layout.attributedString
    for region in layout.highlightRegions {
        for rect in region.rects {
            log.check(rect.isCleanFinite, "\(region.kind) rect not finite")
            checkInContainer(rect, exempt: overflowingLines.contains { lines[$0].lineRect.intersects(rect) }, "\(region.kind) rect")
            log.check(lines.contains { rect.isInside($0.lineRect, tolerance: eps) }, "\(region.kind) rect outside line boxes")
        }
        guard region.kind == .link else { continue }
        var effective = NSRange()
        let val = attributed.attribute(.link, at: region.stringRange.location, longestEffectiveRange: &effective, in: NSRange(location: 0, length: attributed.length))
        log.check(val != nil && effective == region.stringRange, "link region \(region.stringRange) != \(effective)")
        for idx in region.stringRange.location ..< NSMaxRange(region.stringRange) {
            for rect in layout.rects(for: NSRange(location: idx, length: 1)) where rect.width > eps {
                log.check(region.rects.contains { $0.horizontalOverlap(with: rect) >= rect.width - eps && $0.midY > rect.minY && $0.midY < rect.maxY }, "link char \(idx) uncovered")
            }
        }
    }
    var linkLocs = Set<Int>()
    attributed.enumerateAttribute(.link, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
        if value != nil {
            linkLocs.insert(range.location)
        }
    }
    log.check(Set(layout.highlightRegions.filter { $0.kind == .link }.map(\.stringRange.location)) == linkLocs, "link regions mismatch attributes")

    // 9. Attachments.
    for run in layout.layoutRuns(matching: .litextAttachment) {
        guard let att = run.attributes[.litextAttachment] as? TextLabel.Attachment else { log.check(false, "attachment run missing attachment"); continue }
        log.check(abs(run.rect.width - att.size.width) <= 0.5 && abs(run.rect.height - att.size.height) <= 0.5, "attachment size mismatch")
        checkInContainer(run.rect, exempt: overflowingLines.contains(run.lineIndex), "attachment")
        log.check(run.rect.minY >= run.lineRect.minY - eps && run.rect.maxY <= run.lineRect.maxY + eps, "attachment leaves line")
        for n in [run.stringRange.location - 1, NSMaxRange(run.stringRange)] where n >= 0 && n < string.length && line(containing: n)?.index == run.lineIndex {
            layout.rects(for: NSRange(location: n, length: 1)).forEach { log.check($0.horizontalOverlap(with: run.rect) <= px, "attachment overlaps neighbour \(n)") }
        }
    }
}

@MainActor
@Suite("Clean layout")
struct LitextCleanLayoutTests {
    static let unmeasuredWrapIssue: Comment = "Whitespace CoreText wraps with zero width becomes unconstrained in a zero-width container."

    static func wrapsUnmeasuredWhitespace(_ text: NSAttributedString, width: CGFloat) -> Bool {
        let layout = TextLabel.Layout(attributedString: text)
        let measured = layout.sizeThatFits(CleanLayout.proposal(width))
        return text.length > 0 && measured.width == 0 && measured.height > layout.sizeThatFits(CleanLayout.proposal(.greatestFiniteMagnitude)).height
    }

    @Test(arguments: CleanLayoutCorpus.allCases, CleanLayout.widths)
    func `measurement is deterministic`(corpus: CleanLayoutCorpus, width: CGFloat) {
        let text = CleanLayout.probed(corpus.makeText()), proposal = CleanLayout.proposal(width)
        let layout = TextLabel.Layout(attributedString: text)
        let size = layout.sizeThatFits(proposal)
        #expect(size.isCleanFinite && layout.sizeThatFits(proposal) == size && TextLabel.Layout(attributedString: text).sizeThatFits(proposal) == size)
        for other in [7, 33, 99, 250, 640, 2000] as [CGFloat] where other != width {
            _ = layout.sizeThatFits(CleanLayout.proposal(other))
        }
        #expect(layout.sizeThatFits(proposal) == size)
        layout.invalidateLayout()
        #expect(layout.sizeThatFits(proposal) == size)

        let naturalFirst = TextLabel.Layout(attributedString: text)
        _ = naturalFirst.sizeThatFits(CleanLayout.proposal(.greatestFiniteMagnitude))
        #expect(naturalFirst.sizeThatFits(proposal) == size)

        let laidOut = TextLabel.Layout(attributedString: text)
        laidOut.containerSize = CGSize(width: CleanLayout.isUnconstrained(width) ? 500 : width, height: 300)
        #expect(laidOut.sizeThatFits(proposal) == size)
        laidOut.containerSize = CGSize(width: CleanLayout.pixelCeil(size.width), height: CleanLayout.pixelCeil(size.height))
        #expect(laidOut.sizeThatFits(proposal) == size)
    }

    @Test(arguments: CleanLayoutCorpus.allCases, CleanLayout.widths)
    func `layout in the measured size is clean`(corpus: CleanLayoutCorpus, width: CGFloat) {
        let text = corpus.makeText(), prepared = PreparedLayout(text, width: width)
        withKnownIssue(Self.unmeasuredWrapIssue, isIntermittent: true) { assertCleanLayout(prepared.layout, width: width, corpus: corpus) } when: { Self.wrapsUnmeasuredWhitespace(text, width: width) }

        guard !CleanLayout.isUnconstrained(width), !prepared.overflows, prepared.layout.containerSize.width <= width else { return }
        let shrinkWrapped = CleanLayoutSnapshot(prepared.layout).lines.map(\.range)
        prepared.layout.containerSize = CGSize(width: width, height: prepared.layout.containerSize.height)
        prepared.layout.updateHighlightRegions()
        assertCleanLayout(prepared.layout, width: width, corpus: corpus, context: " (proposed width)")
        withKnownIssue(Self.unmeasuredWrapIssue, isIntermittent: true) {
            #expect(CleanLayoutSnapshot(prepared.layout).lines.map(\.range) == shrinkWrapped, "shrink-wrapping re-broke lines")
        } when: { Self.wrapsUnmeasuredWhitespace(text, width: width) }
    }

    @Test(arguments: CleanLayoutCorpus.allCases, CleanLayout.widths)
    func `geometry is stable`(corpus: CleanLayoutCorpus, width: CGFloat) {
        let text = corpus.makeText(), first = PreparedLayout(text, width: width)
        let ref = CleanLayoutSnapshot(first.layout)
        #expect(CleanLayoutSnapshot(PreparedLayout(text, width: width).layout) == ref)
        let sizeA = first.layout.containerSize
        first.layout.containerSize = CGSize(width: max(sizeA.width * 0.5, 1) + 13, height: sizeA.height + 40)
        first.layout.updateHighlightRegions()
        first.layout.containerSize = sizeA
        first.layout.updateHighlightRegions()
        #expect(CleanLayoutSnapshot(first.layout) == ref)
        first.layout.invalidateLayout()
        first.layout.updateHighlightRegions()
        #expect(CleanLayoutSnapshot(first.layout) == ref)
    }

    #if !os(watchOS)
        @Test(arguments: CleanLayoutCorpus.allCases, CleanLayout.widths)
        func `label view is clean`(corpus: CleanLayoutCorpus, width: CGFloat) throws {
            let text = CleanLayout.probed(corpus.makeText()), label = TextLabelView(attributedText: text)
            if !CleanLayout.isUnconstrained(width) {
                label.preferredMaxLayoutWidth = width
            }
            let scale = label.displayScale
            let measured = TextLabel.Layout(attributedString: text).sizeThatFits(CleanLayout.proposal(width))
            let ceiledWidth = CleanLayout.pixelCeil(measured.width, scale: scale)
            let stopsAtProposal = !CleanLayout.isUnconstrained(width) && measured.width <= width && ceiledWidth > width
            let expected = CGSize(width: stopsAtProposal ? width : ceiledWidth, height: CleanLayout.pixelCeil(measured.height, scale: scale))

            let intrinsic = label.intrinsicContentSize
            #expect(intrinsic == expected && label.intrinsicContentSize == intrinsic)
            #expect((stopsAtProposal || intrinsic.width * scale == (intrinsic.width * scale).rounded()) && intrinsic.height * scale == (intrinsic.height * scale).rounded())

            label.frame = CGRect(origin: .zero, size: intrinsic)
            performLayoutPass(label)
            #expect(label.textLayout.containerSize == intrinsic && label.intrinsicContentSize == intrinsic)

            if CleanLayout.isUnconstrained(width) || measured.width <= width + CleanLayout.epsilon {
                withKnownIssue(Self.unmeasuredWrapIssue, isIntermittent: true) {
                    assertCleanLayout(label.textLayout, width: width, corpus: corpus, context: " (view)")
                } when: { Self.wrapsUnmeasuredWhitespace(text, width: width) }
            }

            let ink = try #require(renderCleanLayoutInk(label, scale: scale))
            let bounds = CGRect(origin: .zero, size: intrinsic)
            #expect(ink.outsideExtent.isNull || bounds.insetBy(dx: -2.5, dy: -2.5).contains(ink.outsideExtent), "ink spans \(ink.outsideExtent)")
            withKnownIssue("Glyph ink outside its typographic box draws past a frame sized to typographic bounds", isIntermittent: true) {
                #expect(ink.outside == 0, "\(ink.outside) ink pixels outside \(intrinsic), spanning \(ink.outsideExtent)")
            } when: { corpus.hasGlyphOverhang }
            if corpus.drawsInk {
                #expect(ink.inside > 0, "no text was drawn")
            }

            let before = CleanLayoutSnapshot(label.textLayout)
            label.attributedText = NSAttributedString(attributedString: text)
            performLayoutPass(label)
            #expect(CleanLayoutSnapshot(label.textLayout) == before)
            label.reloadTextLayout()
            performLayoutPass(label)
            #expect(CleanLayoutSnapshot(label.textLayout) == before)
            label.frame = CGRect(x: 0, y: 0, width: intrinsic.width + 37, height: intrinsic.height + 20)
            performLayoutPass(label)
            label.frame = CGRect(origin: .zero, size: intrinsic)
            performLayoutPass(label)
            #expect(CleanLayoutSnapshot(label.textLayout) == before)
        }
    #endif
}

#if !os(watchOS)
    @MainActor
    private func renderCleanLayoutInk(_ label: TextLabelView, scale: CGFloat, margin: CGFloat = 24) -> (inside: Int, outside: Int, outsideExtent: CGRect)? {
        let bounds = label.bounds
        let pw = Int(((bounds.width + margin * 2) * scale).rounded(.up)), ph = Int(((bounds.height + margin * 2) * scale).rounded(.up))
        let ctx = makeBitmapContext(width: pw, height: ph, alphaInfo: .premultipliedLast)
        ctx.translateBy(x: 0, y: CGFloat(ph)); ctx.scaleBy(x: scale, y: -scale); ctx.translateBy(x: margin, y: margin)
        drawView(label, rect: bounds, into: ctx)
        guard let data = ctx.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: pw * ph * 4)
        let inX = Int((margin * scale).rounded(.down)) ..< Int(((margin + bounds.width) * scale).rounded(.up))
        let inY = Int((margin * scale).rounded(.down)) ..< Int(((margin + bounds.height) * scale).rounded(.up))
        var inside = 0, outside = 0, extent = CGRect.null
        for r in 0 ..< ph {
            for c in 0 ..< pw where pixels[(r * pw + c) * 4 + 3] >= 128 {
                if inX.contains(c), inY.contains(r) {
                    inside += 1
                } else {
                    outside += 1; extent = extent.union(CGRect(x: CGFloat(c) / scale - margin, y: CGFloat(r) / scale - margin, width: 1 / scale, height: 1 / scale))
                }
            }
        }
        return (inside, outside, extent)
    }
#endif
