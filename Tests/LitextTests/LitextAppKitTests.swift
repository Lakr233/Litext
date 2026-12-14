//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if canImport(AppKit) && !targetEnvironment(macCatalyst)

    import AppKit
    @testable import Litext
    import Testing

    @MainActor
    @Suite(.serialized)
    struct `AppKit context menu` {
        private let window = makeTestWindow(size: CGSize(width: 400, height: 200))
        private let label: TextLabelView

        init() {
            label = TextLabelView(attributedText: testText("Hello brave new world"))
            label.isSelectable = true; label.frame = CGRect(x: 0, y: 0, width: 400, height: 200)
            hostInWindow(label, in: window); label.layout()
        }

        private func event(_ type: NSEvent.EventType, atCharacter index: Int) throws -> NSEvent {
            try mouseEvent(type, at: #require(characterCenter(at: index, in: label)), in: label, window: window)
        }

        private func rightClick(at point: CGPoint) throws -> NSEvent {
            try mouseEvent(.rightMouseDown, at: point, in: label, window: window)
        }

        private func actions(of menu: NSMenu) -> [String] {
            menu.items.map { $0.isSeparatorItem ? "---" : ($0.hasSubmenu ? "submenu" : ($0.action.map(NSStringFromSelector) ?? "none")) }
        }

        @Test func `selection menu items, clicks, pass-through, delegate, quoting, copy, services, and translate`() throws {
            label.selectionRange = NSRange(location: 0, length: 5)
            let menu = try #require(label.menu(for: event(.rightMouseDown, atCharacter: 1)))
            var expected = ["lookUpSelection:"]
            if #available(macOS 14.4, *) {
                expected.append("translateSelection:")
            }
            expected += ["---", "copy:", "---"]
            if #available(macOS 13.0, *) {
                expected.append("_performStandardShareMenuItem:")
            } else {
                expected.append("submenu")
            }
            expected += ["---", "submenu"]
            #expect(try actions(of: menu) == expected && menu.items[0].title.contains("Hello") && actions(of: #require(menu.items.last?.submenu)) == ["startSpeaking:", "stopSpeaking:"])

            _ = try #require(label.menu(for: event(.rightMouseDown, atCharacter: 7)))
            #expect(label.selectionRange == NSRange(location: 6, length: 5))
            label.selectionRange = NSRange(location: 0, length: 11)
            _ = try #require(label.menu(for: event(.rightMouseDown, atCharacter: 7)))
            #expect(label.selectionRange == NSRange(location: 0, length: 11))
            try label.mouseDown(with: event(.leftMouseDown, atCharacter: 7)); try label.mouseUp(with: event(.leftMouseUp, atCharacter: 7))
            #expect(label.selectionRange == nil)
            _ = try #require(label.menu(for: event(.rightMouseDown, atCharacter: 7)))
            #expect(label.selectionRange == NSRange(location: 6, length: 5))

            final class Delegate: TextLabelViewDelegate {
                var selection: NSRange?
                func textLabelView(_: TextLabelView, menu _: NSMenu, forSelection selection: NSRange, event _: NSEvent) -> NSMenu? {
                    self.selection = selection; return NSMenu(title: "Custom")
                }
            }
            let delegate = Delegate(); label.delegate = delegate; label.selectionRange = NSRange(location: 0, length: 5)
            #expect(try #require(label.menu(for: event(.rightMouseDown, atCharacter: 1))).title == "Custom" && delegate.selection == NSRange(location: 0, length: 5))
            label.delegate = nil; label.clearSelection()

            #expect(TextLabelView.menuTitleQuote(for: "  two\nlines  ") == "two lines")
            #expect(TextLabelView.menuTitleQuote(for: "The quick brown fox jumps over the lazy dog") == "The quick brown fox jumps over…")

            let copyItem = NSMenuItem(title: "Copy", action: #selector(TextLabelView.copy(_:)), keyEquivalent: "")
            #expect(!label.validateMenuItem(copyItem) && label.validRequestor(forSendType: .string, returnType: nil) == nil)
            label.selectionRange = NSRange(location: 6, length: 5)
            #expect(label.validateMenuItem(copyItem))
            label.copy(nil)
            #expect(NSPasteboard.general.string(forType: .string) == "brave" && label.selectionRange == NSRange(location: 6, length: 5))
            let subviewsBefore = label.subviews; label.perform(NSSelectorFromString("translateSelection:"), with: nil); #expect(label.subviews == subviewsBefore)

            label.selectionRange = NSRange(location: 0, length: 5)
            #expect(label.validRequestor(forSendType: .string, returnType: nil) as? TextLabelView === label && label.validRequestor(forSendType: .string, returnType: .string) == nil)
            let pb = NSPasteboard(name: NSPasteboard.Name("litext-services-test")); defer { pb.releaseGlobally() }
            #expect(label.writeSelection(to: pb, types: [.string, .rtf]) && pb.string(forType: .string) == "Hello" && pb.data(forType: .rtf) != nil)

            label.selectAll(nil as Any?); #expect(label.selectionRange == NSRange(location: 0, length: 21))
            label.clearSelection()

            let pastEnd = try CGPoint(x: 380, y: #require(characterCenter(at: 20, in: label)).y)
            #expect(try label.menu(for: rightClick(at: pastEnd)) == nil && label.selectionRange == nil)
            #expect(try label.menu(for: event(.rightMouseDown, atCharacter: 5)) == nil && label.selectionRange == nil)
            label.selectionRange = NSRange(location: 0, length: 5); _ = try #require(label.menu(for: rightClick(at: pastEnd))); label.clearSelection()
            label.isSelectable = false; #expect(try label.menu(for: event(.rightMouseDown, atCharacter: 1)) == nil && label.selectionRange == nil); label.isSelectable = true

            final class Container: NSView { var rightClicks = 0; override func rightMouseDown(with _: NSEvent) {
                rightClicks += 1
            } }
            let container = Container(frame: label.frame); hostInWindow(container, in: window); label.removeFromSuperview(); container.addSubview(label)
            try label.rightMouseDown(with: rightClick(at: pastEnd)); #expect(container.rightClicks == 1 && label.selectionRange == nil)

            label.attributedText = testText("Hello\n\nworld"); label.layout()
            let top = try #require(characterCenter(at: 0, in: label)), bottom = try #require(characterCenter(at: 7, in: label))
            #expect(try label.menu(for: rightClick(at: CGPoint(x: top.x, y: (top.y + bottom.y) / 2))) == nil && label.selectionRange == nil)
        }
    }

    @MainActor
    @Suite(.serialized)
    struct `AppKit pointer tracking` {
        private let window = makeTestWindow(size: CGSize(width: 400, height: 200))
        private let label: TextLabelView

        init() {
            label = TextLabelView(attributedText: testText("Hello brave new world"))
            label.frame = CGRect(x: 0, y: 0, width: 400, height: 200); hostInWindow(label, in: window)
        }

        @Test func `one area follows the visible rect across resizes and preserves subclass areas`() throws {
            label.updateTrackingAreas()
            let area = try #require(label.trackingAreas.first)
            #expect(label.trackingAreas.count == 1 && area.options.contains(.inVisibleRect) && area.options.contains(.cursorUpdate))
            for w in stride(from: 100, through: 380, by: 40) {
                label.frame.size.width = CGFloat(w); label.updateTrackingAreas()
            }
            #expect(label.trackingAreas.count == 1 && label.trackingAreas.first === area)
            let extra = NSTrackingArea(rect: CGRect(x: 0, y: 0, width: 10, height: 10), options: [.mouseEnteredAndExited, .activeAlways], owner: label, userInfo: nil)
            label.addTrackingArea(extra); label.updateTrackingAreas(); label.updateTrackingAreas()
            #expect(label.trackingAreas.count == 2 && label.trackingAreas.contains { $0 === extra })
        }
    }

#endif
