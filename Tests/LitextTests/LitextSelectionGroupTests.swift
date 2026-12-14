//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if !os(watchOS) && !os(tvOS)

    @testable import Litext
    import Testing

    #if canImport(UIKit)
        import UIKit
    #else
        import AppKit
    #endif

    @MainActor
    @Suite(.serialized)
    struct `Selection group` {
        private let window = makeTestWindow(size: CGSize(width: 400, height: 400))
        private let cells: [TextLabelView]
        private let group = TextSelectionGroup()

        init() {
            #if canImport(UIKit)
                window.isHidden = false
                #if !targetEnvironment(macCatalyst)
                    TestWindows.keepAlive(window)
                #endif
            #endif
            cells = makeSelectableCells(["Feature", "Status", "Bold", "Done"], frames: (0 ..< 4).map { CGRect(x: CGFloat($0 % 2) * 200, y: CGFloat($0 / 2) * 100, width: 180, height: 40) }, in: window)
            group.labels = cells
            let cells = cells
            group.separator = { prev, next in (cells.firstIndex { $0 === prev } ?? 0) / 2 == (cells.firstIndex { $0 === next } ?? 0) / 2 ? "\t" : "\n" }
        }

        private func windowPoint(in label: TextLabelView, atCharacter index: Int) -> CGPoint {
            label.convert(characterCenter(at: index, in: label)!, to: nil)
        }

        private var ranges: [NSRange?] {
            cells.map(\.selectionRange)
        }

        @Test func `membership, select all, single member, and normalization`() throws {
            #expect(group.labels.count == 4 && group.labels.elementsEqual(cells, by: ===) && cells.allSatisfy { $0.selectionGroup === group } && !group.hasSelection)

            group.selectAll()
            #expect(ranges == [NSRange(location: 0, length: 7), NSRange(location: 0, length: 6), NSRange(location: 0, length: 4), NSRange(location: 0, length: 4)])
            #expect(group.selectedPlainText() == "Feature\tStatus\nBold\tDone" && group.isEntireTextSelected && group.selectedSegments.map(\.label).elementsEqual(cells, by: ===))
            #expect(cells[1].commandSelectedText()?.string == "Feature\tStatus\nBold\tDone" && cells[1].hasCommandSelection && cells[1].isEntireTextSelected)

            cells[3].clearSelection()
            #expect(ranges == [nil, nil, nil, nil] && !group.hasSelection)

            cells[2].selectionRange = NSRange(location: 1, length: 2)
            #expect(ranges == [nil, nil, NSRange(location: 1, length: 2), nil] && group.selectedPlainText() == "ol" && !group.isEntireTextSelected && cells[0].commandSelectedText()?.string == "ol")

            let pos = try #require(group.position(atWindowPoint: cells[2].convert(CGPoint(x: cells[2].bounds.maxX + 4, y: 20), to: nil)))
            #expect(pos.member == 2 && pos.offset == 4)
            #expect(group.normalizedSelection(from: .init(member: 0, offset: 7), to: .init(member: 2, offset: 0)) == .init(start: .init(member: 1, offset: 0), end: .init(member: 1, offset: 6)))
            #expect(group.normalizedSelection(from: .init(member: 0, offset: 7), to: .init(member: 1, offset: 0)) == nil)
        }

        @Test func `drag across members and moveEnd keep valid selection`() throws {
            let anchor = cells[1].convert(windowPoint(in: cells[1], atCharacter: 0), from: nil)
            cells[1].interactionState.initialTouchLocation = CGPoint(x: anchor.x + 4, y: anchor.y)
            let anchorIndex = try #require(cells[1].nearestTextIndexAtPoint(cells[1].interactionState.initialTouchLocation))
            let target = windowPoint(in: cells[2], atCharacter: 1)
            group.extendDrag(from: cells[1].interactionState.initialTouchLocation, in: cells[1], toWindowPoint: target)
            let focus = try #require(cells[2].nearestTextIndexAtPoint(cells[2].convert(target, from: nil)))
            #expect(ranges == [nil, NSRange(location: anchorIndex, length: 6 - anchorIndex), NSRange(location: 0, length: focus), nil])
            #expect(group.selectedPlainText()?.hasSuffix("\n" + String("Bold".prefix(focus))) == true)

            group.extendDrag(from: cells[1].interactionState.initialTouchLocation, in: cells[1], toWindowPoint: windowPoint(in: cells[0], atCharacter: 0))
            #expect(cells[0].selectionRange != nil && cells[1].selectionRange == NSRange(location: 0, length: anchorIndex) && cells[2].selectionRange == nil)

            group.selectAll()
            group.moveEnd(isStart: false, toWindowPoint: windowPoint(in: cells[0], atCharacter: 0))
            #expect(group.selectedPlainText() == "F")
            group.moveEnd(isStart: false, toWindowPoint: windowPoint(in: cells[3], atCharacter: 3))
            #expect(cells[3].selectionRange != nil)
            group.moveEnd(isStart: true, toWindowPoint: windowPoint(in: cells[3], atCharacter: 3))
            #expect(cells[0].selectionRange == nil && group.selectedSegments.count == 1)
        }

        @Test func `deduplication, mutations, unselectable members, delegate, and weak retention`() throws {
            let outsider = TextLabelView(attributedText: NSAttributedString(string: "Outside"))
            outsider.isSelectable = true; outsider.frame = CGRect(x: 0, y: 300, width: 200, height: 40)
            cells[0].superview?.addSubview(outsider); performLayoutPass(outsider)
            group.selectAll(); outsider.selectionRange = NSRange(location: 0, length: 3)
            #expect(!group.hasSelection && ranges == [nil, nil, nil, nil])
            group.selectAll(); #expect(outsider.selectionRange == nil && group.hasSelection)

            cells[0].selectionRange = NSRange(location: 0, length: 3)
            cells[3].attributedText = NSAttributedString(string: "Done!"); #expect(group.hasSelection)
            cells[0].attributedText = NSAttributedString(string: "Feature!"); #expect(!group.hasSelection)

            let superview = cells[0].superview
            cells[0].selectionRange = NSRange(location: 0, length: 3)
            cells[3].removeFromSuperview(); #expect(group.hasSelection)
            superview?.addSubview(cells[3]); #expect(group.hasSelection)
            cells[0].removeFromSuperview(); #expect(!group.hasSelection)
            superview?.addSubview(cells[0])

            cells[0].attributedText = testText("Feature"); cells[3].attributedText = testText("")
            cells[0].isSelectable = false; group.selectAll()
            #expect(ranges == [nil, NSRange(location: 0, length: 6), NSRange(location: 0, length: 4), nil] && group.isEntireTextSelected && group.selectedPlainText() == "Status\nBold")
            cells[3].isSelectable = false; #expect(group.hasSelection)
            cells[2].isSelectable = false; #expect(!group.hasSelection)
            #expect(try #require(group.position(atWindowPoint: windowPoint(in: cells[2], atCharacter: 1))).member != 2)

            cells.forEach { $0.attributedText = NSAttributedString(string: "") }; group.selectAll()
            #expect(!group.hasSelection && !cells[0].hasCommandSelection)

            for (c, t) in zip(cells, ["Feature", "Status", "Bold", "Done"]) {
                c.attributedText = testText(t); c.isSelectable = true
            }
            final class Delegate: TextSelectionGroupDelegate {
                var changes = 0
                func textSelectionGroupDidChangeSelection(_: TextSelectionGroup) {
                    changes += 1
                }
            }
            let delegate = Delegate(); group.delegate = delegate
            group.selectAll(); group.selectAll(); #expect(delegate.changes == 1)
            group.clearSelection(); #expect(delegate.changes == 2)

            group.selectAll()
            let other = TextSelectionGroup(labels: [cells[0], cells[1]])
            #expect(!group.hasSelection && group.labels.elementsEqual([cells[2], cells[3]], by: ===) && cells[0].selectionGroup === other)
            group.labels = []; #expect(cells[2].selectionGroup == nil)
            cells[2].selectionRange = NSRange(location: 0, length: 2); #expect(cells[2].selectionRange == NSRange(location: 0, length: 2))

            let released = autoreleasepool { () -> WeakBox<TextLabelView> in
                let label = TextLabelView(attributedText: NSAttributedString(string: "Gone"))
                group.labels = cells + [label]; return WeakBox(label)
            }
            #if canImport(UIKit)
                evictCoreTextLastTypesetAttributes()
            #endif
            #expect(released.value == nil && group.labels.count == 4)
            group.selectAll(); #expect(group.selectedPlainText() == "Feature\tStatus\nBold\tDone")
        }
    }

    #if canImport(UIKit)
        @MainActor
        @Suite(.serialized)
        struct `Selection group on UIKit` {
            private let window = makeTestWindow(size: CGSize(width: 400, height: 400))
            private let cells: [TextLabelView]
            private let group = TextSelectionGroup()

            init() {
                #if !targetEnvironment(macCatalyst)
                    TestWindows.keepAlive(window)
                #endif
                let controller = UIViewController(); window.rootViewController = controller; window.isHidden = false
                cells = ["Alpha", "Beta", "Gamma"].enumerated().map { i, t in
                    let l = TextLabelView(attributedText: testText(t)); l.isSelectable = true
                    l.frame = CGRect(x: 20, y: 40 + CGFloat(i) * 60, width: 200, height: 40)
                    controller.view.addSubview(l); l.layoutIfNeeded(); return l
                }
                group.labels = cells
            }

            #if !targetEnvironment(macCatalyst)
                private func visibleHandle(_ kind: SelectionHandle.Kind, in label: TextLabelView) -> UIView? {
                    #if !os(visionOS)
                        return label.displayedSelectionHandle(kind)
                    #else
                        let h = label.selectionHandle(kind); return h.isHidden ? nil : h
                    #endif
                }

                @Test func `handles span first-to-last member and drag across members`() {
                    group.selectAll()
                    #expect(visibleHandle(.start, in: cells[0]) != nil && visibleHandle(.end, in: cells[0]) == nil && visibleHandle(.start, in: cells[1]) == nil && visibleHandle(.end, in: cells[1]) == nil && visibleHandle(.start, in: cells[2]) == nil && visibleHandle(.end, in: cells[2]) != nil)

                    let label = cells[2]
                    label.selectionHandleDidBeginDrag(.end)
                    label.selectionHandleDidMove(.end, toLocationInSuperView: cells[0].convert(CGPoint(x: cells[0].bounds.maxX - 2, y: 20), to: label))
                    #expect(cells[2].selectionRange == nil && visibleHandle(.end, in: cells[0]) != nil && label.selectionHandleGrabGesture?.window === window)
                    label.selectionHandleDidEndDrag(.end)
                    #expect(label.selectionHandleGrabGesture?.window == nil && group.selectedPlainText() == "Alpha")
                }
            #endif

            @Test func `text input, menu rects, and group menu delegate cover full selection`() throws {
                group.selectAll()
                let rects = group.selectionRects(in: cells[2]), union = unionRect(rects)
                #expect(rects.count == 3 && union.minY < -100 && union.maxY > 0)

                guard #available(iOS 16.0, macCatalyst 16.0, *) else { return }
                let proxy = try #require(cells[2].inputProxy)
                #expect(try proxy.text(in: #require(proxy.selectedTextRange)) == "Alpha\nBeta\nGamma")
                #expect(!proxy.canPerformAction(#selector(UIResponderStandardEditActions.selectAll(_:)), withSender: nil) && proxy.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))

                final class Delegate: TextSelectionGroupDelegate {
                    var text: String?
                    func textSelectionGroup(_ group: TextSelectionGroup, editMenuForSuggestedActions suggestedActions: [UIMenuElement]) -> UIMenu? {
                        text = group.selectedPlainText(); return UIMenu(title: "Custom", children: suggestedActions)
                    }
                }
                let delegate = Delegate(); group.delegate = delegate
                #expect(cells[1].selectionMenu(suggestedActions: [])?.title == "Custom" && delegate.text == "Alpha\nBeta\nGamma")
            }
        }
    #else
        @MainActor
        @Suite(.serialized)
        struct `Selection group on AppKit` {
            private let window = makeTestWindow(size: CGSize(width: 400, height: 300))
            private let cells: [TextLabelView]
            private let group = TextSelectionGroup()

            init() {
                cells = makeSelectableCells(["Alpha", "Beta"], frames: (0 ..< 2).map { CGRect(x: 20, y: 200 - CGFloat($0) * 60, width: 200, height: 40) }, in: window)
                group.labels = cells
            }

            @Test func `menu, services, copy, and cross-member drag work across group`() throws {
                final class Delegate: TextSelectionGroupDelegate {
                    func textSelectionGroup(_: TextSelectionGroup, menu: NSMenu, event _: NSEvent) -> NSMenu? {
                        menu.insertItem(NSMenuItem(title: "Extra", action: nil, keyEquivalent: ""), at: 0); return menu
                    }
                }
                let delegate = Delegate(); group.delegate = delegate; group.selectAll()
                let clickPt = try #require(characterCenter(at: 1, in: cells[1]))
                let menu = try #require(cells[1].menu(for: mouseEvent(.rightMouseDown, at: clickPt, in: cells[1], window: window)))
                #expect(menu.items.first?.title == "Extra" && menu.items.contains { $0.title.contains("Alpha Beta") } && group.selectedPlainText() == "Alpha\nBeta")

                #expect(cells[0].validRequestor(forSendType: .string, returnType: nil) as AnyObject? === cells[0])
                let pb = NSPasteboard(name: NSPasteboard.Name("LitextSelectionGroupTests"))
                #expect(cells[0].writeSelection(to: pb, types: [.string]) && pb.string(forType: .string) == "Alpha\nBeta")

                let start = cells[0].viewRect(fromLayoutRect: cells[0].textLayout.rects(for: NSRange(location: 2, length: 1))[0])
                let end = cells[1].viewRect(fromLayoutRect: cells[1].textLayout.rects(for: NSRange(location: 1, length: 1))[0])
                cells[0].interactionState.initialTouchLocation = CGPoint(x: start.minX, y: start.midY)
                cells[0].updateSelectionRange(withLocation: cells[0].convert(CGPoint(x: end.maxX, y: end.midY), from: cells[1]))
                #expect(cells[0].selectionRange == NSRange(location: 2, length: 3) && cells[1].selectionRange == NSRange(location: 0, length: 2) && group.selectedPlainText() == "pha\nBe")
            }
        }
    #endif

#endif
