#if !os(watchOS)

    import CoreGraphics
    import Foundation

    #if canImport(UIKit)
        import UIKit
    #elseif canImport(AppKit)
        import AppKit
    #endif

    /// Coordinates one selection spanning multiple `TextLabelView` instances in reading order.
    @MainActor
    public final class TextSelectionGroup {
        /// The selected range within one member label.
        public struct Segment {
            public let label: TextLabelView
            public let range: NSRange
        }

        struct Position: Comparable {
            var member: Int
            var offset: Int

            static func < (lhs: Position, rhs: Position) -> Bool {
                (lhs.member, lhs.offset) < (rhs.member, rhs.offset)
            }
        }

        struct Selection: Equatable {
            var start: Position
            var end: Position
        }

        private struct WeakLabel {
            weak var label: TextLabelView?
        }

        private var members: [WeakLabel] = [] {
            didSet {
                memberIndices = Dictionary(
                    members.enumerated().compactMap { index, box in box.label.map { (ObjectIdentifier($0), index) } },
                    uniquingKeysWith: { first, _ in first },
                )
            }
        }

        private var memberIndices: [ObjectIdentifier: Int] = [:]
        private(set) var selection: Selection?

        #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(visionOS)
            var systemSelectionDisplayStorage: AnyObject?
        #endif

        /// Separator inserted between adjacent members in copied text (default: `"\n"`).
        public var separator: (_ previous: TextLabelView, _ next: TextLabelView) -> String = { _, _ in "\n" }
        public weak var delegate: TextSelectionGroupDelegate?

        public init(labels: [TextLabelView] = []) {
            self.labels = labels
        }

        /// The member labels in reading order. Reassigning clears existing selections.
        public var labels: [TextLabelView] {
            get { members.compactMap(\.label) }
            set {
                clearSelection()
                #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(visionOS)
                    if #available(iOS 17.0, *) {
                        (systemSelectionDisplayStorage as? SystemSelectionDisplay)?.detach()
                    }
                    systemSelectionDisplayStorage = nil
                #endif
                labels.filter { old in !newValue.contains { $0 === old } }.forEach { $0.selectionGroup = nil }
                for label in newValue where label.selectionGroup !== self {
                    if let oldGroup = label.selectionGroup, let idx = oldGroup.index(of: label) {
                        oldGroup.clearSelection()
                        oldGroup.members.remove(at: idx)
                        label.selectionGroup = nil
                    }
                    label.clearSelection()
                    label.selectionGroup = self
                }
                var seen = Set<ObjectIdentifier>()
                members = newValue.filter { seen.insert(ObjectIdentifier($0)).inserted }.map { WeakLabel(label: $0) }
            }
        }

        /// Selected segments in reading order, one per member with selected text.
        public var selectedSegments: [Segment] {
            guard let selection else { return [] }
            return (selection.start.member ... selection.end.member).compactMap { member in
                guard let label = memberLabel(at: member), let range = part(of: member, in: selection) else { return nil }
                return Segment(label: label, range: range)
            }
        }

        public var hasSelection: Bool {
            selection != nil
        }

        public func clearSelection() {
            setSelection(nil, presentsMenu: false)
        }

        /// Selects the text of every selectable member.
        public func selectAll() {
            setSelection(entireSelection, presentsMenu: true)
        }

        /// Selected text across all members, joined by `separator`, with attachment representations applied.
        public func selectedAttributedText() -> NSAttributedString? {
            guard let selection else { return nil }
            let result = NSMutableAttributedString()
            var previous: TextLabelView?
            for label in (selection.start.member ... selection.end.member).compactMap(memberLabel) where label.isSelectable {
                if let previous {
                    result.append(NSAttributedString(string: separator(previous, label)))
                }
                if let text = label.selectedAttributedText() {
                    result.append(text)
                }
                previous = label
            }
            return result.length > 0 ? result : nil
        }

        public func selectedPlainText() -> String? {
            selectedAttributedText()?.string
        }

        /// Copies the selected text to the pasteboard and returns it.
        @discardableResult
        public func copySelection() -> NSAttributedString {
            guard let text = selectedAttributedText(), let label = selectedSegments.first?.label else { return .init() }
            label.writeToPasteboard(text.string)
            return text
        }

        // MARK: - Internal

        func index(of label: TextLabelView) -> Int? {
            guard let index = memberIndices[ObjectIdentifier(label)], members[index].label === label else { return nil }
            return index
        }

        func memberLabel(at member: Int) -> TextLabelView? {
            members.indices.contains(member) ? members[member].label : nil
        }

        private func length(of member: Int) -> Int {
            guard let label = memberLabel(at: member), label.isSelectable else { return 0 }
            return label.attributedText.length
        }

        private var entireSelection: Selection? {
            members.indices.last.flatMap { normalizedSelection(from: Position(member: 0, offset: 0), to: Position(member: $0, offset: length(of: $0))) }
        }

        func part(of member: Int, in selection: Selection) -> NSRange? {
            guard (selection.start.member ... selection.end.member).contains(member) else { return nil }
            let lower = member == selection.start.member ? selection.start.offset : 0
            let upper = member == selection.end.member ? selection.end.offset : length(of: member)
            return upper > lower ? NSRange(location: lower, length: upper - lower) : nil
        }

        func normalizedSelection(from anchor: Position, to focus: Position) -> Selection? {
            var start = min(anchor, focus)
            var end = max(anchor, focus)
            while start.member < end.member, start.offset >= length(of: start.member) {
                start = Position(member: start.member + 1, offset: 0)
            }
            while end.member > start.member, end.offset <= 0 {
                end = Position(member: end.member - 1, offset: length(of: end.member - 1))
            }
            return start < end ? Selection(start: start, end: end) : nil
        }

        var menuLabel: TextLabelView? {
            selection.flatMap { memberLabel(at: $0.end.member) }
        }

        func showsHandle(_ isStart: Bool, in label: TextLabelView) -> Bool {
            guard let selection, let member = index(of: label) else { return false }
            return member == (isStart ? selection.start.member : selection.end.member)
        }

        func setSelection(_ newValue: Selection?, presentsMenu: Bool) {
            let oldValue = selection
            guard newValue != oldValue else { return }
            selection = newValue

            let bounds = [oldValue, newValue].compactMap(\.self)
            let affected = bounds.reduce(into: Set<Int>()) { $0.formUnion($1.start.member ... $1.end.member) }
            let handleMembers = Set(bounds.flatMap { [$0.start.member, $0.end.member] })
            for member in affected.sorted() {
                guard let label = memberLabel(at: member) else { continue }
                let newPart = newValue.flatMap { part(of: member, in: $0) }
                if newPart != label.selectionRange || handleMembers.contains(member) {
                    label.applyGroupSegment(newPart)
                }
            }
            delegate?.textSelectionGroupDidChangeSelection(self)
            if newValue == nil {
                hideMenu()
            } else if presentsMenu {
                presentSelection()
            }
        }

        func select(_ range: NSRange?, in label: TextLabelView, presentsMenu: Bool) {
            guard let member = index(of: label), let range = NSRange.sanitized(range, within: label.attributedText.length) else {
                clearSelection()
                return
            }
            setSelection(normalizedSelection(from: .init(member: member, offset: range.location), to: .init(member: member, offset: NSMaxRange(range))), presentsMenu: presentsMenu)
        }

        func position(atWindowPoint point: CGPoint) -> Position? {
            let nearest = members.enumerated().compactMap { member, box -> (Int, TextLabelView, CGPoint, CGFloat)? in
                guard let label = box.label, label.isSelectable, label.window != nil, !label.isHidden else { return nil }
                let local = label.convert(point, from: nil)
                let dx = max(label.bounds.minX - local.x, 0, local.x - label.bounds.maxX)
                let dy = max(label.bounds.minY - local.y, 0, local.y - label.bounds.maxY)
                return (member, label, local, hypot(dx, dy))
            }.min { $0.3 < $1.3 }
            guard let (member, label, local, _) = nearest, let offset = label.nearestTextIndexAtPoint(local) else { return nil }
            return Position(member: member, offset: offset)
        }

        func extendDrag(from anchorPoint: CGPoint, in label: TextLabelView, toWindowPoint point: CGPoint) {
            guard let member = index(of: label), let anchorOffset = label.nearestTextIndexAtPoint(anchorPoint),
                  let focus = position(atWindowPoint: point)
            else { return }
            setSelection(normalizedSelection(from: Position(member: member, offset: anchorOffset), to: focus), presentsMenu: true)
        }

        func moveEnd(isStart: Bool, toWindowPoint point: CGPoint) {
            guard let current = selection, let target = position(atWindowPoint: point) else { return }
            let start = isStart ? (target < current.end ? target : stepped(current.end, forward: false)) : current.start
            let end = isStart ? current.end : (current.start < target ? target : stepped(current.start, forward: true))
            setSelection(normalizedSelection(from: start, to: end) ?? current, presentsMenu: false)
        }

        private func stepped(_ p: Position, forward: Bool) -> Position {
            let step = forward ? 1 : -1
            if (0 ... length(of: p.member)).contains(p.offset + step) {
                return Position(member: p.member, offset: p.offset + step)
            }
            let nextMember = p.member + step
            guard members.indices.contains(nextMember) else { return p }
            let len = length(of: nextMember)
            return Position(member: nextMember, offset: forward ? min(1, len) : max(len - 1, 0))
        }

        func presentSelection() {
            guard let label = menuLabel else { return }
            label.broadcastSelection()
            #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
                label.showSelectionMenuController()
            #endif
        }

        func hideMenu() {
            #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
                members.forEach { $0.label?.hideSelectionMenuController() }
            #endif
        }

        var isEntireTextSelected: Bool {
            selection != nil && selection == entireSelection
        }

        func selectionRects(in view: PlatformView) -> [CGRect] {
            selectedSegments
                .filter { $0.label.window != nil && $0.label.window === view.window }
                .flatMap { segment in
                    segment.label.textLayout.rects(for: segment.range).map {
                        segment.label.convert(segment.label.convertRectFromTextLayout($0, insetForInteraction: true), to: view)
                    }
                }
        }
    }

    // MARK: - Delegate

    @MainActor
    public protocol TextSelectionGroupDelegate: AnyObject {
        /// Called whenever the group's selection changes.
        func textSelectionGroupDidChangeSelection(_ group: TextSelectionGroup)

        /// Called while a drag extends the selection, with `location` in `label`'s coordinates.
        func textSelectionGroup(_ group: TextSelectionGroup, didDragSelectionIn label: TextLabelView, at location: CGPoint)

        #if canImport(UIKit) && !os(tvOS)
            /// Returns the edit menu for the group's selection, or `nil` for the system menu.
            @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
            func textSelectionGroup(_ group: TextSelectionGroup, editMenuForSuggestedActions suggestedActions: [UIMenuElement]) -> UIMenu?
        #elseif canImport(AppKit)
            /// Returns the context menu for the group's selection, or `nil` to use `menu`.
            func textSelectionGroup(_ group: TextSelectionGroup, menu: NSMenu, event: NSEvent) -> NSMenu?
        #endif
    }

    public extension TextSelectionGroupDelegate {
        func textSelectionGroupDidChangeSelection(_: TextSelectionGroup) {}
        func textSelectionGroup(_: TextSelectionGroup, didDragSelectionIn _: TextLabelView, at _: CGPoint) {}

        #if canImport(UIKit) && !os(tvOS)
            @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
            func textSelectionGroup(_: TextSelectionGroup, editMenuForSuggestedActions _: [UIMenuElement]) -> UIMenu? {
                nil
            }
        #elseif canImport(AppKit)
            func textSelectionGroup(_: TextSelectionGroup, menu _: NSMenu, event _: NSEvent) -> NSMenu? {
                nil
            }
        #endif
    }

#endif // !os(watchOS)
