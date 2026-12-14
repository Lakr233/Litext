//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

import CoreText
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
    private func hostAndDisplay(_ label: TextLabelView, in window: TestWindow) {
        hostInWindow(label, in: window)
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            label.layoutSubtreeIfNeeded(); window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        #elseif canImport(UIKit)
            window.layoutIfNeeded(); label.layoutIfNeeded(); render(label)
        #endif
    }

    @MainActor
    @Suite("TextLabelView lifetime", .tags(.memory))
    struct LitextViewLifetimeTests {
        private func assertDeallocates(_ build: () -> some AnyObject, afterRelease: () -> Void = {}, sourceLocation: SourceLocation = #_sourceLocation) {
            let box = autoreleasepool { WeakBox(build()) }
            afterRelease()
            #expect(box.value == nil, sourceLocation: sourceLocation)
        }

        @Test func `plain, linked, and delegate-owned labels deallocate`() {
            var weakLayout: WeakBox<TextLabel.Layout>?
            assertDeallocates {
                let l = TextLabelView(); l.attributedText = uniqueText(); l.frame = CGRect(x: 0, y: 0, width: 240, height: 80)
                performLayoutPass(l); render(l); _ = l.intrinsicContentSize; weakLayout = WeakBox(l.textLayout); return l
            }
            #expect(weakLayout?.value == nil)

            var regions: [TextLabel.HighlightRegion] = []
            assertDeallocates {
                let text = uniqueText(); appendLink(to: text)
                let l = makeLaidOutTestLabel(text); render(l); _ = l.layoutRuns(matching: .link); regions = l.highlightRegions; return l
            }
            #expect(!regions.isEmpty)

            var weakDelegate: WeakBox<OwningDelegate>?
            assertDeallocates {
                let d = OwningDelegate(), l = makeLaidOutTestLabel(uniqueText(), selectable: true)
                l.delegate = d; d.label = l; l.selectionRange = NSRange(location: 0, length: 4)
                #expect(d.selectionChanges > 0); weakDelegate = WeakBox(d); return l
            }
            #expect(weakDelegate?.value == nil)

            let label = makeLaidOutTestLabel(uniqueText())
            assertDeallocates { let d = OwningDelegate(); label.delegate = d; return d }
            #expect(label.delegate == nil)
        }

        @Test func `selection layer, attachment views, and window-hosted labels deallocate`() async {
            var weakSelectionLayer: WeakBox<CAShapeLayer>?
            assertDeallocates {
                let l = makeLaidOutTestLabel(uniqueText(), selectable: true)
                l.selectionBackgroundColor = .systemBlue; l.selectionRange = NSRange(location: 0, length: 6)
                performLayoutPass(l); render(l); weakSelectionLayer = l.selectionLayer.map(WeakBox.init); return l
            }
            CATransaction.flush()
            #expect(await waitUntil { weakSelectionLayer?.value == nil })

            let views = (0 ..< 3).map { _ in PlatformView() }
            assertDeallocates {
                let text = uniqueText()
                views.forEach { appendAttachment(to: text, TextLabel.Attachment(size: CGSize(width: 12, height: 12), view: $0)) }
                let l = makeLaidOutTestLabel(text); render(l); #expect(views.allSatisfy { $0.superview === l }); return l
            }
            #expect(views.allSatisfy { $0.superview == nil })

            var weakAtt: WeakBox<TextLabel.Attachment>?, weakView: WeakBox<PlatformView>?
            assertDeallocates {
                let v = PlatformView(), a = TextLabel.Attachment(size: CGSize(width: 18, height: 14), view: v), text = uniqueText()
                appendAttachment(to: text, a); let l = makeLaidOutTestLabel(text); render(l)
                weakAtt = WeakBox(a); weakView = WeakBox(v); return l
            } afterRelease: { evictCoreTextLastTypesetAttributes() }
            #expect(weakAtt?.value == nil && weakView?.value == nil)

            assertDeallocates {
                let w = makeTestWindow(size: CGSize(width: 400, height: 200)), text = uniqueText(); appendLink(to: text)
                let l = TextLabelView(attributedText: text); l.isSelectable = true; l.frame = CGRect(x: 0, y: 0, width: 300, height: 80)
                hostAndDisplay(l, in: w); l.setSelectionRange(NSRange(location: 0, length: 4), presentsMenu: false); l.removeFromSuperview(); return l
            }

            var weakWindow: WeakBox<TestWindow>?
            assertDeallocates {
                let w = makeTestWindow(size: CGSize(width: 400, height: 200)), l = TextLabelView(attributedText: uniqueText())
                l.frame = CGRect(x: 0, y: 0, width: 300, height: 80); hostAndDisplay(l, in: w); weakWindow = WeakBox(w); return l
            }
            #expect(weakWindow?.value == nil)
        }

        @Test(.timeLimit(.minutes(1)))
        func `selection deduplication and pressed highlight fade-outs release labels`() async {
            let other = makeLaidOutTestLabel(uniqueText(), selectable: true)
            assertDeallocates {
                let l = makeLaidOutTestLabel(uniqueText(), selectable: true)
                l.selectionRange = NSRange(location: 0, length: 4); other.selectionRange = NSRange(location: 0, length: 3)
                #expect(l.selectionRange == nil); l.selectionRange = NSRange(location: 0, length: 4); #expect(other.selectionRange == nil); return l
            }
            other.selectionRange = NSRange(location: 0, length: 3); other.selectionRange = nil; other.selectAll()
            #expect(other.selectionRange != nil)

            let weakLabels = autoreleasepool {
                let labels = (0 ..< 20).map { _ in makeLaidOutTestLabel(uniqueText(), selectable: true) }
                labels.forEach { $0.selectionRange = NSRange(location: 0, length: 4) }
                #expect(labels.dropLast().allSatisfy { $0.selectionRange == nil })
                return labels.map(WeakBox.init)
            }
            #expect(weakLabels.allSatisfy { $0.value == nil })

            var activeRegion: TextLabel.HighlightRegion?
            assertDeallocates {
                let text = uniqueText(); appendLink(to: text); let l = makeLaidOutTestLabel(text)
                if let r = l.highlightRegions.first(where: { $0.kind == .link }) {
                    l.addActiveHighlightRegion(r); #expect(r.associatedObject is CALayer); activeRegion = r
                }
                return l
            }
            #expect(activeRegion != nil)

            var weakLayer: WeakBox<CALayer>?
            assertDeallocates {
                let text = uniqueText(); appendLink(to: text); let l = makeLaidOutTestLabel(text)
                if let r = l.highlightRegions.first(where: { $0.kind == .link }) {
                    l.addActiveHighlightRegion(r); weakLayer = (r.associatedObject as? CALayer).map(WeakBox.init)
                }
                l.deactivateHighlightRegion(); #expect(l.pendingHighlightRemovalLayers.count == 1); return l
            }
            await spinMainRunLoop(for: .milliseconds(600))
            #expect(weakLayer?.value == nil)
        }
    }

    #if canImport(AppKit) && !targetEnvironment(macCatalyst)
        @MainActor
        @Suite("TextLabelView lifetime after AppKit interaction", .tags(.memory))
        struct LitextAppKitInteractionLifetimeTests {
            enum Scenario: String, CaseIterable, Sendable, CustomTestStringConvertible {
                case dragSelect, multiClick, linkFadeOut, midPressDrop, firstResponderCopy, deferredAfterSwap
                var testDescription: String {
                    rawValue
                }
            }

            private func textPoint(_ label: TextLabelView, x: CGFloat) -> CGPoint {
                let r = label.textLayout.viewRect(fromLayoutRect: label.textLayout.rects(for: NSRange(location: 0, length: 1)).first ?? .zero)
                return label.convert(CGPoint(x: x, y: r.midY), to: nil)
            }

            private func linkPoint(_ label: TextLabelView) throws -> CGPoint {
                let r = try label.textLayout.viewRect(fromLayoutRect: #require(label.layoutRuns(matching: .link).first).rect)
                return label.convert(CGPoint(x: r.midX, y: r.midY), to: nil)
            }

            @Test(arguments: Scenario.allCases)
            func `AppKit interaction leaves nothing holding the label`(scenario: Scenario) async throws {
                let refs: (label: WeakBox<TextLabelView>, window: WeakBox<NSWindow>) = try autoreleasepool {
                    let window = makeTestWindow(size: CGSize(width: 400, height: 200)), text = uniqueText("Interaction", length: 80)
                    appendLink(to: text, "pressable")
                    let label = TextLabelView(attributedText: text); label.isSelectable = true; label.frame = CGRect(x: 0, y: 0, width: 400, height: 200)
                    hostAndDisplay(label, in: window)
                    let recorder = OwningDelegate(); label.delegate = recorder

                    switch scenario {
                    case .dragSelect:
                        let s = textPoint(label, x: 2), e = textPoint(label, x: 120)
                        try label.mouseDown(with: mouseEvent(.leftMouseDown, windowPoint: s, window: window))
                        try label.mouseDragged(with: mouseEvent(.leftMouseDragged, windowPoint: e, window: window))
                        try label.mouseUp(with: mouseEvent(.leftMouseUp, windowPoint: e, window: window))
                        #expect(label.selectionRange != nil)
                    case .multiClick:
                        let p = textPoint(label, x: 20)
                        for c in 1 ... 3 {
                            try label.mouseDown(with: mouseEvent(.leftMouseDown, windowPoint: p, window: window, clickCount: c))
                            try label.mouseUp(with: mouseEvent(.leftMouseUp, windowPoint: p, window: window, clickCount: c))
                        }
                        #expect(label.selectionRange != nil)
                    case .linkFadeOut:
                        let p = try linkPoint(label)
                        try label.mouseDown(with: mouseEvent(.leftMouseDown, windowPoint: p, window: window))
                        #expect(label.activeHighlightRegion != nil)
                        try label.mouseUp(with: mouseEvent(.leftMouseUp, windowPoint: p, window: window))
                        #expect(label.pendingHighlightRemovalLayers.count == 1)
                    case .midPressDrop:
                        try label.mouseDown(with: mouseEvent(.leftMouseDown, windowPoint: textPoint(label, x: 10), window: window))
                        #expect(label.isInteractionInProgress)
                    case .firstResponderCopy:
                        #expect(window.makeFirstResponder(label)); label.selectAll(); label.copy(nil); #expect(window.firstResponder === label)
                    case .deferredAfterSwap:
                        let p = try linkPoint(label)
                        try label.mouseDown(with: mouseEvent(.leftMouseDown, windowPoint: p, window: window))
                        try label.mouseUp(with: mouseEvent(.leftMouseUp, windowPoint: p, window: window))
                        try label.mouseDown(with: mouseEvent(.leftMouseDown, windowPoint: p, window: window, clickCount: 2))
                        label.attributedText = uniqueText()
                    }
                    label.removeFromSuperview()
                    return (WeakBox(label), WeakBox(window))
                }
                #expect(refs.label.value == nil)
                if [.dragSelect, .multiClick, .linkFadeOut, .deferredAfterSwap].contains(scenario) {
                    await spinMainRunLoop(for: .milliseconds(600))
                    #expect(refs.label.value == nil)
                }
                if scenario == .deferredAfterSwap {
                    #expect(refs.window.value == nil)
                }
            }
        }
    #endif

    #if canImport(UIKit)
        @MainActor
        @Suite("TextLabelView lifetime after UIKit interaction", .tags(.memory))
        struct LitextUIKitInteractionLifetimeTests {
            private func runInteraction(_ interact: (TextLabelView) -> Void) -> WeakBox<TextLabelView> {
                autoreleasepool {
                    let text = uniqueText("Interaction", length: 80); appendLink(to: text, "pressable")
                    let label = makeLaidOutTestLabel(text, size: CGSize(width: 400, height: 200), selectable: true); render(label)
                    let recorder = OwningDelegate(); label.delegate = recorder
                    interact(label)
                    return WeakBox(label)
                }
            }

            @Test func `UIKit interactions release the label and handles`() async {
                let sel = runInteraction { $0.selectionRange = NSRange(location: 0, length: 5); $0.selectAll(); #expect($0.selectionRange != nil) }
                #expect(sel.value == nil)

                let dbl = runInteraction {
                    $0.setInteractionStateToBegin(initialLocation: CGPoint(x: 10, y: 10))
                    $0.bumpClickCountIfWithinTimeGap(); $0.bumpClickCountIfWithinTimeGap()
                    #expect($0.interactionState.clickCount == 2); $0.selectWordAtIndex(2); #expect($0.selectionRange != nil)
                }
                #expect(await waitUntil { dbl.value == nil })

                let link = runInteraction { $0.highlightRegions.first { $0.kind == .link }.map($0.addActiveHighlightRegion); $0.deactivateHighlightRegion() }
                #expect(link.value == nil)
                await spinMainRunLoop(for: .milliseconds(600))
                #expect(link.value == nil)

                #if !targetEnvironment(macCatalyst) && !os(tvOS)
                    var weakHandle: WeakBox<SelectionHandle>?
                    let drag = runInteraction {
                        $0.selectionRange = NSRange(location: 0, length: 5)
                        $0.selectionHandleDidBeginDrag(.end); $0.selectionHandleDidEndDrag(.end)
                        weakHandle = $0.selectionHandleStart.map(WeakBox.init); #expect($0.selectedPlainText()?.isEmpty == false)
                    }
                    #expect(await waitUntil { drag.value == nil } && weakHandle?.value == nil)
                #endif
            }
        }
    #endif

#endif
