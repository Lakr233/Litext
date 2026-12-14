//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreGraphics
import CoreText
import Foundation
@testable import Litext
import Testing

#if canImport(UIKit) && !os(watchOS)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

extension Tag {
    @Tag static var memory: Self
    @Tag static var smoke: Self
}

@MainActor
func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock().now.advanced(by: timeout)
    while !condition() {
        guard ContinuousClock().now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

/// Evicts CoreText's per-thread cache of the last typeset string's attributes.
func evictCoreTextLastTypesetAttributes() {
    _ = CTLineCreateWithAttributedString(NSAttributedString(string: "evict"))
}

@MainActor
func yieldToMainActor(times: Int = 10) async {
    for _ in 0 ..< times {
        await Task.yield()
    }
}

@MainActor
func spinMainRunLoop(for duration: Duration) async {
    try? await Task.sleep(for: duration)
}

@MainActor
final class WeakBox<Value: AnyObject> {
    weak var value: Value?
    init(_ value: Value) {
        self.value = value
    }
}

final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) {
        self.value = value
    }

    func withLock<R>(_ body: (inout Value) -> R) -> R {
        lock.withLock { body(&value) }
    }

    func take<Wrapped>() -> Wrapped? where Value == Wrapped? {
        withLock { defer { $0 = nil }; return $0 }
    }
}

func seconds(of duration: Duration) -> Double {
    Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension CGRect {
    var isFiniteRect: Bool {
        origin.x.isFinite && origin.y.isFinite && size.width.isFinite && size.height.isFinite
    }

    var isCleanFinite: Bool {
        isFiniteRect && size.width >= 0 && size.height >= 0
    }

    func horizontalOverlap(with other: CGRect) -> CGFloat {
        min(maxX, other.maxX) - max(minX, other.minX)
    }

    func isInside(_ c: CGRect, tolerance t: CGFloat) -> Bool {
        minX >= c.minX - t && maxX <= c.maxX + t && minY >= c.minY - t && maxY <= c.maxY + t
    }

    func isApproximatelyEqual(to o: CGRect, tolerance t: CGFloat = 0.01) -> Bool {
        abs(minX - o.minX) <= t && abs(maxX - o.maxX) <= t && abs(minY - o.minY) <= t && abs(maxY - o.maxY) <= t
    }
}

extension CGSize {
    var isFiniteSize: Bool {
        width.isFinite && height.isFinite
    }

    var isCleanFinite: Bool {
        isFiniteSize && width >= 0 && height >= 0
    }
}

func unionRect(_ rects: [CGRect]) -> CGRect {
    rects.reduce(.null) { $0.union($1) }
}

func makeBitmapContext(width: Int = 64, height: Int = 64, alphaInfo: CGImageAlphaInfo = .premultipliedFirst) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: alphaInfo.rawValue)!
}

@MainActor
func inkedPixels(viewSize: CGSize = CGSize(width: 200, height: 100), _ body: (CGContext) -> Void) -> Int {
    let w = Int(viewSize.width), h = Int(viewSize.height)
    let ctx = makeBitmapContext(width: w, height: h)
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: 1, y: -1)
    body(ctx)
    guard let data = ctx.data else { return 0 }
    let bytes = data.bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * h)
    return (0 ..< h).reduce(0) { sum, r in sum + (0 ..< w).count { bytes[r * ctx.bytesPerRow + $0 * 4] != 0 } }
}

@MainActor
func testText(_ string: String, size: CGFloat = 16, font: PlatformFont? = nil, style: NSParagraphStyle? = nil) -> NSAttributedString {
    var attrs: [NSAttributedString.Key: Any] = [.font: font ?? PlatformFont.systemFont(ofSize: size)]
    if let style {
        attrs[.paragraphStyle] = style
    }
    return NSAttributedString(string: string, attributes: attrs)
}

@MainActor
func testLinkedText(_ prefix: String = "", link: String, url: String = "https://example.com", suffix: String = "", size: CGFloat = 16) -> NSAttributedString {
    let font = PlatformFont.systemFont(ofSize: size)
    let text = NSMutableAttributedString(string: prefix, attributes: [.font: font])
    text.append(NSAttributedString(string: link, attributes: [.font: font, .link: URL(string: url)!]))
    text.append(NSAttributedString(string: suffix, attributes: [.font: font]))
    return text
}

