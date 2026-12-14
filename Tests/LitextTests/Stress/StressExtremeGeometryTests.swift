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

@MainActor
@Suite("Stress: extreme geometry", .tags(.stress), StressMode.enabled)
struct StressExtremeGeometryTests {
    static let dimensions: [CGFloat] = [0, 0.1, 1, 100, 1e7, .greatestFiniteMagnitude, .infinity, -.infinity, .nan, -50]
    static let invalidDimensions: [CGFloat] = [.nan, -1, -.infinity, .infinity]
    static var invalidSizes: [CGSize] {
        invalidDimensions.flatMap { [CGSize(width: $0, height: 100), CGSize(width: 200, height: $0), CGSize(width: $0, height: $0), CGSize(width: $0, height: .nan)] }
    }

    private func sample() -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: testLinkedText("Hello world, this is Litext with words to wrap. ", link: "A link here", suffix: "\nSecond paragraph "))
        text.append(TextLabel.Attachment(size: CGSize(width: 20, height: 20)).attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16)]))
        text.append(testText(" end."))
        return text
    }

    @Test func `container sizes keep geometry finite`() {
        let text = sample(), ctx = makeBitmapContext()
        withinBudget("extreme container sizes", seconds: 1) {
            for w in Self.dimensions {
                for h in Self.dimensions {
                    let size = CGSize(width: w, height: h)
                    var audit = LayoutAudit()
                    audit.audit(TextLabel.Layout(attributedString: text), containerSize: size, samplePoints: samplePoints(in: size, count: 16), ranges: [NSRange(location: 3, length: 20), NSRange(location: text.length - 1, length: 1)], context: ctx, visibleRect: CGRect(x: 0, y: 0, width: 50, height: 50))
                    audit.record("container \(size)")
                }
            }
        }
    }

    @Test func `degenerate containers lay out as documented`() {
        let text = sample()
        func lineCount(_ w: CGFloat, _ h: CGFloat) -> Int {
            makeTestLayout(text, width: w, height: h).visibleLineCount(in: nil)
        }
        #expect(lineCount(0, 0) == 0)
        let glyphLines = lineCount(0.1, 100)
        #expect(glyphLines > 40 && lineCount(1, 100) == glyphLines)
        #expect(lineCount(.greatestFiniteMagnitude, 100) == 2 && lineCount(1e7, 100) == 2 && lineCount(0, 100) == 2)

        let ref = makeTestLayout(text, width: 200, height: 300)
        let refRects = ref.rects(for: NSRange(location: 0, length: text.length)).map(ref.viewRect(fromLayoutRect:))
        for height in [CGFloat.greatestFiniteMagnitude, 1e12] {
            let layout = makeTestLayout(text, width: 200, height: height)
            let rects = layout.rects(for: NSRange(location: 0, length: text.length)).map(layout.viewRect(fromLayoutRect:))
            #expect(rects.count == refRects.count && zip(rects, refRects).allSatisfy { abs($0.minY - $1.minY) < 0.001 })
            #expect(layout.characterIndex(at: layout.layoutPoint(fromViewPoint: CGPoint(x: 2, y: 5))) == 0)
        }
    }

    @Test func `invalid containers lay out and draw nothing`() {
        let text = sample(), valid = CGSize(width: 200, height: 100), fullRange = NSRange(location: 0, length: text.length)
        let ref = makeTestLayout(text, width: valid.width, height: valid.height, updateHighlights: true)
        let refRects = ref.rects(for: fullRange)
        #expect(inkedPixels { ref.draw(in: $0, visibleRect: nil) } > 0)

        withinBudget("invalid container transitions", seconds: 1) {
            for invalid in Self.invalidSizes {
                let layout = TextLabel.Layout(attributedString: text)
                for size in [invalid, valid, invalid, valid, invalid] {
                    layout.containerSize = size
                    layout.updateHighlightRegions()
                    let drawn = inkedPixels { layout.draw(in: $0, visibleRect: nil) }
                    let drawnInRect = inkedPixels { layout.draw(in: $0, visibleRect: CGRect(origin: .zero, size: valid)) }
                    if size.isValidLayoutSize {
                        #expect(layout.rects(for: fullRange) == refRects && layout.highlightRegions.count == ref.highlightRegions.count && drawn > 0)
                    } else {
                        #expect(layout.visibleLineCount(in: nil) == 0 && layout.rects(for: fullRange).isEmpty && layout.highlightRegions.isEmpty && layout.layoutRuns(matching: .font).isEmpty)
                        #expect(layout.textIndex(at: CGPoint(x: 5, y: 5)) == nil && layout.nearestTextIndex(at: CGPoint(x: 5, y: 5)) == nil)
                        #expect(drawn == 0 && drawnInRect == 0 && layout.sizeThatFits(invalid) == .zero)
                    }
                }
            }
        }
    }

    @Test func `line height caps never drop the last line`() {
        let cases: [(String, NSTextAlignment, CGFloat, CGFloat)] = [
            ("Ελληνικά κείμενο εδώ", .left, 50, 69), ("\u{202E}한국어 텍스트", .left, 19, 4.5),
            ("centred text that wraps", .center, 0, 10), ("שלום עולם טקסט", .natural, 30, 12),
        ]
        for (string, alignment, minH, maxH) in cases {
            let style = NSMutableParagraphStyle()
            style.alignment = alignment; style.minimumLineHeight = minH; style.maximumLineHeight = maxH
            let text = NSMutableAttributedString(attributedString: testText(string, size: 40, style: style))
            text.addAttribute(.stressCoverage, value: true, range: NSRange(location: 0, length: text.length))
            for w: CGFloat in [1, 60, 200, 100_000] {
                for h: CGFloat in [0, 100] {
                    let layout = TextLabel.Layout(attributedString: text)
                    _ = layout.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
                    layout.containerSize = CGSize(width: w, height: h)
                    var audit = LayoutAudit()
                    audit.checkLinesCoverString(layout, key: .stressCoverage)
                    audit.record("\(string) at \(w) x \(h)")
                }
            }
        }
    }

    @Test func `size that fits rejects invalid proposals and handles extreme fonts`() {
        let layout = TextLabel.Layout(attributedString: sample())
        let natural = layout.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        #expect(natural.isFiniteSize && natural.width > 0 && layout.sizeThatFits(.zero) == natural && layout.sizeThatFits(CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude)) == natural)
        #expect(Self.invalidSizes.allSatisfy { layout.sizeThatFits($0) == .zero })
        let wrapped = layout.sizeThatFits(CGSize(width: 50, height: CGFloat.greatestFiniteMagnitude))
        #expect(wrapped.isFiniteSize && wrapped.width <= 50 && wrapped.height > natural.height)

        let ctx = makeBitmapContext()
        for pt: CGFloat in [0.01, 0.5, 2000, 5000] {
            let text = testText("Hello wrapping world", size: pt)
            for size in [CGSize(width: 300, height: 100), CGSize(width: 300, height: 1e6)] {
                let l = TextLabel.Layout(attributedString: text)
                var audit = LayoutAudit()
                audit.audit(l, containerSize: size, samplePoints: samplePoints(in: size, count: 16), context: ctx, visibleRect: CGRect(x: 0, y: 0, width: 300, height: 100))
                audit.record("font \(pt) in \(size)")
                #expect(!l.rects(for: NSRange(location: text.length - 1, length: 1)).isEmpty)
            }
        }
        let huge = TextLabel.Layout(attributedString: testText("Hi", size: 2000))
        #expect(huge.sizeThatFits(CGSize(width: 300, height: 100)) == .zero && huge.sizeThatFits(CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude)).height > 2000)
    }

    @Test func `extreme paragraph styles`() {
        let styles: [(String, (NSMutableParagraphStyle) -> Void)] = [
            ("head +1e6", { $0.headIndent = 1e6; $0.firstLineHeadIndent = 1e6 }), ("head -1e6", { $0.headIndent = -1e6; $0.firstLineHeadIndent = -1e6 }),
            ("tail -1e6", { $0.tailIndent = -1e6 }), ("tail +1e6", { $0.tailIndent = 1e6 }), ("lineSpacing 1e6", { $0.lineSpacing = 1e6 }),
            ("paraSpacing 1e6", { $0.paragraphSpacing = 1e6; $0.paragraphSpacingBefore = 1e6 }), ("min > max", { $0.minimumLineHeight = 100; $0.maximumLineHeight = 10 }),
            ("max 0.01", { $0.maximumLineHeight = 0.01 }), ("mult 1e6", { $0.lineHeightMultiple = 1e6 }), ("mult 1e-6", { $0.lineHeightMultiple = 1e-6 }),
            ("centered neg", { $0.alignment = .center; $0.headIndent = -500; $0.tailIndent = -500 }), ("justified RTL", { $0.alignment = .justified; $0.baseWritingDirection = .rightToLeft }),
        ]
        let ctx = makeBitmapContext()
        withinBudget("extreme paragraph styles", seconds: 1) {
            for (name, configure) in styles {
                let style = NSMutableParagraphStyle(); configure(style)
                let text = testText("Hello world wrap a lot of words here\nSecond paragraph\nThird", style: style)
                for size in [CGSize(width: 300, height: 100), CGSize(width: 0.5, height: 100), CGSize(width: 300, height: 1e9)] {
                    var audit = LayoutAudit()
                    audit.audit(TextLabel.Layout(attributedString: text), containerSize: size, samplePoints: samplePoints(in: size, count: 16), ranges: [NSRange(location: 5, length: 30)], context: ctx, visibleRect: CGRect(x: 0, y: 0, width: 300, height: 100))
                    audit.record("\(name) in \(size)")
                }
            }
        }
        let style = NSMutableParagraphStyle(); style.lineSpacing = 1e6
        #expect(makeTestLayout(testText("First\nSecond\nThird", style: style), width: 300, height: 100).visibleLineCount(in: nil) == 3)
    }

    #if !os(watchOS)
        @Test func `view survives extreme frames and invalid sizes`() {
            var frames: [CGRect] = [
                .zero, CGRect(x: 0, y: 0, width: -100, height: -50), CGRect(x: -1e6, y: -1e6, width: 0.1, height: 0.1),
                CGRect(x: 0, y: 0, width: 1e7, height: 1e7), CGRect(x: 0, y: 0, width: 1, height: 1e7), CGRect(x: 0, y: 0, width: 100, height: CGFloat.greatestFiniteMagnitude),
            ]
            #if canImport(AppKit) && !targetEnvironment(macCatalyst)
                frames.append(CGRect(x: 0, y: 0, width: CGFloat.infinity, height: .infinity))
            #endif
            let base = sample(), maxWidths: [CGFloat] = [0, -5, 1e9, 0.5]
            for (i, frame) in frames.enumerated() {
                let label = TextLabelView(attributedText: base)
                label.isSelectable = true; label.preferredMaxLayoutWidth = maxWidths[i % 4]; label.frame = frame
                performLayoutPass(label); label.selectAll()
                #expect(label.selectionLayer?.path.map(\.boundingBoxOfPath.isFiniteRect) ?? true)
                #expect(label.intrinsicContentSize.isFiniteSize)
                #expect(label.textLayout.rects(for: NSRange(location: 0, length: base.length)).allSatisfy { label.viewRect(fromLayoutRect: $0).isFiniteRect })
                for samplePoint in samplePoints(in: label.bounds.size, count: 9) {
                    _ = label.hitTarget(at: samplePoint)
                    if let idx = label.nearestTextIndexAtPoint(samplePoint) {
                        #expect(idx >= 0 && idx <= base.length)
                    }
                }
                drawView(label, rect: label.bounds); label.clearSelection()
                #expect(label.selectionRange == nil)
            }

            let text = NSMutableAttributedString(attributedString: base)
            let attachment = TextLabel.Attachment(size: CGSize(width: 20, height: 20), view: PlatformView(frame: .zero))
            text.append(attachment.attributedString(attributes: [.font: PlatformFont.systemFont(ofSize: 16)]))
            let label = TextLabelView(attributedText: text)
            label.isSelectable = true
            let valid = CGRect(x: 0, y: 0, width: 200, height: 100)
            func check(_ step: String) {
                performLayoutPass(label); label.selectAll()
                let drawn = inkedPixels(viewSize: valid.size) { drawView(label, rect: label.bounds, into: $0) }
                #expect(label.intrinsicContentSize.isFiniteSize, "\(step)")
                if label.bounds.size.isValidLayoutSize {
                    #expect(drawn > 0 && attachment.view?.superview === label, "\(step)")
                } else {
                    #expect(drawn == 0 && label.attachmentViews.isEmpty && label.selectionLayer == nil, "\(step)")
                }
                expectConsistent(label, step)
            }

            label.frame = valid; check("valid")
            var sizes = [CGSize(width: -1, height: 100), CGSize(width: 200, height: -1)]
            #if canImport(AppKit) && !targetEnvironment(macCatalyst)
                sizes += [CGSize(width: -CGFloat.infinity, height: 100), CGSize(width: 200, height: CGFloat.infinity)]
            #endif
            for size in sizes {
                #if canImport(AppKit) && !targetEnvironment(macCatalyst)
                    label.setFrameSize(size)
                #else
                    label.bounds.size = size
                #endif
                check("size \(size)"); label.frame = valid; check("valid after \(size)")
            }
            for size in Self.invalidSizes {
                label.textLayout.containerSize = size
                #expect(inkedPixels(viewSize: valid.size) { drawView(label, rect: label.bounds, into: $0) } == 0)
                label.invalidateTextLayout(); check("after layout \(size)")
            }
            #expect(label.preferredMaxLayoutWidth == 0)
            for w in Self.invalidDimensions {
                label.preferredMaxLayoutWidth = w
                #expect(label.intrinsicContentSize.isFiniteSize && label.intrinsicContentSize.width > 0)
            }
            for w: CGFloat in [0, -1, 0.1, 1, 1e7, .greatestFiniteMagnitude, .infinity, .nan] {
                label.preferredMaxLayoutWidth = w
                #expect(label.intrinsicContentSize.isFiniteSize)
            }
        }
    #endif
}
