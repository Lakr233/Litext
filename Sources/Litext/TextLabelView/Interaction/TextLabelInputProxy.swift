#if canImport(UIKit) && !os(tvOS) && !os(watchOS)

    import UIKit

    /// Read-only `UITextInput` proxy backing the system text menu and projecting a
    /// `TextSelectionGroup` as one document in their common ancestor's coordinate space.
    @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
    @MainActor
    final class TextLabelInputProxy: UIView, UITextInteractionDelegate, UITextInput {
        weak var label: TextLabelView?
        weak var inputDelegate: UITextInputDelegate?
        private let textInteraction = UITextInteraction(for: .nonEditable)
        lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
        var markedTextStyle: [NSAttributedString.Key: Any]?
        let markedTextRange: UITextRange? = nil
        let beginningOfDocument: UITextPosition = TextLabelTextPosition(0)

        var autocorrectionType: UITextAutocorrectionType = .no
        var spellCheckingType: UITextSpellCheckingType = .no
        var smartQuotesType: UITextSmartQuotesType = .no
        var smartDashesType: UITextSmartDashesType = .no
        var smartInsertDeleteType: UITextSmartInsertDeleteType = .no

        #if !targetEnvironment(macCatalyst)
            private(set) lazy var editMenuInteraction: UIEditMenuInteraction = {
                let interaction = UIEditMenuInteraction(delegate: label)
                addInteraction(interaction)
                return interaction
            }()
        #endif

        init(label: TextLabelView) {
            self.label = label
            super.init(frame: label.bounds)
            autoresizingMask = [.flexibleWidth, .flexibleHeight]
            backgroundColor = .clear
            isAccessibilityElement = false
            accessibilityElementsHidden = true
            #if targetEnvironment(macCatalyst)
                isUserInteractionEnabled = true
            #else
                isUserInteractionEnabled = false
            #endif
            textInteraction.textInput = self
            textInteraction.delegate = self
            addInteraction(textInteraction)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        func interactionShouldBegin(_: UITextInteraction, at _: CGPoint) -> Bool {
            false
        }

        override var canBecomeFirstResponder: Bool {
            label?.isSelectable == true
        }

        override func copy(_: Any?) {
            label?.copySelectionOrNestedSelection()
        }

        override func selectAll(_: Any?) {
            guard let label else { return }
            label.selectAll()
            DispatchQueue.main.async { [weak label] in label?.showSelectionMenuController() }
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            guard let label, label.isSelectable else { return false }
            guard label.hasCommandSelection else {
                return action == #selector(selectAll(_:)) && label.selectAllRange() != nil
            }
            switch action {
            case #selector(copy(_:)): return true
            case #selector(selectAll(_:)): return !label.isEntireTextSelected
            case #selector(cut(_:)), #selector(paste(_:)), #selector(delete(_:)): return false
            default: return super.canPerformAction(action, withSender: sender)
            }
        }

        func performSelectionChange(_ change: () -> Void) {
            inputDelegate?.selectionWillChange(self)
            change()
            inputDelegate?.selectionDidChange(self)
        }

        // MARK: - Document Projection

        var documentLabels: [TextLabelView] {
            guard let label else { return [] }
            #if !targetEnvironment(macCatalyst) && !os(visionOS)
                if #available(iOS 17.0, *), let group = label.selectionGroup {
                    return group.labels.filter(\.isSelectable)
                }
            #endif
            return [label]
        }

        var documentEntries: [(label: TextLabelView, offset: Int, length: Int)] {
            let labels = documentLabels
            let group = label?.selectionGroup
            var offset = 0
            return labels.indices.map { i in
                if i > 0, let group {
                    offset += (group.separator(labels[i - 1], labels[i]) as NSString).length
                }
                let length = labels[i].attributedText.length
                defer { offset += length }
                return (labels[i], offset, length)
            }
        }

        var documentLength: Int {
            documentEntries.last.map { $0.offset + $0.length } ?? 0
        }

        var documentString: NSString {
            let labels = documentLabels
            guard labels.count > 1, let group = label?.selectionGroup else {
                return (labels.first?.attributedText.string ?? "") as NSString
            }
            return labels.indices.reduce(into: "") { acc, i in
                if i > 0 {
                    acc += group.separator(labels[i - 1], labels[i])
                }
                acc += labels[i].attributedText.string
            } as NSString
        }

        func documentOffset(in label: TextLabelView) -> Int {
            documentEntries.first { $0.label === label }?.offset ?? 0
        }

        var documentSelectionRange: NSRange? {
            let entries = documentEntries
            guard entries.count > 1, let group = label?.selectionGroup, let selection = group.selection,
                  let first = entries.first(where: { $0.label === group.memberLabel(at: selection.start.member) }),
                  let last = entries.first(where: { $0.label === group.memberLabel(at: selection.end.member) })
            else { return label?.selectionRange }
            let start = first.offset + selection.start.offset
            return NSRange(location: start, length: last.offset + selection.end.offset - start)
        }

        func documentPosition(at index: Int, preferPrevious: Bool = false) -> (label: TextLabelView, index: Int)? {
            let entries = documentEntries
            for (order, entry) in entries.enumerated() {
                let end = entry.offset + entry.length
                if index < end || (index == end && preferPrevious) || order == entries.count - 1 {
                    return (entry.label, min(max(0, index - entry.offset), entry.length))
                }
                if preferPrevious, index < entries[order + 1].offset {
                    return (entry.label, entry.length)
                }
            }
            return nil
        }

        var textInputView: UIView {
            #if !targetEnvironment(macCatalyst) && !os(visionOS)
                guard #available(iOS 17.0, *), let label else { return self }
                guard let window = label.window else { return label }
                var candidate: UIView = label
                for member in documentLabels where member.window === window {
                    while !member.isDescendant(of: candidate), let parent = candidate.superview {
                        candidate = parent
                    }
                }
                return candidate
            #else
                return self
            #endif
        }

        func documentPosition(at point: CGPoint) -> Int? {
            guard let label else { return nil }
            if documentLabels.count > 1, let group = label.selectionGroup,
               let pos = group.position(atWindowPoint: textInputView.convert(point, to: nil)),
               let member = group.memberLabel(at: pos.member)
            {
                return documentOffset(in: member) + pos.offset
            }
            return label.nearestTextIndexAtPoint(textInputView.convert(point, to: label))
        }

        func documentRects(for range: NSRange) -> [CGRect] {
            let view = textInputView
            let window = view.window
            return documentEntries.flatMap { entry -> [CGRect] in
                let lower = max(range.location, entry.offset)
                let upper = min(NSMaxRange(range), entry.offset + entry.length)
                guard lower < upper, entry.label.window === window else { return [] }
                return entry.label.textLayout.rects(for: NSRange(location: lower - entry.offset, length: upper - lower)).map {
                    entry.label.convert(entry.label.viewRect(fromLayoutRect: $0), to: view)
                }
            }
        }

        // MARK: - UITextInput

        private func index(of position: UITextPosition) -> Int? {
            (position as? TextLabelTextPosition)?.index
        }

        private func clamped(_ index: Int) -> Int {
            min(max(index, 0), documentLength)
        }

        func text(in range: UITextRange) -> String? {
            guard let label, let range = (range as? TextLabelTextRange)?.range else { return nil }
            if range == documentSelectionRange {
                return label.commandSelectedText()?.string
            }
            let text = documentString
            return NSRange.sanitized(range, within: text.length).map(text.substring(with:))
        }

        func replace(_: UITextRange, withText _: String) {}

        func editMenu(for _: UITextRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            label?.selectionMenu(suggestedActions: suggestedActions)
        }

        var selectedTextRange: UITextRange? {
            get { documentSelectionRange.map(TextLabelTextRange.init) }
            set {
                // Accept a non-empty range the system picks (e.g. Look Up); ignore carets.
                guard let label, let range = (newValue as? TextLabelTextRange)?.range, range.length > 0 else { return }
                if documentLabels.count > 1, let group = label.selectionGroup,
                   let start = documentPosition(at: range.location),
                   let end = documentPosition(at: NSMaxRange(range), preferPrevious: true),
                   let startMember = group.index(of: start.label), let endMember = group.index(of: end.label)
                {
                    group.setSelection(
                        group.normalizedSelection(from: .init(member: startMember, offset: start.index), to: .init(member: endMember, offset: end.index)),
                        presentsMenu: false,
                    )
                } else {
                    label.setSelectionRange(range, presentsMenu: false)
                }
            }
        }

        func setMarkedText(_: String?, selectedRange _: NSRange) {}
        func unmarkText() {}

        var endOfDocument: UITextPosition {
            TextLabelTextPosition(documentLength)
        }

        func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
            guard let from = index(of: fromPosition), let to = index(of: toPosition) else { return nil }
            let start = clamped(min(from, to))
            return TextLabelTextRange(NSRange(location: start, length: clamped(max(from, to)) - start))
        }

        func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
            guard let idx = index(of: position), (0 ... documentLength).contains(idx + offset) else { return nil }
            return TextLabelTextPosition(idx + offset)
        }

        func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
            guard let idx = index(of: position) else { return nil }
            switch direction {
            case .left: return self.position(from: position, offset: -offset)
            case .right: return self.position(from: position, offset: offset)
            case .up, .down:
                let caret = caretRect(for: position)
                guard !caret.isNull else { return nil }
                let step = caret.height * CGFloat(offset)
                let y = direction == .up ? caret.midY - step : caret.midY + step
                return documentPosition(at: CGPoint(x: caret.midX, y: y)).map(TextLabelTextPosition.init) ?? TextLabelTextPosition(idx)
            @unknown default: return nil
            }
        }

        func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
            let (lhs, rhs) = (index(of: position) ?? 0, index(of: other) ?? 0)
            return lhs < rhs ? .orderedAscending : lhs > rhs ? .orderedDescending : .orderedSame
        }

        func offset(from: UITextPosition, to toPosition: UITextPosition) -> Int {
            (index(of: toPosition) ?? 0) - (index(of: from) ?? 0)
        }

        func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
            direction == .left || direction == .up ? range.start : range.end
        }

        func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
            guard let idx = index(of: position) else { return nil }
            let pos = clamped(idx)
            return direction == .left || direction == .up
                ? TextLabelTextRange(NSRange(location: 0, length: pos))
                : TextLabelTextRange(NSRange(location: pos, length: documentLength - pos))
        }

        func baseWritingDirection(for _: UITextPosition, in _: UITextStorageDirection) -> NSWritingDirection {
            .natural
        }

        func setBaseWritingDirection(_: NSWritingDirection, for _: UITextRange) {}

        func firstRect(for range: UITextRange) -> CGRect {
            guard let range = (range as? TextLabelTextRange)?.range else { return .null }
            return documentRects(for: range).first ?? caretRect(for: TextLabelTextPosition(range.location))
        }

        func caretRect(for position: UITextPosition) -> CGRect {
            guard let idx = index(of: position) else { return .null }
            let isEnd = documentSelectionRange.map { $0.length > 0 && NSMaxRange($0) == idx } ?? false
            guard let pos = documentPosition(at: clamped(idx), preferPrevious: isEnd) else { return .null }
            let lineChar = isEnd || pos.index == pos.label.attributedText.length ? max(pos.index - 1, 0) : pos.index
            guard let rect = pos.label.textLayout.caretRect(at: pos.index, onLineOf: lineChar) else { return .null }
            var converted = pos.label.viewRect(fromLayoutRect: rect)
            converted.size.width = max(1, converted.width)
            return pos.label.convert(converted, to: textInputView)
        }

        func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
            guard let range = (range as? TextLabelTextRange)?.range else { return [] }
            let rects = documentRects(for: range)
            return rects.enumerated().map { TextLabelSelectionRect(rect: $1, containsStart: $0 == 0, containsEnd: $0 == rects.count - 1) }
        }

        func closestPosition(to point: CGPoint) -> UITextPosition? {
            documentPosition(at: point).map(TextLabelTextPosition.init)
        }

        func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? {
            guard let idx = documentPosition(at: point), let range = (range as? TextLabelTextRange)?.range else { return nil }
            return TextLabelTextPosition(min(max(idx, range.location), NSMaxRange(range)))
        }

        func characterRange(at point: CGPoint) -> UITextRange? {
            guard let idx = documentPosition(at: point), idx < documentLength else { return nil }
            return TextLabelTextRange(documentString.rangeOfComposedCharacterSequence(at: idx))
        }

        var hasText: Bool {
            documentLength > 0
        }

        func insertText(_: String) {}
        func deleteBackward() {}
    }

    @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
    final class TextLabelTextPosition: UITextPosition {
        let index: Int
        init(_ index: Int) {
            self.index = index
        }
    }

    @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
    final class TextLabelTextRange: UITextRange {
        let range: NSRange
        init(_ range: NSRange) {
            self.range = range
        }

        override var start: UITextPosition {
            TextLabelTextPosition(range.location)
        }

        override var end: UITextPosition {
            TextLabelTextPosition(NSMaxRange(range))
        }

        override var isEmpty: Bool {
            range.length == 0
        }
    }

    @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
    final class TextLabelSelectionRect: UITextSelectionRect {
        private let storedRect: CGRect
        private let storedContainsStart: Bool
        private let storedContainsEnd: Bool

        init(rect: CGRect, containsStart: Bool, containsEnd: Bool) {
            storedRect = rect
            storedContainsStart = containsStart
            storedContainsEnd = containsEnd
        }

        override var rect: CGRect {
            storedRect
        }

        override var writingDirection: NSWritingDirection {
            .natural
        }

        override var containsStart: Bool {
            storedContainsStart
        }

        override var containsEnd: Bool {
            storedContainsEnd
        }

        override var isVertical: Bool {
            false
        }
    }

    // MARK: - System Text Menu

    extension TextLabelView {
        @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
        var inputProxy: TextLabelInputProxy? {
            if inputProxyStorage == nil, isSelectable {
                let proxy = TextLabelInputProxy(label: self)
                proxy.frame = bounds
                // Store before inserting so a synchronous re-entrant hit-test
                // during UIHoverEvent delivery (iPadOS 27+) sees the proxy and
                // does not recurse until stack overflow.
                inputProxyStorage = proxy
                // Under attachment views and selection handles.
                insertSubview(proxy, at: 0)
            }
            return existingInputProxy
        }

        @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
        var existingInputProxy: TextLabelInputProxy? {
            inputProxyStorage as? TextLabelInputProxy
        }

        func removeInputProxyIfNotSelectable() {
            guard !isSelectable, let proxy = inputProxyStorage else { return }
            hideSelectionMenuController()
            proxy.resignFirstResponder()
            proxy.removeFromSuperview()
            inputProxyStorage = nil
        }

        @discardableResult
        func becomeSelectionFirstResponder() -> Bool {
            let target: UIResponder = if #available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *), let proxy = inputProxy {
                proxy
            } else {
                self
            }
            return target.isFirstResponder || target.becomeFirstResponder()
        }

        func performSelectionChange(_ change: () -> Void) {
            // Without a proxy the system is not reading the selection.
            if #available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *), let proxy = existingInputProxy {
                proxy.performSelectionChange(change)
            } else {
                change()
            }
        }

        @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
        func selectionMenu(suggestedActions: [UIMenuElement]) -> UIMenu? {
            let actions = Self.removingEditingCommands(from: suggestedActions)
            let custom = if let selectionGroup {
                selectionGroup.delegate?.textSelectionGroup(selectionGroup, editMenuForSuggestedActions: actions)
            } else {
                selectionRange.flatMap { delegate?.textLabelView(self, editMenuForSelection: $0, suggestedActions: actions) }
            }
            return custom ?? UIMenu(children: actions)
        }

        @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
        private static func removingEditingCommands(from elements: [UIMenuElement]) -> [UIMenuElement] {
            let excluded: Set<Selector> = [
                #selector(UIResponderStandardEditActions.cut(_:)), #selector(UIResponderStandardEditActions.paste(_:)),
                #selector(UIResponderStandardEditActions.delete(_:)), #selector(UIResponderStandardEditActions.pasteAndMatchStyle(_:)),
            ]
            return elements.compactMap {
                if let command = $0 as? UICommand {
                    return excluded.contains(command.action) ? nil : command
                }
                guard let menu = $0 as? UIMenu else { return $0 }
                let children = removingEditingCommands(from: menu.children)
                return children.isEmpty ? nil : menu.replacingChildren(children)
            }
        }
    }

#endif
