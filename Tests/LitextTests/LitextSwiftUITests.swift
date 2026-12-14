//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

@testable import Litext
import SwiftUI
import Testing

#if canImport(UIKit) && !os(watchOS)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

#if !os(watchOS)
    @MainActor
    @Suite("SwiftUI lifetime", .tags(.memory))
    struct LitextSwiftUILifetimeTests {
        private struct Host: View {
            let text: NSAttributedString
            var body: some View {
                VStack { TextLabel(attributedString: text).selectable().onTapLink { _ in }.onSelectionChange { _ in } }.frame(width: 320)
            }
        }

        private func hostAndTearDown(_ body: (TextLabelView) -> Void) throws -> (label: WeakBox<TextLabelView>, coordinator: WeakBox<TextLabel.Coordinator>) {
            try autoreleasepool {
                let text = uniqueText("Hosted", length: 60); appendLink(to: text)
                let window = makeTestWindow(size: CGSize(width: 400, height: 300)), rootView: PlatformView
                #if canImport(UIKit)
                    let vc = UIHostingController(rootView: Host(text: text))
                    window.rootViewController = vc; window.isHidden = false; vc.view.frame = window.bounds; vc.view.layoutIfNeeded(); rootView = vc.view
                #elseif canImport(AppKit)
                    let hv = NSHostingView(rootView: Host(text: text))
                    hv.frame = CGRect(x: 0, y: 0, width: 400, height: 200); window.contentView = hv; hv.layoutSubtreeIfNeeded(); rootView = hv
                #endif
                let label = try #require(findTextLabelView(in: rootView)), coord = try #require(label.delegate as? TextLabel.Coordinator)
                body(label)
                #if canImport(UIKit)
                    window.rootViewController = nil; window.isHidden = true
                #elseif canImport(AppKit)
                    window.contentView = nil
                #endif
                return (WeakBox(label), WeakBox(coord))
            }
        }

        @Test func `hosted views, coordinators, and deferred flushes deallocate`() async throws {
            let plain = try hostAndTearDown { #expect($0.attributedText.length > 0 && $0.isSelectable) }
            #expect(await waitUntil { plain.label.value == nil && plain.coordinator.value == nil })

            let deferred = try hostAndTearDown { label in
                label.selectionRange = NSRange(location: 0, length: 6)
                if let c = label.delegate as? TextLabel.Coordinator {
                    c.isApplyingUpdate = true; label.selectionRange = NSRange(location: 0, length: 3); c.isApplyingUpdate = false
                }
            }
            #expect(await waitUntil { deferred.label.value == nil && deferred.coordinator.value == nil })

            var reports = 0
            let label = makeLaidOutTestLabel(uniqueText(), selectable: true)
            let weakCoord = autoreleasepool { () -> WeakBox<TextLabel.Coordinator> in
                let c = TextLabel.Coordinator(onTapLink: nil) { _ in reports += 1 }
                label.delegate = c; c.isApplyingUpdate = true; label.selectionRange = NSRange(location: 0, length: 4); c.isApplyingUpdate = false
                return WeakBox(c)
            }
            #expect(weakCoord.value == nil)
            await yieldToMainActor(times: 20)
            #expect(reports == 0)

            let coord = TextLabel.Coordinator(onTapLink: nil, onSelectionChange: nil)
            let weakLabel = autoreleasepool { () -> WeakBox<TextLabelView> in
                let l = makeLaidOutTestLabel(uniqueText(), selectable: true); l.delegate = coord; l.selectionRange = NSRange(location: 0, length: 4); return WeakBox(l)
            }
            #expect(weakLabel.value == nil)
        }
    }

    @MainActor
    @Suite("SwiftUI coordinator")
    struct LitextSwiftUICoordinatorTests {
        private func makePair() -> (TextLabelView, TextLabel.Coordinator, () -> [String?]) {
            var values: [String?] = []
            let coord = TextLabel.Coordinator(onTapLink: nil) { values.append($0) }
            let label = TextLabelView(attributedText: testText("Hello world")); label.isSelectable = true; label.delegate = coord
            return (label, coord, { values })
        }

        @Test func `sync, deferred, superseded selection reports, and attachment tap routing`() async throws {
            let (l1, c1, v1) = makePair()
            withExtendedLifetime(c1) {
                l1.selectionRange = NSRange(location: 0, length: 5)
                #expect(v1() == ["Hello"])
            }

            let (l2, c2, v2) = makePair()
            c2.isApplyingUpdate = true; l2.selectionRange = NSRange(location: 0, length: 5); l2.selectionRange = nil; c2.isApplyingUpdate = false
            #expect(v2().isEmpty); await yieldToMainActor(); #expect(v2() == [nil])

            let (l3, c3, v3) = makePair()
            c3.isApplyingUpdate = true; l3.selectionRange = NSRange(location: 0, length: 5); c3.isApplyingUpdate = false; l3.selectionRange = NSRange(location: 6, length: 5)
            #expect(v3() == ["world"]); await yieldToMainActor(times: 20); #expect(v3().first == "world" && !v3().contains("Hello"))

            let url = try #require(URL(string: "https://example.com/attachment")), att = TextLabel.Attachment(size: CGSize(width: 10, height: 10))
            let region = TextLabel.HighlightRegion(kind: .attachment, attributes: [.litextAttachment: att, .link: url], stringRange: NSRange(location: 0, length: 1))
            var links: [URL] = [], atts: [TextLabel.Attachment] = []
            let coord = TextLabel.Coordinator(onTapLink: { links.append($0) }, onSelectionChange: nil), label = TextLabelView(attributedText: testText("Hello world"))
            coord.onTapAttachment = { atts.append($0) }
            coord.textLabelView(label, didTapHighlightRegion: region, at: .zero)
            #expect(atts.count == 1 && atts.first === att && links.isEmpty)
            coord.onTapAttachment = nil
            coord.textLabelView(label, didTapHighlightRegion: region, at: .zero)
            #expect(atts.count == 1 && links == [url])
        }
    }
#endif
