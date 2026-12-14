//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS) && !os(visionOS)
    @testable import Litext
    import Testing
    import UIKit

    @MainActor
    @Suite(.serialized)
    struct NativeSelectionTests {
        private func withHostedGroup(_ texts: [String], _ body: (UIWindow, [TextLabelView], TextSelectionGroup) throws -> Void) throws {
            guard #available(iOS 17.0, *) else { return }
            let window = makeTestWindow(size: CGSize(width: 400, height: 600))
            TestWindows.keepAlive(window)
            let controller = UIViewController()
            window.rootViewController = controller
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            let labels = texts.enumerated().map { index, text in
                let label = TextLabelView(attributedText: testText(text))
                label.frame = CGRect(x: 20, y: 100 + index * 60, width: 300, height: 45)
                label.isSelectable = true
                controller.view.addSubview(label)
                label.layoutIfNeeded()
                return label
            }
            try body(window, labels, TextSelectionGroup(labels: labels))
        }

        @Test func `group positions and geometry use one UTF16 document`() throws {
            try withHostedGroup(["A😀", "Beta"]) { _, labels, group in
                group.separator = { _, _ in "\t" }
                let proxy = try #require(labels[0].inputProxy)
                let all = try #require(proxy.textRange(from: proxy.beginningOfDocument, to: proxy.endOfDocument))
                #expect(proxy.offset(from: proxy.beginningOfDocument, to: proxy.endOfDocument) == 8 && proxy.text(in: all) == "A😀\tBeta")
                let start = try #require(proxy.position(from: proxy.beginningOfDocument, offset: 1))
                let end = try #require(proxy.position(from: proxy.beginningOfDocument, offset: 6))
                proxy.selectedTextRange = proxy.textRange(from: start, to: end)
                let selected = try #require(proxy.selectedTextRange)
                #expect(group.selectedPlainText() == "😀\tBe" && proxy.text(in: selected) == "😀\tBe" && proxy.selectionRects(for: selected).count == 2)
                let caret = proxy.caretRect(for: end)
                #expect(caret.width >= 1 && labels[1].convert(labels[1].bounds, to: proxy.textInputView).contains(CGPoint(x: caret.midX, y: caret.midY)))
            }
        }

        @Test func `continuous selection handles, unselectable head, and member removal`() throws {
            try withHostedGroup(["First", "Second"]) { _, labels, group in
                group.selectAll()
                let display = try #require(labels[0].systemSelectionDisplay)
                #expect(labels[1].systemSelectionDisplay === display)
                #expect(labels[0].displayedSelectionHandle(.start) != nil && labels[0].displayedSelectionHandle(.end) == nil)
                #expect(labels[1].displayedSelectionHandle(.start) == nil && labels[1].displayedSelectionHandle(.end) != nil)
                #expect(labels.allSatisfy { $0.selectionHandleStart.isHidden && $0.selectionHandleEnd.isHidden && $0.selectionLayer == nil })
                labels[0].removeFromSuperview()
                #expect(!group.hasSelection && labels[1].displayedSelectionHandle(.end) == nil)
            }

            try withHostedGroup(["Header", "First", "Second"]) { _, labels, group in
                labels[0].isSelectable = false
                group.selectAll()
                #expect(labels[1].displayedSelectionHandle(.start) != nil && labels[2].displayedSelectionHandle(.end) != nil)
                let proxy = try #require(labels[1].inputProxy)
                #expect(try proxy.text(in: #require(proxy.textRange(from: proxy.beginningOfDocument, to: proxy.endOfDocument))) == "First\nSecond")
                let selected = try #require(proxy.selectedTextRange)
                #expect(proxy.text(in: selected) == group.selectedPlainText() && proxy.selectionRects(for: selected).count == 2)
            }

            try withHostedGroup(["Zero", "First", "Second"]) { _, labels, group in
                group.setSelection(group.normalizedSelection(from: .init(member: 1, offset: 0), to: .init(member: 2, offset: 6)), presentsMenu: false)
                labels[0].removeFromSuperview()
                #expect(group.selectedPlainText() == "First\nSecond" && labels[1].displayedSelectionHandle(.start) != nil && labels[2].displayedSelectionHandle(.end) != nil)
            }
        }

        @Test func `custom colors fall back to legacy fills and switching back restores native UI`() throws {
            try withHostedGroup(["First", "Second"]) { _, labels, group in
                group.selectAll()
                let color = UIColor.systemRed.withAlphaComponent(0.4)
                labels[0].selectionBackgroundColor = color
                #expect(labels.allSatisfy { !$0.usesSystemSelectionDisplay && $0.selectionLayer != nil })
                #expect(labels[0].selectionLayer?.fillColor == color.cgColor && !labels[0].selectionHandleStart.isHidden && !labels[1].selectionHandleEnd.isHidden)
                #expect(group.selectedPlainText() == "First\nSecond")
                labels[0].selectionBackgroundColor = nil
                #expect(labels.allSatisfy { $0.usesSystemSelectionDisplay && $0.selectionLayer == nil })
                #expect(labels[0].systemSelectionDisplay === labels[1].systemSelectionDisplay)
            }
        }

        @Test func `selection geometry follows reflow, hiding preserves selection, and held long press clears other group`() throws {
            try withHostedGroup([String(repeating: "wrap me across several lines. ", count: 4)]) { _, labels, group in
                let label = labels[0]
                group.selectAll()
                let proxy = try #require(label.inputProxy)
                let range = try #require(proxy.selectedTextRange)
                let before = proxy.selectionRects(for: range).map(\.rect)
                label.frame.size.width = 180
                performLayoutPass(label)
                let after = proxy.selectionRects(for: range).map(\.rect)
                #expect(!before.isEmpty && !after.isEmpty && after != before)
                let selected = group.selectedPlainText()
                label.isHidden = true
                #expect(group.selectedPlainText() == selected && label.displayedSelectionHandle(.start) == nil)
                label.isHidden = false
                #expect(group.selectedPlainText() == selected && label.displayedSelectionHandle(.start) != nil)
            }

            try withHostedGroup(["First", "Second"]) { window, labels, oldGroup in
                oldGroup.selectAll()
                let other = TextLabelView(attributedText: testText("Other word"))
                other.frame = CGRect(x: 20, y: 300, width: 300, height: 45)
                other.isSelectable = true
                window.rootViewController?.view.addSubview(other)
                other.layoutIfNeeded()
                try other.longPressSelection(.began, at: #require(characterCenter(at: 1, in: other)))
                defer { other.longPressSelection(.cancelled, at: .zero) }
                #expect(other.selectedPlainText() == "Other" && !oldGroup.hasSelection)
                #expect(labels.allSatisfy { $0.displayedSelectionHandle(.start) == nil && $0.displayedSelectionHandle(.end) == nil })
            }
        }
    }
#endif
