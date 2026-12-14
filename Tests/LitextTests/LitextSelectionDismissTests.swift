//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)

    @testable import Litext
    import Testing
    import UIKit

    @MainActor
    @Suite(.serialized)
    struct SelectionDismissTests {
        private func withScreen(_ body: (UIWindow, UIView) throws -> Void) throws {
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600)); TestWindows.keepAlive(window)
            let controller = UIViewController(); controller.view.frame = window.bounds
            window.rootViewController = controller; window.makeKeyAndVisible()
            defer { window.isHidden = true }
            try body(window, controller.view)
        }

        private func makeLabel(y: CGFloat = 100, in superview: UIView) -> TextLabelView {
            let label = TextLabelView(attributedText: testText("Hello Litext, a label with two lines of selectable text in it."))
            label.isSelectable = true; label.preferredMaxLayoutWidth = 300
            label.frame = CGRect(origin: CGPoint(x: 40, y: y), size: label.intrinsicContentSize)
            superview.addSubview(label); label.layoutIfNeeded(); return label
        }

        private func dismissCount(on window: UIWindow) -> Int {
            (window.gestureRecognizers ?? []).count { $0.delegate is SelectionDismissGesture }
        }

        private func select(_ label: TextLabelView) {
            label.setSelectionRange(NSRange(location: 0, length: label.attributedText.length), presentsMenu: false)
        }

        private func tapDismisses(at point: CGPoint, in window: UIWindow, for label: TextLabelView) throws -> Bool {
            try #require(label.selectionDismissGesture).dismissesSelection(atWindowPoint: point, on: window.hitTest(point, with: nil), at: ProcessInfo.processInfo.systemUptime)
        }

        @Test func `lifecycle, hiding, removal, non-interference, and deallocation`() throws {
            try withScreen { window, screen in
                let label = makeLabel(in: screen)
                #expect(dismissCount(on: window) == 0)
                select(label); #expect(dismissCount(on: window) == 1)
                label.setSelectionRange(NSRange(location: 2, length: 5), presentsMenu: false); #expect(dismissCount(on: window) == 1)
                label.setSelectionRange(NSRange(location: 2, length: 0), presentsMenu: false); #expect(dismissCount(on: window) == 0)

                select(label)
                let recognizer = try #require(label.selectionDismissGesture?.recognizer)
                #expect(!recognizer.cancelsTouchesInView && !recognizer.delaysTouchesBegan && !recognizer.delaysTouchesEnded && recognizer.delegate?.gestureRecognizer?(recognizer, shouldRecognizeSimultaneouslyWith: UIPanGestureRecognizer()) == true)

                label.isHidden = true; #expect(dismissCount(on: window) == 0)
                label.isHidden = false; #expect(dismissCount(on: window) == 1)
                label.clearSelection(); #expect(dismissCount(on: window) == 0)
                select(label); label.removeFromSuperview(); #expect(dismissCount(on: window) == 0)

                weak var weakLabel: TextLabelView?, weakGesture: SelectionDismissGesture?
                autoreleasepool {
                    let orphan = makeLabel(in: screen); orphan.removeFromSuperview()
                    let gesture = SelectionDismissGesture(label: orphan); orphan.selectionDismissGesture = gesture; gesture.attach(to: window)
                    weakLabel = orphan; weakGesture = gesture; #expect(dismissCount(on: window) == 1)
                }
                #expect(weakLabel == nil && weakGesture == nil && dismissCount(on: window) == 0)
            }
        }

        @Test func `hit routing across screen, handles, overlays, and sibling controllers`() throws {
            try withScreen { window, screen in
                let label = makeLabel(in: screen)
                screen.addSubview(UIButton(frame: CGRect(x: 0, y: 500, width: 400, height: 60))); select(label)
                #expect(try tapDismisses(at: CGPoint(x: 200, y: 400), in: window, for: label))
                #expect(try tapDismisses(at: CGPoint(x: 200, y: 530), in: window, for: label))
                #expect(try tapDismisses(at: label.convert(CGPoint(x: 10, y: 5), to: nil), in: window, for: label) == false)

                for kind in [SelectionHandle.Kind.start, .end] {
                    #if !os(visionOS)
                        let handle = try #require(label.displayedSelectionHandle(kind))
                    #else
                        let handle = label.selectionHandle(kind)
                    #endif
                    let rect = handle.convert(handle.bounds, to: nil)
                    let knob = CGPoint(x: rect.midX, y: kind == .start ? rect.minY - 10 : rect.maxY + 10)
                    #expect(!label.frame.contains(knob))
                    #expect(try tapDismisses(at: knob, in: window, for: label) == false)
                }

                let overlay = UIView(frame: window.bounds); window.addSubview(overlay)
                #expect(try tapDismisses(at: CGPoint(x: 200, y: 400), in: window, for: label) == false); overlay.removeFromSuperview()
            }

            try withScreen { window, screen in
                let root = try #require(window.rootViewController), transcript = UIViewController(), inputBar = UIViewController()
                for (child, frame) in [(transcript, CGRect(x: 0, y: 0, width: 400, height: 500)), (inputBar, CGRect(x: 0, y: 500, width: 400, height: 100))] {
                    root.addChild(child); child.view.frame = frame; screen.addSubview(child.view); child.didMove(toParent: root)
                }
                let label = makeLabel(y: 100, in: transcript.view), other = makeLabel(y: 300, in: transcript.view)
                other.isSelectable = false; select(label)
                #expect(try tapDismisses(at: other.convert(CGPoint(x: 10, y: 5), to: nil), in: window, for: label))
                #expect(try tapDismisses(at: CGPoint(x: 200, y: 450), in: window, for: label))
                #expect(try tapDismisses(at: CGPoint(x: 200, y: 550), in: window, for: label))
            }
        }

        @Test func `edit menu, text editing notifications, and selection group coordination`() throws {
            try withScreen { window, screen in
                let label = makeLabel(in: screen)
                let field = UITextField(frame: CGRect(x: 20, y: 500, width: 360, height: 40))
                screen.addSubview(field); select(label)
                if #available(iOS 16.0, visionOS 1.0, *) {
                    let beforeMenu = try tapDismisses(at: CGPoint(x: 200, y: 400), in: window, for: label)
                    #expect(beforeMenu)
                    label.showSelectionMenuController()
                    #expect(label.isEditMenuVisible)
                    let duringMenu1 = try tapDismisses(at: CGPoint(x: 200, y: 400), in: window, for: label)
                    let duringMenu2 = try tapDismisses(at: CGPoint(x: 200, y: 520), in: window, for: label)
                    #expect(!duringMenu1 && !duringMenu2)
                    NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: field)
                    #expect(label.selectionRange == nil && dismissCount(on: window) == 0)
                    label.hideSelectionMenuController()
                }

                select(label)
                let otherWindow = UIWindow(frame: window.bounds); TestWindows.keepAlive(otherWindow)
                otherWindow.isHidden = false; defer { otherWindow.isHidden = true }
                let textView = UITextView(frame: CGRect(x: 0, y: 0, width: 200, height: 100)); otherWindow.addSubview(textView)
                NotificationCenter.default.post(name: UITextView.textDidBeginEditingNotification, object: textView)
                NotificationCenter.default.post(name: UITextView.textDidBeginEditingNotification, object: nil)
                #expect(label.selectionRange != nil)
            }

            try withScreen { window, screen in
                let upper = makeLabel(y: 100, in: screen), middle = makeLabel(y: 250, in: screen), lower = makeLabel(y: 400, in: screen)
                let group = TextSelectionGroup(labels: [upper, middle, lower]), delegate = GroupDelegate(); group.delegate = delegate
                upper.setSelectionRange(NSRange(location: 0, length: 5), presentsMenu: false)
                #expect(group.hasSelection && dismissCount(on: window) == 1)
                #expect(try tapDismisses(at: lower.convert(CGPoint(x: 10, y: 5), to: nil), in: window, for: upper) == false)
                #expect(try tapDismisses(at: CGPoint(x: 200, y: 580), in: window, for: upper))
                group.selectAll(); #expect(dismissCount(on: window) == 3)
                let changes = delegate.changes
                try #require(lower.selectionDismissGesture).dismiss()
                #expect(!group.hasSelection && upper.selectionRange == nil && lower.selectionRange == nil && dismissCount(on: window) == 0 && delegate.changes == changes + 1)
                group.selectAll(); group.clearSelection(); #expect(dismissCount(on: window) == 0)
            }
        }
    }

    @MainActor
    private final class GroupDelegate: TextSelectionGroupDelegate {
        var changes = 0
        func textSelectionGroupDidChangeSelection(_: TextSelectionGroup) {
            changes += 1
        }
    }

#endif
