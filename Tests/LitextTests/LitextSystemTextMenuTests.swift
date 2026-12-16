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
    struct `System text menu` {
        private let label = makeLaidOutTestLabel(testText("Hello brave new world"), size: CGSize(width: 300, height: 80), selectable: true)

        @available(iOS 16.0, macCatalyst 16.0, *)
        private var proxy: TextLabelInputProxy {
            get throws { try #require(label.inputProxy) }
        }

        @Test func `proxy attachment, edit command validation, and copy behavior`() throws {
            guard #available(iOS 16.0, macCatalyst 16.0, *) else { return }
            let proxy = try proxy
            #expect(label.subviews.first === proxy && proxy.frame == label.bounds && !proxy.isAccessibilityElement)
            #if targetEnvironment(macCatalyst)
                #expect(proxy.isUserInteractionEnabled)
            #else
                #expect(!proxy.isUserInteractionEnabled)
            #endif

            let copy = #selector(UIResponderStandardEditActions.copy(_:))
            let selectAll = #selector(UIResponderStandardEditActions.selectAll(_:))
            #expect(!proxy.canPerformAction(copy, withSender: nil) && proxy.canPerformAction(selectAll, withSender: nil))

            label.selectionRange = NSRange(location: 6, length: 5)
            #expect(proxy.canPerformAction(copy, withSender: nil) && proxy.canPerformAction(selectAll, withSender: nil))
            for action in [#selector(UIResponderStandardEditActions.cut(_:)), #selector(UIResponderStandardEditActions.paste(_:)), #selector(UIResponderStandardEditActions.delete(_:))] {
                #expect(!proxy.canPerformAction(action, withSender: nil))
            }
            proxy.copy(nil)
            #expect(label.selectionRange == NSRange(location: 6, length: 5))

            label.selectAll()
            #expect(!proxy.canPerformAction(selectAll, withSender: nil))

            label.isSelectable = false
            #expect(label.inputProxy == nil && proxy.superview == nil)
            label.isSelectable = true
            #expect(label.inputProxy != nil)
        }

        @Test func `deferred proxy and context menu interactions install lazily on demand`() throws {
            guard #available(iOS 16.0, macCatalyst 16.0, *) else { return }
            #expect(label.existingInputProxy == nil && !label.subviews.contains { $0 is TextLabelInputProxy })
            #expect(label.hitTest(CGPoint(x: 400, y: 10), with: nil) == nil && label.existingInputProxy == nil)

            let hit = label.hitTest(CGPoint(x: 10, y: 10), with: nil)
            let created = try #require(label.existingInputProxy)
            #expect(label.subviews.first === created)
            #if targetEnvironment(macCatalyst)
                #expect(hit === created)
            #else
                #expect(hit === label)
            #endif

            let unselectable = makeLaidOutTestLabel(testText("Not selectable"), size: CGSize(width: 300, height: 80), selectable: false)
            _ = unselectable.hitTest(CGPoint(x: 10, y: 10), with: nil)
            #expect(unselectable.existingInputProxy == nil)

            let responderLabel = makeLaidOutTestLabel(testText("First responder"), size: CGSize(width: 300, height: 80), selectable: true)
            #expect(responderLabel.existingInputProxy == nil)
            responderLabel.becomeSelectionFirstResponder()
            #expect(responderLabel.existingInputProxy != nil)

            #if targetEnvironment(macCatalyst)
                let menuLabel = makeLaidOutTestLabel(testText("Context menu"), size: CGSize(width: 300, height: 80), selectable: true)
                func interactions() -> Int {
                    menuLabel.interactions.count { $0 is UIContextMenuInteraction }
                }
                #expect(interactions() == 0)
                _ = menuLabel.hitTest(CGPoint(x: 400, y: 10), with: nil); #expect(interactions() == 0)
                _ = menuLabel.hitTest(CGPoint(x: 10, y: 10), with: nil); #expect(interactions() == 1)
                _ = menuLabel.hitTest(CGPoint(x: 12, y: 10), with: nil); #expect(interactions() == 1)
            #endif
        }

        @Test func `menu filtering and delegate replacement`() throws {
            guard #available(iOS 16.0, macCatalyst 16.0, *) else { return }
            label.selectionRange = NSRange(location: 0, length: 5)
            let suggested: [UIMenuElement] = [
                UIMenu(options: .displayInline, children: [
                    UICommand(title: "Cut", action: #selector(UIResponderStandardEditActions.cut(_:))),
                    UICommand(title: "Copy", action: #selector(UIResponderStandardEditActions.copy(_:))),
                    UICommand(title: "Paste", action: #selector(UIResponderStandardEditActions.paste(_:))),
                ]),
                UIMenu(options: .displayInline, children: [UICommand(title: "Delete", action: #selector(UIResponderStandardEditActions.delete(_:)))]),
                UIAction(title: "Other") { _ in },
            ]
            let menu = try #require(label.selectionMenu(suggestedActions: suggested))
            #expect(menu.children.count == 2 && (menu.children.first as? UIMenu)?.children.map(\.title) == ["Copy"] && menu.children.last?.title == "Other")

            final class Delegate: TextLabelViewDelegate {
                var selection: NSRange?
                var suggestedTitles: [String] = []
                func textLabelView(_: TextLabelView, editMenuForSelection selection: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
                    self.selection = selection
                    suggestedTitles = suggestedActions.map(\.title)
                    return UIMenu(title: "Custom", children: suggestedActions)
                }
            }
            let delegate = Delegate()
            label.delegate = delegate
            label.selectionRange = NSRange(location: 6, length: 5)
            let custom = label.selectionMenu(suggestedActions: [
                UICommand(title: "Paste", action: #selector(UIResponderStandardEditActions.paste(_:))),
                UICommand(title: "Copy", action: #selector(UIResponderStandardEditActions.copy(_:))),
            ])
            #expect(custom?.title == "Custom" && delegate.selection == NSRange(location: 6, length: 5) && delegate.suggestedTitles == ["Copy"])
        }

        @Test func `text input reports text, geometry, and ignores parked zero-length caret`() throws {
            guard #available(iOS 16.0, macCatalyst 16.0, *) else { return }
            let proxy = try proxy
            let range = NSRange(location: 6, length: 5)
            label.selectionRange = range
            let selected = try #require(proxy.selectedTextRange)
            #expect(proxy.text(in: selected) == "brave" && proxy.offset(from: proxy.beginningOfDocument, to: proxy.endOfDocument) == 21)

            let expected = label.viewRect(fromLayoutRect: label.textLayout.rects(for: range)[0])
            let rects = proxy.selectionRects(for: selected)
            #expect(proxy.firstRect(for: selected) == expected && rects.count == 1 && rects.first?.containsStart == true && rects.first?.containsEnd == true)

            let middle = CGPoint(x: expected.midX, y: expected.midY)
            let position = try #require(proxy.closestPosition(to: middle) as? TextLabelTextPosition)
            let character = try #require(proxy.characterRange(at: middle) as? TextLabelTextRange)
            #expect((range.location ... NSMaxRange(range)).contains(position.index))
            #expect(character.range.length == 1 && NSLocationInRange(character.range.location, range))
            #expect(!proxy.caretRect(for: proxy.endOfDocument).isNull && proxy.position(from: proxy.endOfDocument, offset: 1) == nil)

            proxy.selectedTextRange = TextLabelTextRange(NSRange(location: 0, length: 0))
            #expect(label.selectionRange == range)
            proxy.selectedTextRange = TextLabelTextRange(NSRange(location: 0, length: 5))
            #expect(label.selectionRange == NSRange(location: 0, length: 5))
        }

        @Test func `hover hitTest skips deferred proxy installation and reentrant insertion installs once`() {
            guard #available(iOS 16.0, macCatalyst 16.0, *) else { return }
            final class HoverEvent: UIEvent {
                override var type: UIEvent.EventType {
                    .hover
                }
            }
            let hoverLabel = makeLaidOutTestLabel(testText("Hover target"), size: CGSize(width: 300, height: 80), selectable: true)
            _ = hoverLabel.hitTest(CGPoint(x: 10, y: 10), with: HoverEvent())
            #expect(hoverLabel.existingInputProxy == nil && !hoverLabel.subviews.contains { $0 is TextLabelInputProxy })

            final class ReentrantLabel: TextLabelView {
                var insertCount = 0
                override func insertSubview(_ view: UIView, at index: Int) {
                    insertCount += 1
                    super.insertSubview(view, at: index)
                    if insertCount < 5 {
                        _ = hitTest(CGPoint(x: 10, y: 10), with: nil)
                    }
                }
            }
            let reentrant = ReentrantLabel(frame: CGRect(x: 0, y: 0, width: 300, height: 80))
            reentrant.attributedText = testText("Hello brave new world")
            reentrant.isSelectable = true
            reentrant.layoutIfNeeded()
            _ = reentrant.hitTest(CGPoint(x: 10, y: 10), with: nil)
            #expect(reentrant.insertCount == 1)
            #expect(reentrant.subviews.count { $0 is TextLabelInputProxy } == 1)
        }
    }

#endif