@MainActor
func uniqueText(_ prefix: String = "Memory", length: Int = 0) -> NSMutableAttributedString {
    var string = "\(prefix) \(UUID().uuidString)"
    while string.count < length {
        string += " lorem ipsum dolor sit amet"
    }
    return NSMutableAttributedString(string: string, attributes: [.font: PlatformFont.systemFont(ofSize: 16)])
}

@MainActor
func appendLink(to text: NSMutableAttributedString, _ title: String = "link") {
    text.append(NSAttributedString(string: " \(title)", attributes: [.font: PlatformFont.systemFont(ofSize: 16), .link: URL(string: "https://example.com/\(UUID().uuidString)")!]))
}

@MainActor
func appendAttachment(to text: NSMutableAttributedString, _ attachment: TextLabel.Attachment) {
    let attrs: [NSAttributedString.Key: Any] = [.font: PlatformFont.systemFont(ofSize: 16)]
    text.append(NSAttributedString(string: " ", attributes: attrs))
    text.append(attachment.attributedString(attributes: attrs))
}

@MainActor
func leadingFont(size: CGFloat) -> CTFont {
    for name in ["HiraginoSans-W3", "Geneva", "ArialMT"] {
        let font = CTFontCreateWithName(name as CFString, size, nil)
        if CTFontCopyPostScriptName(font) as String == name, CTFontGetLeading(font) > 0 {
            return font
        }
    }
    return PlatformFont.systemFont(ofSize: size) as CTFont
}

final class ComputedTestAttachment: TextLabel.Attachment {
    var dynamicSize: CGSize
    init(width: CGFloat, height: CGFloat) {
        dynamicSize = CGSize(width: width, height: height); super.init()
    }

    override var size: CGSize {
        get { dynamicSize } set { dynamicSize = newValue }
    }
}

@MainActor
func makeTestLayout(_ text: NSAttributedString, width: CGFloat = 320, height: CGFloat = 200, updateHighlights: Bool = false) -> TextLabel.Layout {
    let layout = TextLabel.Layout(attributedString: text)
    layout.containerSize = CGSize(width: width, height: height)
    if updateHighlights {
        layout.updateHighlightRegions()
    }
    return layout
}

@MainActor
func storedProperty(_ object: Any, _ name: String) -> Any? {
    var mirror: Mirror? = Mirror(reflecting: object)
    while let current = mirror {
        if let child = current.children.first(where: { $0.label == name }) {
            return child.value
        }
        mirror = current.superclassMirror
    }
    return nil
}

