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

#if !os(watchOS)

    @MainActor
    private func attachmentString(_ index: Int, withViews: Bool) -> (string: NSAttributedString, attachments: [WeakBox<TextLabel.Attachment>], width: Double) {
        let font = PlatformFont.systemFont(ofSize: 14), result = NSMutableAttributedString(attributedString: testText("item \(index) ", font: font))
        let side = CGFloat(10 + index % 7)
        let attachments: [TextLabel.Attachment] = [TextLabel.Attachment(size: CGSize(width: 20, height: 12)), ComputedTestAttachment(width: side, height: side), TextLabel.Attachment(size: CGSize(width: 22, height: 12))]
        attachments[2].descent = 3
        for a in attachments {
            if withViews {
                a.view = PlatformView(frame: .zero)
            }
            result.append(a.attributedString(attributes: [.font: font]))
        }
        return (result, attachments.map(WeakBox.init), attachments.reduce(0) { $0 + Double($1.size.width) })
    }

    @Suite(.tags(.stress), StressMode.enabled, .serialized)
    @MainActor
    struct StressOffMainReleaseTests {
        @Test func `thousands of strings are released concurrently on background threads`() async {
            let count = StressMode.pick(4000, full: 40000)
            var strings: [NSAttributedString?] = [], attachments: [WeakBox<TextLabel.Attachment>] = []
            for i in 0 ..< count {
                let made = attachmentString(i, withViews: i.isMultiple(of: 4))
                _ = TextLabel.Layout(attributedString: made.string).sizeThatFits(CGSize(width: 300, height: 0))
                strings.append(made.string); attachments.append(contentsOf: made.attachments)
            }
            let shared = Locked(strings); strings.removeAll()
            await Task.detached {
                DispatchQueue.concurrentPerform(iterations: count) { i in
                    autoreleasepool {
                        if let s = shared.withLock({ a -> NSAttributedString? in defer { a[i] = nil }; return a[i] }) {
                            _ = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(s), nil, nil, nil)
                        }
                        evictCoreTextLastTypesetAttributes()
                    }
                }
            }.value
            evictCoreTextLastTypesetAttributes()
            #expect(await waitUntil(timeout: .seconds(10)) { attachments.allSatisfy { $0.value == nil } })
        }

        @Test func `a string typeset on many threads at once measures the same everywhere and is released`() async {
            let (shared, attachments, attWidth) = { let m = attachmentString(7, withViews: true); return (Locked<NSAttributedString?>(m.string), m.attachments, m.width) }()
            let expected = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(testText("item 7 ", size: 14)), nil, nil, nil) + attWidth
            let rounds = StressMode.pick(2000, full: 20000), mismatches = Locked(0)
            await Task.detached {
                DispatchQueue.concurrentPerform(iterations: rounds) { _ in
                    autoreleasepool {
                        guard let s = shared.withLock({ $0 }) else { return }
                        let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(s), CFRange(), CGPath(rect: CGRect(x: 0, y: 0, width: 1000, height: 100), transform: nil), nil)
                        let w = (CTFrameGetLines(frame) as? [CTLine])?.first.map { CTLineGetTypographicBounds($0, nil, nil, nil) } ?? 0
                        if abs(w - expected) > 0.5 {
                            mismatches.withLock { $0 += 1 }
                        }
                        evictCoreTextLastTypesetAttributes()
                    }
                }
                _ = shared.take()
            }.value
            #expect(mismatches.withLock { $0 } == 0)
            evictCoreTextLastTypesetAttributes()
            #expect(await waitUntil { attachments.allSatisfy { $0.value == nil } })
        }

        @Test func `a cache cleared on a background queue while a label keeps showing its strings`() async {
            let cache = Locked<[Int: NSAttributedString]>([:]), stop = Locked(false), clears = Locked(0)
            let clearer = Task.detached {
                while !stop.withLock({ $0 }) {
                    autoreleasepool { _ = cache.withLock { c in defer { c.removeAll() }; return c }.count; evictCoreTextLastTypesetAttributes() }
                    clears.withLock { $0 += 1 }
                    try? await Task.sleep(for: .microseconds(200))
                }
            }
            let label = TextLabelView(); label.frame = CGRect(x: 0, y: 0, width: 320, height: 200); label.preferredMaxLayoutWidth = 320
            var attachments: [WeakBox<TextLabel.Attachment>] = []
            for r in 0 ..< StressMode.pick(300, full: 3000) {
                let made = attachmentString(r, withViews: r.isMultiple(of: 3))
                attachments.append(contentsOf: made.attachments)
                cache.withLock { $0[r] = made.string }
                label.attributedText = made.string; _ = label.intrinsicContentSize; performLayoutPass(label)
                if r.isMultiple(of: 20) {
                    await Task.yield()
                }
            }
            label.attributedText = NSAttributedString(); _ = label.intrinsicContentSize; performLayoutPass(label)
            stop.withLock { $0 = true }; await clearer.value; cache.withLock { $0.removeAll() }
            #expect(clears.withLock { $0 } > 0)
            evictCoreTextLastTypesetAttributes()
            #expect(await waitUntil(timeout: .seconds(10)) { attachments.allSatisfy { $0.value == nil } })
        }

        @Test func `a resized attachment measures its new size when typeset and released off the main thread`() async {
            for r in 0 ..< StressMode.pick(1000, full: 10000) {
                let att = TextLabel.Attachment(size: CGSize(width: 10, height: 10))
                let shared = Locked<NSAttributedString?>(att.attributedString())
                att.size = CGSize(width: CGFloat(r % 50 + 1), height: 10)
                let expected = Double(att.size.width)
                let width = await Task.detached {
                    autoreleasepool { defer { evictCoreTextLastTypesetAttributes() }; return shared.take().map { CTLineGetTypographicBounds(CTLineCreateWithAttributedString($0), nil, nil, nil) } }
                }.value
                #expect(width == expected, "round \(r)")
            }
        }
    }

#endif
