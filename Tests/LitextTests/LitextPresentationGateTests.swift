//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if canImport(UIKit) && !os(tvOS) && !os(watchOS)

    @testable import Litext
    import Testing
    import UIKit

    @MainActor
    @Suite(.serialized)
    struct `Presentation gate` {
        private let window = makeTestWindow(size: CGSize(width: 400, height: 600))
        private let controller = UIViewController()
        private let label: TextLabelView

        init() {
            #if !targetEnvironment(macCatalyst)
                TestWindows.keepAlive(window)
            #endif
            window.rootViewController = controller
            window.makeKeyAndVisible()
            label = TextLabelView(attributedText: testText("Hello brave new world"))
            label.isSelectable = true
            label.frame = CGRect(x: 20, y: 100, width: 300, height: 60)
            controller.view.addSubview(label)
            label.layoutIfNeeded()
        }

        private func tearDown() {
            controller.presentedViewController?.dismiss(animated: false)
            window.rootViewController = nil
            window.isHidden = true
        }

        private var selectionRect: CGRect {
            label.viewRect(fromLayoutRect: label.textLayout.rects(for: NSRange(location: 0, length: 5))[0])
        }

        @Test func `uncovered label presents while detached, hidden, or overlaid labels do not`() {
            defer { tearDown() }
            #expect(label.canPresentSelectionUI(from: selectionRect))
            controller.view.addSubview(UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 90)))
            #expect(label.canPresentSelectionUI(from: selectionRect))

            #expect(!TextLabelView(attributedText: NSAttributedString(string: "Hello")).canPresentSelectionUI(from: .zero))
            let overlay = UIView(frame: window.bounds)
            window.addSubview(overlay)
            #expect(!label.canPresentSelectionUI(from: selectionRect))
            overlay.isUserInteractionEnabled = false
            #expect(label.canPresentSelectionUI(from: selectionRect))
            overlay.removeFromSuperview()

            window.isHidden = true
            #expect(!label.canPresentSelectionUI(from: selectionRect))
        }

        @Test func `presented controllers cover labels in root and child controllers`() {
            defer { tearDown() }
            let child = UIViewController()
            controller.addChild(child)
            child.view.frame = controller.view.bounds
            controller.view.addSubview(child.view)
            child.didMove(toParent: controller)
            child.view.addSubview(label)
            #expect(label.canPresentSelectionUI(from: selectionRect))

            let sheet = UIViewController()
            sheet.modalPresentationStyle = .formSheet
            controller.present(sheet, animated: false)
            #expect(!label.canPresentSelectionUI(from: selectionRect))
            #expect(!label.canPresentSelectionUI(from: selectionRect, hitTests: false))
        }

        @Test func `a selection taller than the window passes where it shows`() {
            defer { tearDown() }
            label.frame = CGRect(x: 20, y: -500, width: 300, height: 2000)
            window.addSubview(UIView(frame: CGRect(x: 0, y: 500, width: 400, height: 100)))
            #expect(label.canPresentSelectionUI(from: label.bounds))
            #expect(!label.canPresentSelectionUI(from: CGRect(x: 0, y: 1700, width: 10, height: 10)))
        }

        @Test func `edit menu respects coverage and records recent dismissal`() {
            defer { tearDown() }
            guard #available(iOS 16.0, *) else { return }
            #if !targetEnvironment(macCatalyst)
                label.selectionRange = NSRange(location: 0, length: 5)
                let touchTime = ProcessInfo.processInfo.systemUptime
                #expect(label.selectionMenuShowed(atTouchTime: touchTime))
                label.isEditMenuVisible = false
                label.editMenuDismissalTime = touchTime + 0.001
                #expect(label.selectionMenuShowed(atTouchTime: touchTime))
                #expect(!label.selectionMenuShowed(atTouchTime: touchTime + 1))

                label.clearSelection()
                controller.present(UIViewController(), animated: false)
                label.selectionRange = NSRange(location: 0, length: 5)
                #expect(!label.isEditMenuVisible)
            #endif
        }
    }

#elseif canImport(AppKit) && !targetEnvironment(macCatalyst)

    import AppKit
    @testable import Litext
    import Testing

    @MainActor
    @Suite(.serialized)
    struct `Presentation gate` {
        private let window = makeTestWindow(size: CGSize(width: 400, height: 200))
        private let label: TextLabelView

        init() {
            label = TextLabelView(attributedText: testText("Hello brave new world"))
            label.isSelectable = true
            label.frame = CGRect(x: 0, y: 0, width: 400, height: 200)
            hostInWindow(label, in: window)
            label.layout()
        }

        private var selectionRect: CGRect {
            label.viewRect(fromLayoutRect: label.textLayout.rects(for: NSRange(location: 0, length: 5))[0])
        }

        private func withVisibleWindow(_ body: () -> Void) {
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            body()
        }

        @Test func `only a label in a visible window may present`() {
            #expect(!label.canPresentSelectionUI(from: selectionRect))
            withVisibleWindow { #expect(label.canPresentSelectionUI(from: selectionRect)) }
        }

        @Test func `a selection scrolled out of view checks the visible part`() {
            withVisibleWindow {
                let scrollView = NSScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 100))
                let document = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 400))
                scrollView.documentView = document
                hostInWindow(scrollView, in: window)
                label.frame = document.bounds
                document.addSubview(label)
                label.layout()
                #expect(label.canPresentSelectionUI(from: CGRect(x: 0, y: 390, width: 10, height: 10)))
            }
        }

        @Test func `overlays and attached sheets cover the label`() {
            withVisibleWindow {
                let overlay = NSView(frame: label.frame)
                hostInWindow(overlay, in: window)
                #expect(!label.canPresentSelectionUI(from: selectionRect))
                overlay.removeFromSuperview()

                let sheet = makeTestWindow(size: CGSize(width: 200, height: 100))
                window.beginSheet(sheet, completionHandler: nil)
                #expect(window.attachedSheet === sheet && !label.canPresentSelectionUI(from: selectionRect))
                window.endSheet(sheet)
            }
        }
    }

#endif
