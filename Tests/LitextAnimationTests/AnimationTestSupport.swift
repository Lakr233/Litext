//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if !os(watchOS)

    import CoreGraphics
    import CoreText
    import DisplayLink
    import Foundation
    @testable import Litext
    @testable import LitextAnimation
    import QuartzCore
    import Testing

    #if canImport(UIKit)
        import UIKit
    #elseif canImport(AppKit)
        import AppKit
    #endif

    // MARK: - Animators

    @MainActor
    final class RecordingAnimator: LTXTextAnimator {
        struct DrawnLine: Equatable { let index: Int, stringRange: NSRange, time: CFTimeInterval }

        private(set) var contexts: [LTXAnimationContext] = [], changeTimes: [CFTimeInterval] = [], advanceTimes: [CFTimeInterval] = []
        private(set) var drawnLines: [DrawnLine] = [], additionalContentTimes: [CFTimeInterval] = [], finishCount = 0

        var duration: CFTimeInterval = 1, animatingRangeOverride: NSRange?, drawsLines = true
        var overdrawInsets: LTXInsets = .zero, additionalContentBounds: CGRect = .null
        var invalidate: (LTXInvalidationContext) -> Void = { _ in }, onDraw: ((LTXAnimatedLine, CGContext) -> Bool)?

        private var endTime: CFTimeInterval = 0, insertedRange: NSRange?
        var animatingRange: NSRange? {
            animatingRangeOverride ?? insertedRange
        }

        func animateChange(_ context: LTXAnimationContext, at time: CFTimeInterval) {
            contexts.append(context); changeTimes.append(time)
            insertedRange = context.change.insertedRange; endTime = time + duration
        }

        func advance(to time: CFTimeInterval, invalidation: LTXInvalidationContext) -> Bool {
            advanceTimes.append(time); invalidate(invalidation)
            guard time < endTime else { insertedRange = nil; return false }
            return true
        }

        func draw(_ line: LTXAnimatedLine, in context: CGContext, at time: CFTimeInterval) -> Bool {
            drawnLines.append(DrawnLine(index: line.index, stringRange: line.stringRange, time: time))
            return onDraw?(line, context) ?? drawsLines
        }

        func drawAdditionalContent(in _: CGContext, at time: CFTimeInterval) {
            additionalContentTimes.append(time)
        }

        func finish() {
            finishCount += 1; insertedRange = nil; endTime = 0
        }
    }

    @MainActor
    final class MinimalAnimator: LTXTextAnimator {
        let animatingRange: NSRange? = nil
        func animateChange(_: LTXAnimationContext, at _: CFTimeInterval) {}
        func advance(to _: CFTimeInterval, invalidation _: LTXInvalidationContext) -> Bool {
            false
        }

        func draw(_: LTXAnimatedLine, in _: CGContext, at _: CFTimeInterval) -> Bool {
            false
        }

        func finish() {}
    }

    @MainActor
    final class FadeAnimator: LTXTextAnimator {
        struct Arrival { var range: NSRange; let start: CFTimeInterval }

        let duration: CFTimeInterval
        private(set) var arrivals: [Arrival] = [], peakArrivalCount = 0, drawnLineCount = 0, finishCount = 0
        init(duration: CFTimeInterval = 0.35) {
            self.duration = duration
        }

        func animateChange(_ context: LTXAnimationContext, at time: CFTimeInterval) {
            let c = context.change, editStart = c.commonPrefixLength, editEnd = c.previousLength - c.commonSuffixLength, delta = c.length - c.previousLength
            arrivals = arrivals.compactMap { a in
                let start = a.range.location, end = NSMaxRange(a.range)
                if end <= editStart {
                    return a
                }
                return start >= editEnd
                    ? Arrival(range: NSRange(location: start + delta, length: end - start), start: a.start)
                    : (start < editStart ? Arrival(range: NSRange(location: start, length: editStart - start), start: a.start) : nil)
            }
            if c.hasInsertion {
                arrivals.append(Arrival(range: c.insertedRange, start: time))
            }
            peakArrivalCount = max(peakArrivalCount, arrivals.count)
        }

        func advance(to time: CFTimeInterval, invalidation: LTXInvalidationContext) -> Bool {
            arrivals.forEach { invalidation.invalidateCharacters(in: $0.range) }
            arrivals.removeAll { time >= $0.start + duration }
            return !arrivals.isEmpty
        }

        var animatingRange: NSRange? {
            guard !arrivals.isEmpty else { return nil }
            let lo = arrivals.map(\.range.location).min()!, hi = arrivals.map { NSMaxRange($0.range) }.max()!
            return NSRange(location: lo, length: hi - lo)
        }

        func draw(_ line: LTXAnimatedLine, in context: CGContext, at time: CFTimeInterval) -> Bool {
            drawnLineCount += 1
            let alpha = arrivals.reduce(CGFloat(1)) { cur, a in
                NSIntersectionRange(a.range, line.stringRange).length > 0 ? min(cur, CGFloat(max(0, min(1, (time - a.start) / duration)))) : cur
            }
            context.setAlpha(alpha); CTLineDraw(line.line, context)
            return true
        }

        func finish() {
            finishCount += 1; arrivals.removeAll()
        }
    }

    // MARK: - Fixtures, layouts, labels, and windows

    let paragraphs = (1 ... 8).map { "Paragraph \($0) of the streamed reply." }.joined(separator: "\n")

    func frame(at time: CFTimeInterval) -> DisplayLinkFrame {
        DisplayLinkFrame(timestamp: time - 1.0 / 60, targetTimestamp: time)
    }

    @MainActor func text(_ string: String, size: CGFloat = 16) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: PlatformFont.systemFont(ofSize: size)])
    }

    @MainActor func boldText(_ string: String, centered: Bool = false) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.alignment = centered ? .center : .natural
        return NSAttributedString(string: string, attributes: [.font: PlatformFont.boldSystemFont(ofSize: 24), .foregroundColor: CGColor(gray: 0, alpha: 1), .paragraphStyle: p])
    }

    @MainActor func makeLayout(_ attributed: NSAttributedString, size: CGSize = CGSize(width: 400, height: 100), realize: Bool = false) -> TextLabel.Layout {
        let layout = TextLabel.Layout(attributedString: attributed)
        layout.containerSize = size; _ = realize ? layout.layoutLines : []
        return layout
    }

    @MainActor func makeContext(
        from old: TextLabel.Layout? = nil, to new: TextLabel.Layout? = nil, change: LTXTextChange? = nil,
        previousIdentity: AnyHashable? = nil, identity: AnyHashable? = nil,
        isInWindow: Bool = true, areAnimationsEnabled: Bool = true, prefersReducedMotion: Bool = false, wasAnimating: Bool = false,
    ) -> LTXAnimationContext {
        let prev = old ?? TextLabel.Layout(attributedString: NSAttributedString(string: "Hello")), curr = new ?? TextLabel.Layout(attributedString: NSAttributedString(string: "Hello, world"))
        return LTXAnimationContext(
            change: change ?? LTXTextChange(from: prev.attributedString, to: curr.attributedString),
            previousIdentity: previousIdentity, identity: identity, previousLayout: prev, layout: curr,
            isInWindow: isInWindow, areAnimationsEnabled: areAnimationsEnabled, prefersReducedMotion: prefersReducedMotion, wasAnimating: wasAnimating,
        )
    }

    @MainActor struct HostedLabel {
        let label: LTXAnimatableLabel, animator: RecordingAnimator, window: TestWindow
        func set(_ string: String) {
            label.attributedText = text(string); performLayoutPass(label)
        }

        func tick(_ time: CFTimeInterval, _ invalidate: ((LTXInvalidationContext) -> Void)? = nil) {
            invalidate.map { animator.invalidate = $0 }; label.displayLinkDidUpdate(frame(at: time))
        }
    }

    @MainActor func makeLabel(
        _ string: String? = "Hello", animator: (any LTXTextAnimator)? = nil,
        size: CGSize = CGSize(width: 320, height: 240), clock: @escaping () -> CFTimeInterval = { 100 },
    ) -> LTXAnimatableLabel {
        let label = LTXAnimatableLabel(frame: CGRect(origin: .zero, size: size))
        label.clock = clock; label.reducedMotionOverride = false; label.animator = animator
        string.map { label.attributedText = text($0); performLayoutPass(label) }
        return label
    }

    @MainActor func makeHostedLabel(_ string: String = "Hello", animator: RecordingAnimator = RecordingAnimator(), size: CGSize = CGSize(width: 320, height: 240)) -> HostedLabel {
        let window = makeWindow(), label = makeLabel(string, animator: animator, size: size)
        addToWindow(label, window)
        return HostedLabel(label: label, animator: animator, window: window)
    }

    @MainActor func makePlainLabel(_ attributedText: NSAttributedString, frame: CGRect, window: TestWindow? = nil) -> TextLabelView {
        let plain = TextLabelView(attributedText: attributedText)
        plain.frame = frame; window.map { addToWindow(plain, $0) }; performLayoutPass(plain)
        return plain
    }

    @MainActor func sizeToFit(_ label: TextLabelView, width: CGFloat) {
        let size = label.textLayout.sizeThatFits(CGSize(width: width, height: 0))
        label.frame = CGRect(x: 0, y: 0, width: width, height: max(1, size.height.rounded(.up))); performLayoutPass(label)
    }

    #if canImport(UIKit)
        typealias TestWindow = UIWindow
        @MainActor func makeWindow() -> UIWindow {
            UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
        }

        @MainActor func addToWindow(_ view: PlatformView, _ window: UIWindow) {
            window.addSubview(view)
        }

        @MainActor func hostLayer(_ view: PlatformView) -> CALayer {
            view.layer
        }

        @MainActor func performLayoutPass(_ label: TextLabelView) {
            label.setNeedsLayout(); label.layoutIfNeeded()
        }

        @MainActor func layoutIfNeeded(_ view: PlatformView) {
            view.layoutIfNeeded()
        }

        @MainActor func drawView(_ view: TextLabelView, in ctx: CGContext) {
            UIGraphicsPushContext(ctx); view.draw(view.bounds); UIGraphicsPopContext()
        }
    #elseif canImport(AppKit)
        typealias TestWindow = NSWindow
        @MainActor func makeWindow() -> NSWindow {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; return w
        }

        @MainActor func addToWindow(_ view: PlatformView, _ window: NSWindow) {
            window.contentView?.addSubview(view)
        }

        @MainActor func hostLayer(_ view: PlatformView) -> CALayer {
            view.wantsLayer = true; return view.layer!
        }

        @MainActor func performLayoutPass(_ label: TextLabelView) {
            label.needsLayout = true; label.layout()
        }

        @MainActor func layoutIfNeeded(_ view: PlatformView) {
            view.layoutSubtreeIfNeeded()
        }

        @MainActor func drawView(_ view: TextLabelView, in ctx: CGContext) {
            let prev = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true); view.draw(view.bounds); NSGraphicsContext.current = prev
        }
    #endif

    // MARK: - Rendering, geometry, and memory

    @discardableResult
    func renderRGBA(size: CGSize, scale: CGFloat = 1, flipped: Bool = true, _ body: (CGContext) -> Void) -> [UInt8] {
        let w = Int((size.width * scale).rounded(.up)), h = Int((size.height * scale).rounded(.up))
        guard w > 0, h > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.translateBy(x: 0, y: flipped ? CGFloat(h) : 0); ctx.scaleBy(x: scale, y: flipped ? -scale : scale); body(ctx)
        }
        return bytes
    }

    @MainActor func renderedBytes(_ label: TextLabelView, scale: CGFloat = 2) -> [UInt8] {
        renderRGBA(size: label.bounds.size, scale: scale) { drawView(label, in: $0) }
    }

    @MainActor @discardableResult
    func drawAnimationLayer(of label: LTXAnimatableLabel, scale: CGFloat = 2) -> [UInt8] {
        guard let layer = label.animationLayer else { return [] }
        return renderRGBA(size: layer.bounds.size, scale: scale, flipped: layer.contentsAreFlipped()) { layer.draw(in: $0) }
    }

    @MainActor func compositeBytes(_ label: LTXAnimatableLabel, scale: CGFloat = 2) -> [UInt8] {
        renderRGBA(size: label.bounds.size, scale: scale) { ctx in
            drawView(label, in: ctx)
            guard let layer = label.animationLayer, !layer.isHidden else { return }
            ctx.saveGState(); ctx.translateBy(x: layer.region.minX, y: layer.region.minY); ctx.clip(to: CGRect(origin: .zero, size: layer.region.size))
            ctx.translateBy(x: 0, y: layer.contentsAreFlipped() ? 0 : layer.region.height); ctx.scaleBy(x: 1, y: layer.contentsAreFlipped() ? 1 : -1)
            layer.draw(in: ctx); ctx.restoreGState()
        }
    }

    @MainActor func strip(of lines: Range<Int>, in label: TextLabelView) -> CGRect {
        let boxes = label.layoutLines.map { label.viewRect(fromLayoutRect: $0.rect) }, first = boxes[lines.lowerBound], last = boxes[lines.upperBound - 1]
        let top = lines.lowerBound > 0 ? min(first.minY, (boxes[lines.lowerBound - 1].maxY + first.minY) / 2) : first.minY - first.height / 2
        let bottom = lines.upperBound < boxes.count ? max(last.maxY, (last.maxY + boxes[lines.upperBound].minY) / 2) : last.maxY + last.height / 2
        let minX = min(0, first.minX, last.minX), maxX = max(label.textLayout.containerSize.width, first.maxX, last.maxX)
        return CGRect(x: minX, y: top, width: maxX - minX, height: bottom - top)
    }

    func isNearlyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1e-6 && abs(a.minY - b.minY) < 1e-6 && abs(a.width - b.width) < 1e-6 && abs(a.height - b.height) < 1e-6
    }

    func pixelAligned(_ r: CGRect, scale: CGFloat) -> CGRect {
        let x0 = (r.minX * scale).rounded(.down) / scale, y0 = (r.minY * scale).rounded(.down) / scale
        return CGRect(x: x0, y: y0, width: (r.maxX * scale).rounded(.up) / scale - x0, height: (r.maxY * scale).rounded(.up) / scale - y0)
    }

    func inkedByteCount(_ bytes: [UInt8]) -> Int {
        bytes.count(where: { $0 != 0 })
    }

    @MainActor func lineCount(in rect: CGRect, of label: TextLabelView) -> Int {
        guard !rect.isNull, let index = (label.textLayout as? LTXAnimatableTextLayout)?.lineIndex else { return 0 }
        return index.rects.count(where: { rect.contains(CGPoint(x: rect.midX, y: label.viewRect(fromLayoutRect: $0).midY)) })
    }

    @MainActor func extraSubviewCount(_ label: TextLabelView) -> Int {
        #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
            let handles: [PlatformView] = [label.selectionHandleStart, label.selectionHandleEnd]
        #else
            let handles: [PlatformView] = []
        #endif
        return label.subviews.count(where: { v in !label.attachmentViews.contains(v) && !handles.contains { $0 === v } })
    }

    @MainActor final class WeakBox<Value: AnyObject> { weak var value: Value?; init(_ value: Value) {
        self.value = value
    } }
    @MainActor func evictCoreTextLastTypesetAttributes() {
        _ = CTLineCreateWithAttributedString(NSAttributedString(string: "evict"))
    }

    @MainActor func withoutAttachmentViews(_ text: NSAttributedString) -> NSAttributedString {
        let copy = NSMutableAttributedString(attributedString: text)
        text.enumerateAttribute(.litextAttachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let attachment = value as? TextLabel.Attachment, attachment.view != nil else { return }
            copy.addAttribute(.litextAttachment, value: TextLabel.Attachment(size: attachment.size), range: range)
        }
        return copy
    }

    // MARK: - Stress, timing, and randomness

    extension Duration { var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    } }
    extension Tag { @Tag static var stress: Self }
    extension NSAttributedString.Key { static let testStyle = NSAttributedString.Key("LTXTestStyle") }

    enum StressMode {
        static let environment = ProcessInfo.processInfo.environment
        static let isEnabled = environment["LITEXT_STRESS"].map { !$0.isEmpty && $0 != "0" } ?? false
        static let isFull = environment["LITEXT_STRESS"] == "full"
        static let enabled: ConditionTrait = .enabled(if: isEnabled, "Set LITEXT_STRESS=1 (quick) or LITEXT_STRESS=full to run the stress tests")
        static let fuzzSeed: UInt64 = environment["LITEXT_FUZZ_SEED"].flatMap(UInt64.init) ?? 0x5EED_1A7E
        static func pick<T>(_ standard: T, full: T) -> T {
            isFull ? full : standard
        }

        static func fuzzIterations(_ standard: Int, full: Int) -> Int {
            environment["LITEXT_FUZZ_ITERATIONS"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil } ?? pick(standard, full: full)
        }
    }

    @MainActor @discardableResult
    func withinBudget<T>(_ label: String, seconds budget: Double, sourceLocation: SourceLocation = #_sourceLocation, _ body: () throws -> T) rethrows -> T {
        let start = ContinuousClock().now, result = try body(), seconds = (ContinuousClock().now - start).seconds
        print("[stress] \(label): \(String(format: "%.3f", seconds)) s (budget \(budget) s)")
        #expect(seconds <= budget, "\(label) took \(seconds) s, over its \(budget) s budget", sourceLocation: sourceLocation)
        return result
    }

    /// SplitMix64 RNG, identical on every platform for reproducible fuzz seeds.
    struct SeededGenerator: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) {
            state = seed
        }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    @MainActor struct TextStream {
        private(set) var text = NSMutableAttributedString()
        private var random: SeededGenerator
        private let font = PlatformFont.systemFont(ofSize: 15)
        private let words = ["stream", "of", "text", "Litext", "renders", "quickly", "שלום", "مرحبا", "中文", "👩‍💻", "e\u{301}"]
        init(seed: UInt64) {
            random = SeededGenerator(seed: seed)
        }

        mutating func grow() -> NSAttributedString {
            for _ in 0 ..< Int.random(in: 1 ... 4, using: &random) {
                let roll = Int.random(in: 0 ..< 20, using: &random)
                var attrs: [NSAttributedString.Key: Any] = [.font: font]
                if roll == 0 {
                    attrs[.link] = URL(string: "https://example.com/\(text.length)")!
                }
                if roll == 1 {
                    let a = TextLabel.Attachment(size: CGSize(width: 16, height: 16), view: Bool.random(using: &random) ? PlatformView(frame: .zero) : nil)
                    text.append(a.attributedString(attributes: attrs))
                }
                text.append(NSAttributedString(string: words.randomElement(using: &random)! + (roll == 2 ? "\n" : " "), attributes: attrs))
            }
            return text.copy() as! NSAttributedString
        }

        mutating func restyle() -> NSAttributedString {
            guard text.length > 4 else { return text.copy() as! NSAttributedString }
            let loc = Int.random(in: 0 ..< text.length - 2, using: &random)
            text.addAttribute(.font, value: PlatformFont.boldSystemFont(ofSize: 15), range: NSRange(location: loc, length: min(10, text.length - loc)))
            return text.copy() as! NSAttributedString
        }

        mutating func shrink() -> NSAttributedString {
            guard text.length > 0 else { return text.copy() as! NSAttributedString }
            let len = Int.random(in: 0 ..< text.length, using: &random)
            text.deleteCharacters(in: NSRange(location: len, length: text.length - len))
            return text.copy() as! NSAttributedString
        }

        mutating func restart() -> NSAttributedString {
            text = NSMutableAttributedString(); return grow()
        }
    }

#endif
