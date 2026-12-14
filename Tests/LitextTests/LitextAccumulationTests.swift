//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

@testable import Litext
import QuartzCore
import Testing

#if canImport(UIKit) && !os(watchOS)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

#if !os(watchOS)
    @MainActor
    @Suite("Repeated updates", .tags(.memory))
    struct LitextAccumulationTests {
        enum Content: String, CaseIterable, CustomTestStringConvertible {
            case plain, links, newAttachments, sharedAttachments, linksAndNewAttachments
            var testDescription: String {
                rawValue
            }
        }

        private func shapeSublayerCount(_ label: TextLabelView) -> Int {
            label.backingLayer?.sublayers?.count { $0 is CAShapeLayer } ?? 0
        }

        @Test(arguments: Content.allCases)
        func `500 reassignments leave the state the last string needs`(content: Content) async throws {
            let sharedViews = (0 ..< 4).map { _ in PlatformView() }
            let sharedAttachments = sharedViews.map { TextLabel.Attachment(size: CGSize(width: 14, height: 14), view: $0) }
            var createdViews: [PlatformView] = []
            let label = makeLaidOutTestLabel(uniqueText(), size: CGSize(width: 360, height: 200), selectable: true)
            #if canImport(UIKit) && !os(tvOS)
                // The selections below make the label's input proxy, which stays; count it from the start.
                label.installDeferredInteractions()
            #endif
            let baseSubviews = label.subviews.count, baseSublayers = sublayerCount(label)

            var lastText = NSAttributedString()
            for i in 0 ..< 500 {
                autoreleasepool {
                    let text = uniqueText("Update \(i)", length: 60), count = i % 4
                    switch content {
                    case .plain: break
                    case .links: (0 ... count).forEach { _ in appendLink(to: text) }
                    case .newAttachments, .linksAndNewAttachments:
                        for _ in 0 ... count {
                            let v = PlatformView(); createdViews.append(v)
                            appendAttachment(to: text, TextLabel.Attachment(size: CGSize(width: 14, height: 14), view: v))
                            if content == .linksAndNewAttachments {
                                appendLink(to: text)
                            }
                        }
                    case .sharedAttachments: sharedAttachments.prefix(count + 1).forEach { appendAttachment(to: text, $0) }
                    }
                    lastText = text; label.attributedText = text; performLayoutPass(label); _ = label.intrinsicContentSize
                    label.highlightRegions.first { $0.kind == .link }.map(label.addActiveHighlightRegion)
                    if i.isMultiple(of: 3) {
                        label.selectAll()
                    }
                    if i.isMultiple(of: 50) {
                        render(label)
                    }
                }
            }
            #expect(label.pendingHighlightRemovalLayers.count <= 1 && shapeSublayerCount(label) <= 3)

            label.clearSelection(); label.deactivateHighlightRegion()
            await spinMainRunLoop(for: .milliseconds(600)); performLayoutPass(label)

            var expectedLinks = 0, expectedViews: [PlatformView] = []
            lastText.enumerateAttributes(in: NSRange(location: 0, length: lastText.length)) { attrs, _, _ in
                if attrs[.link] != nil {
                    expectedLinks += 1
                }
                if let v = (attrs[.litextAttachment] as? TextLabel.Attachment)?.view {
                    expectedViews.append(v)
                }
            }
            #expect(label.highlightRegions.count == expectedLinks + expectedViews.count && label.attachmentViews == Set(expectedViews))
            #expect(label.subviews.count == baseSubviews + expectedViews.count && shapeSublayerCount(label) == 0)
            #expect(sublayerCount(label) <= baseSublayers + expectedViews.count + 1 && label.pendingHighlightRemovalLayers.isEmpty && label.selectionLayer == nil)
            #expect(try measurementHistoryCount(label.textLayout) <= 4)
            let shown = Set(expectedViews.map(ObjectIdentifier.init))
            #expect((createdViews + sharedViews).allSatisfy { $0.superview == nil || shown.contains(ObjectIdentifier($0)) })
        }

        @Test func `Views of dropped attachments deallocate after repeated updates`() async {
            let label = makeLaidOutTestLabel(uniqueText())
            let weakViews = (0 ..< 100).map { _ in
                autoreleasepool { () -> WeakBox<PlatformView> in
                    let v = PlatformView(), text = uniqueText()
                    appendAttachment(to: text, TextLabel.Attachment(size: CGSize(width: 10, height: 10), view: v))
                    label.attributedText = text; performLayoutPass(label); return WeakBox(v)
                }
            }
            label.attributedText = uniqueText(); performLayoutPass(label)
            #expect(label.subviews.allSatisfy { v in !weakViews.contains { $0.value === v } })
            #expect(await waitUntil { weakViews.allSatisfy { $0.value == nil } })
        }
    }

    @MainActor
    @Suite("Footprint smoke test", .tags(.memory, .smoke))
    struct LitextFootprintSmokeTests {
        private func createUseAndDrop(count: Int, sampleAt: Int? = nil) -> WeakBox<TextLabelView>? {
            var sample: WeakBox<TextLabelView>?
            for i in 0 ..< count {
                autoreleasepool {
                    let owner = OwningDelegate(), text = uniqueText("Smoke", length: 4000); appendLink(to: text)
                    let l = makeLaidOutTestLabel(text, size: CGSize(width: 300, height: 400), selectable: true)
                    l.delegate = owner; owner.label = l; l.selectionRange = NSRange(location: 0, length: 40)
                    _ = l.intrinsicContentSize; render(l)
                    if i == sampleAt {
                        sample = WeakBox(l)
                    }
                }
                CATransaction.flush()
            }
            return sample
        }

        @Test func `Creating, using and dropping 1,000 labels does not grow the footprint`() throws {
            _ = createUseAndDrop(count: 100)
            let before = try #require(physicalFootprint()), sample = createUseAndDrop(count: 1000, sampleAt: 500), after = try #require(physicalFootprint())
            let growth = after > before ? after - before : 0
            #expect(sample?.value == nil && growth < 20 * 1024 * 1024, "Footprint grew by \(growth / 1024) KB")
        }
    }
#endif