@MainActor
func measurementHistoryCount(_ layout: TextLabel.Layout) throws -> Int {
    try Mirror(reflecting: #require(storedProperty(layout, "suggestedSizeHistory"))).children.count
}

@MainActor
func layoutFramesetter(_ layout: TextLabel.Layout) throws -> CTFramesetter {
    let optional = try #require(storedProperty(layout, "cachedFramesetter"))
    return try #require(Mirror(reflecting: optional).children.first?.value) as! CTFramesetter
}

@MainActor
func layoutLines(_ layout: TextLabel.Layout) -> [CTLine] {
    (storedProperty(layout, "lines") as? [CTLine]?)?.flatMap(\.self) ?? []
}

@MainActor
func runMetricsRetainCount(_ attachment: TextLabel.Attachment) throws -> CFIndex {
    try CFGetRetainCount(#require(storedProperty(attachment, "runMetrics")) as AnyObject)
}

#if !os(watchOS)
    #if canImport(UIKit)
        typealias TestWindow = UIWindow
    #elseif canImport(AppKit)
        typealias TestWindow = NSWindow
    #endif

    @MainActor
    func makeTestWindow(size: CGSize = CGSize(width: 600, height: 400)) -> TestWindow {
        #if canImport(UIKit)
            return UIWindow(frame: CGRect(origin: .zero, size: size))
        #elseif canImport(AppKit)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            return window
        #endif
    }

    @MainActor
    func hostInWindow(_ view: PlatformView, in window: TestWindow) {
        #if canImport(UIKit)
            window.addSubview(view)
        #elseif canImport(AppKit)
            window.contentView?.addSubview(view)
        #endif
    }

    @MainActor
    func makeLaidOutTestLabel(_ text: NSAttributedString, size: CGSize = CGSize(width: 320, height: 120), selectable: Bool = false) -> TextLabelView {
        let label = TextLabelView(attributedText: text)
        label.isSelectable = selectable
        label.frame = CGRect(origin: .zero, size: size)
        performLayoutPass(label)
        return label
    }

    @MainActor
    func makeSelectableCells(_ texts: [String], frames: [CGRect]? = nil, in window: TestWindow, size: CGFloat = 16) -> [TextLabelView] {
        texts.enumerated().map { index, string in
            let label = TextLabelView(attributedText: testText(string, size: size))
            label.isSelectable = true
            label.frame = frames?[index] ?? CGRect(x: 20, y: 20 + CGFloat(index) * 50, width: 320, height: 40)
            hostInWindow(label, in: window)
            performLayoutPass(label)
            return label
        }
    }

    @MainActor
    func performLayoutPass(_ label: TextLabelView) {
        #if canImport(UIKit)
            label.setNeedsLayout(); label.layoutIfNeeded()
        #elseif canImport(AppKit)
            label.needsLayout = true; label.layout()
        #endif
    }

    @MainActor
    func render(_ label: TextLabelView) {
        #if canImport(UIKit)
            _ = UIGraphicsImageRenderer(bounds: label.bounds).image { _ in label.draw(label.bounds) }
        #elseif canImport(AppKit)
            guard let rep = label.bitmapImageRepForCachingDisplay(in: label.bounds) else { return }
            label.cacheDisplay(in: label.bounds, to: rep)
        #endif
    }

    @MainActor
    func drawView(_ view: TextLabelView, rect: CGRect, into context: CGContext = makeBitmapContext(width: 32, height: 32)) {
        #if canImport(UIKit)
            UIGraphicsPushContext(context); view.draw(rect); UIGraphicsPopContext()
        #elseif canImport(AppKit)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            view.draw(rect)
            NSGraphicsContext.restoreGraphicsState()
        #endif
    }

    @MainActor
    func sublayerCount(_ label: TextLabelView) -> Int {
        label.backingLayer?.sublayers?.count ?? 0
    }

    @MainActor
    func findTextLabelView(in view: PlatformView) -> TextLabelView? {
        view as? TextLabelView ?? view.subviews.lazy.compactMap(findTextLabelView).first
    }

    @MainActor
    func characterCenter(at index: Int, in label: TextLabelView) -> CGPoint? {
        guard let rect = label.textLayout.rects(for: NSRange(location: index, length: 1)).first else { return nil }
        let v = label.viewRect(fromLayoutRect: rect)
        return CGPoint(x: v.midX, y: v.midY)
    }

    @MainActor
    final class OwningDelegate: TextLabelViewDelegate {
        var label: TextLabelView?
        var selectionChanges = 0
        func textLabelView(_: TextLabelView, didChangeSelection _: NSRange?) {
            selectionChanges += 1
        }
    }

    @MainActor
    final class TapRecorderDelegate: TextLabelViewDelegate {
        var tappedRegions: [TextLabel.HighlightRegion] = []
        var tapCount: Int {
            tappedRegions.count
        }

        func textLabelView(_: TextLabelView, didTapHighlightRegion region: TextLabel.HighlightRegion, at _: CGPoint) {
            tappedRegions.append(region)
        }
    }

    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        @MainActor
        func mouseEvent(_ type: NSEvent.EventType, windowPoint: CGPoint, window: NSWindow?, clickCount: Int = 1, modifierFlags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: windowPoint, modifierFlags: modifierFlags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1))
        }

        @MainActor
        func mouseEvent(_ type: NSEvent.EventType, at viewPoint: CGPoint, in view: NSView, window: NSWindow? = nil, clickCount: Int = 1, modifierFlags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try mouseEvent(type, windowPoint: view.convert(viewPoint, to: nil), window: window ?? view.window, clickCount: clickCount, modifierFlags: modifierFlags)
        }

        @MainActor
        func keyEvent(characters: String, modifierFlags: NSEvent.ModifierFlags = [], keyCode: UInt16 = 0, window: NSWindow? = nil) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifierFlags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
        }
    #endif
#endif

func physicalFootprint() -> UInt64? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : nil
}
