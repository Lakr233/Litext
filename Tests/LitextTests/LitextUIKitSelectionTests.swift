//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)

    @testable import Litext
    import Testing
    import UIKit

    @MainActor
    private func makeVisibleUIKitWindow() -> UIWindow {
        let window = makeTestWindow(size: CGSize(width: 400, height: 600))
        window.isHidden = false
        return window
    }

    @MainActor
    struct SelectionHandleGrabTests {
        private func makeLabel(y: CGFloat = 100, in superview: UIView? = nil) -> TextLabelView {
            let label = TextLabelView(attributedText: testText("Hello Litext, a label with two lines of selectable text in it."))
            label.isSelectable = true
            label.preferredMaxLayoutWidth = 300
            label.frame = CGRect(origin: CGPoint(x: 40, y: y), size: label.intrinsicContentSize)
            superview?.addSubview(label)
            label.layoutIfNeeded()
            return label
        }

        private func grabRecognizers(on window: UIWindow) -> [UIGestureRecognizer] {
            (window.gestureRecognizers ?? []).filter { $0.delegate is SelectionHandleGrabGesture }
        }

        private func knobCenter(_ kind: SelectionHandle.Kind, of label: TextLabelView) -> CGPoint {
            #if !os(visionOS)
                if let handle = label.displayedSelectionHandle(kind) {
                    let rect = handle.convert(handle.bounds, to: nil)
                    return CGPoint(x: rect.midX, y: kind == .start ? rect.minY - 10 : rect.maxY + 10)
                }
            #endif
            let frame = label.selectionHandle(kind).frame
            let y = kind == .start ? frame.minY + SelectionHandle.knobRadius : frame.maxY - SelectionHandle.knobRadius
            return label.convert(CGPoint(x: frame.midX, y: y), to: nil)
        }

        private func select(_ label: TextLabelView) {
            label.setSelectionRange(NSRange(location: 0, length: label.attributedText.length), presentsMenu: false)
        }

        @Test func `lifecycle across selection, window moves, removal, hiding, and deallocation`() {
            let first = makeVisibleUIKitWindow(), second = makeVisibleUIKitWindow()
            let container = UIView(frame: first.bounds)
            first.addSubview(container)
            let label = makeLabel(in: container)
            #expect(grabRecognizers(on: first).isEmpty)

            select(label)
            #expect(grabRecognizers(on: first).count == 1)
            label.setSelectionRange(NSRange(location: 2, length: 5), presentsMenu: false)
            #expect(grabRecognizers(on: first).count == 1)

            label.isHidden = true
            #expect(grabRecognizers(on: first).isEmpty)
            label.isHidden = false
            #expect(grabRecognizers(on: first).count == 1)

            container.removeFromSuperview()
            #expect(grabRecognizers(on: first).isEmpty)

            second.addSubview(label)
            select(label)
            #expect(grabRecognizers(on: first).isEmpty && grabRecognizers(on: second).count == 1 && label.selectionHandleGrabGesture?.window === second)
            label.clearSelection()
            #expect(grabRecognizers(on: second).isEmpty)

            let weakSelected = autoreleasepool { () -> WeakBox<TextLabelView> in
                let l = makeLabel(in: first)
                select(l)
                #expect(grabRecognizers(on: first).count == 1)
                l.removeFromSuperview()
                return WeakBox(l)
            }
            #expect(weakSelected.value == nil && grabRecognizers(on: first).isEmpty)

            let weakOrphan = autoreleasepool { () -> (WeakBox<TextLabelView>, WeakBox<SelectionHandleGrabGesture>) in
                let l = makeLabel()
                let g = SelectionHandleGrabGesture(label: l)
                l.selectionHandleGrabGesture = g
                g.attach(to: first)
                #expect(grabRecognizers(on: first).count == 1)
                return (WeakBox(l), WeakBox(g))
            }
            #expect(weakOrphan.0.value == nil && weakOrphan.1.value == nil && grabRecognizers(on: first).isEmpty)
        }

        @Test func `takes only touches in visible handle grab areas and respects overlays`() throws {
            let window = makeVisibleUIKitWindow()
            let controller = UIViewController()
            controller.view.frame = window.bounds
            window.rootViewController = controller
            window.addSubview(controller.view)
            let container = UIView(frame: controller.view.bounds)
            controller.view.addSubview(container)
            let label = makeLabel(in: container)
            select(label)
            let gesture = try #require(label.selectionHandleGrabGesture)

            let start = knobCenter(.start, of: label), end = knobCenter(.end, of: label)
            #expect(!label.frame.contains(start) && !label.frame.contains(end))
            #expect(gesture.handleKind(atWindowPoint: start) == .start && gesture.handleKind(atWindowPoint: end) == .end)
            #expect(gesture.handleKind(atWindowPoint: CGPoint(x: 5, y: 5)) == nil && gesture.handleKind(atWindowPoint: CGPoint(x: 200, y: 500)) == nil)
            #expect(gesture.handleKind(atWindowPoint: label.convert(CGPoint(x: label.bounds.maxX - 5, y: 5), to: nil)) == nil)

            label.alpha = 0
            #expect(gesture.handleKind(atWindowPoint: start) == nil)
            label.alpha = 1; label.isUserInteractionEnabled = false
            #expect(gesture.handleKind(atWindowPoint: start) == nil)
            label.isUserInteractionEnabled = true; container.isHidden = true
            #expect(gesture.handleKind(atWindowPoint: start) == nil)
            container.isHidden = false

            let sibling = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: label.frame.minY))
            controller.view.addSubview(sibling)
            #expect(gesture.handleKind(atWindowPoint: start) == .start)
            let overlay = UIView(frame: window.bounds)
            window.addSubview(overlay)
            #expect(gesture.handleKind(atWindowPoint: start) == nil)
        }

        @Test func `two labels isolate their handles and scrolling yields only during drag`() throws {
            let window = makeVisibleUIKitWindow()
            let upper = makeLabel(y: 100, in: window), lower = makeLabel(y: 300, in: window)
            select(upper); select(lower)
            #expect(grabRecognizers(on: window).count == 2)

            let ug = try #require(upper.selectionHandleGrabGesture), lg = try #require(lower.selectionHandleGrabGesture)
            for kind in [SelectionHandle.Kind.start, .end] {
                #expect(ug.handleKind(atWindowPoint: knobCenter(kind, of: upper)) == kind && lg.handleKind(atWindowPoint: knobCenter(kind, of: upper)) == nil)
                #expect(lg.handleKind(atWindowPoint: knobCenter(kind, of: lower)) == kind && ug.handleKind(atWindowPoint: knobCenter(kind, of: lower)) == nil)
            }
            let pan = UIPanGestureRecognizer()
            #expect(!ug.recognizer.canPrevent(lg.recognizer) && !ug.recognizer.canPrevent(pan))
            upper.selectionHandleDidBeginDrag(.end)
            #expect(ug.recognizer.canPrevent(pan))
            upper.selectionHandleDidEndDrag(.end)
            #expect(!ug.recognizer.canPrevent(pan))

            lower.clearSelection()
            #expect(grabRecognizers(on: window).count == 1 && ug.window === window)
        }

        #if !os(visionOS)
            @Test(arguments: [false, true])
            func `the public handle test agrees with the recognizer and spans groups`(drawsOwnHandles: Bool) throws {
                let window = makeVisibleUIKitWindow(); TestWindows.keepAlive(window)
                let controller = UIViewController(); controller.view.frame = window.bounds
                window.rootViewController = controller; window.makeKeyAndVisible()
                defer { window.isHidden = true }
                let screen = controller.view, color: UIColor? = drawsOwnHandles ? .systemBlue.withAlphaComponent(0.3) : nil

                let label = makeLabel(in: screen); label.selectionBackgroundColor = color
                #expect(!label.isSelectionHandle(atWindowPoint: knobCenter(.start, of: label)))
                select(label)
                let gesture = try #require(label.selectionHandleGrabGesture)
                let points = [knobCenter(.start, of: label), knobCenter(.end, of: label), CGPoint(x: 5, y: 5), CGPoint(x: 200, y: 500), label.convert(CGPoint(x: label.bounds.maxX - 5, y: 5), to: nil)]
                #expect(points.allSatisfy { label.isSelectionHandle(atWindowPoint: $0) == (gesture.handleKind(atWindowPoint: $0) != nil) })
                #expect(label.isSelectionHandle(atWindowPoint: points[0]) && label.isSelectionHandle(atWindowPoint: points[1]))

                let overlay = UIView(frame: window.bounds); window.addSubview(overlay)
                #expect(!label.isSelectionHandle(atWindowPoint: knobCenter(.end, of: label))); overlay.removeFromSuperview()
                let end = knobCenter(.end, of: label)
                label.clearSelection(); #expect(!label.isSelectionHandle(atWindowPoint: end))
                select(label); label.removeFromSuperview(); #expect(!label.isSelectionHandle(atWindowPoint: end))

                let upper = makeLabel(y: 100, in: screen), lower = makeLabel(y: 300, in: screen)
                upper.selectionBackgroundColor = color; lower.selectionBackgroundColor = color
                let group = TextSelectionGroup(labels: [upper, lower])
                #expect(!group.isSelectionHandle(atWindowPoint: knobCenter(.start, of: upper)))
                group.selectAll()
                let gStart = knobCenter(.start, of: upper), gEnd = knobCenter(.end, of: lower)
                #expect(group.isSelectionHandle(atWindowPoint: gStart) && group.isSelectionHandle(atWindowPoint: gEnd) && upper.isSelectionHandle(atWindowPoint: gStart) && !lower.isSelectionHandle(atWindowPoint: gStart) && lower.isSelectionHandle(atWindowPoint: gEnd) && !upper.isSelectionHandle(atWindowPoint: gEnd) && !group.isSelectionHandle(atWindowPoint: CGPoint(x: 200, y: 560)))
                group.clearSelection(); #expect(!group.isSelectionHandle(atWindowPoint: gStart) && !group.isSelectionHandle(atWindowPoint: gEnd))

                if !drawsOwnHandles {
                    let hostWin = makeVisibleUIKitWindow(), host = HandleAwareHostView(frame: hostWin.bounds)
                    hostWin.addSubview(host); let hosted = makeLabel(in: host); host.label = hosted; select(hosted)
                    let start = knobCenter(.start, of: hosted)
                    #expect(hosted.isSelectionHandle(atWindowPoint: start) && hostWin.hitTest(start, with: nil) != nil && host.handleHits > 0)
                }
            }
        #endif
    }

    #if !os(visionOS)
        private final class HandleAwareHostView: UIView {
            weak var label: TextLabelView?
            var handleHits = 0
            override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
                if let label, label.isSelectionHandle(atWindowPoint: convert(point, to: nil)) {
                    handleHits += 1
                }
                return super.hitTest(point, with: event)
            }
        }
    #endif

    @MainActor
    struct LongPressSelectionTests {
        private func makeLabel(_ string: String = "Hello Litext label", y: CGFloat = 100, in window: UIWindow) -> TextLabelView {
            let label = TextLabelView(attributedText: testText(string))
            label.isSelectable = true
            label.frame = CGRect(origin: CGPoint(x: 20, y: y), size: label.intrinsicContentSize)
            window.addSubview(label)
            label.layoutIfNeeded()
            return label
        }

        @Test func `installs long press without context menu and checks selectability`() throws {
            let window = makeVisibleUIKitWindow()
            let label = makeLabel(in: window)
            #expect(!label.interactions.contains { ($0 as? UIContextMenuInteraction)?.delegate === label })
            let recognizer = try #require(label.gestureRecognizers?.first { $0 is TextLabelView.LongPressSelectionRecognizer })
            #expect(recognizer.allowedTouchTypes == [NSNumber(value: UITouch.TouchType.direct.rawValue)])

            let word = try #require(characterCenter(at: 8, in: label))
            #expect(label.longPressWord(at: word) == NSRange(location: 6, length: 6))
            label.isSelectable = false
            #expect(label.longPressWord(at: word) == nil)
        }

        @Test func `selects word, extends both ways, ignores cancelled touches, and works in groups`() throws {
            let window = makeVisibleUIKitWindow()
            let label = makeLabel(in: window)
            let p8 = try #require(characterCenter(at: 8, in: label))
            let p15 = try #require(characterCenter(at: 15, in: label))
            let p0 = try #require(characterCenter(at: 0, in: label))

            label.longPressSelection(.began, at: p8)
            #expect(label.selectionRange == NSRange(location: 6, length: 6) && label.isInteractionInProgress)
            label.touchesCancelled([], with: nil)
            #expect(label.isInteractionInProgress)

            label.longPressSelection(.changed, at: p15)
            let extended = try #require(label.selectionRange)
            #expect(extended.location == 6 && NSMaxRange(extended) >= 15)

            label.longPressSelection(.changed, at: p0)
            let backward = try #require(label.selectionRange)
            #expect(backward.location <= 1 && NSMaxRange(backward) == 12)

            label.longPressSelection(.ended, at: p0)
            #expect(label.selectionRange == backward && !label.isInteractionInProgress)

            let first = makeLabel("First cell", y: 100, in: window), second = makeLabel("Second cell", y: 200, in: window)
            let group = TextSelectionGroup(labels: [first, second])
            let target = try #require(characterCenter(at: 8, in: second))
            second.longPressSelection(.began, at: target)
            second.longPressSelection(.ended, at: target)
            #expect(group.selectedSegments.count == 1 && group.selectedSegments.first?.label === second && group.selectedSegments.first?.range == NSRange(location: 7, length: 4))
        }
    }

#endif
