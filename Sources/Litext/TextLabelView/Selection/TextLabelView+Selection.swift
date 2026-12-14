#if !os(watchOS)

    import CoreGraphics
    import CoreText
    import Foundation
    import QuartzCore

    #if canImport(UIKit)
        import UIKit
    #elseif canImport(AppKit)
        import AppKit
    #endif

    extension TextLabelView {
        /// Removes the selection (or the whole group's selection).
        @objc public func clearSelection() {
            if let selectionGroup {
                selectionGroup.clearSelection()
                updateSelectionLayer()
                return
            }
            if hasIdleSelectionUI {
                #if canImport(UIKit) && !os(tvOS) && !os(watchOS)
                    hideSelectionMenuController()
                #endif
                return
            }
            selectionRange = nil
            updateSelectionLayer()
        }

        /// Copies and returns the selected text (or the group's selected text).
        @discardableResult
        public func copySelection() -> NSAttributedString {
            if let selectionGroup {
                return selectionGroup.copySelection()
            }
            guard let selectedText = selectedAttributedText() else { return .init() }
            writeToPasteboard(selectedText.string)
            return selectedText.copy() as! NSAttributedString
        }

        /// The character index under `point` in view coordinates, or `nil` when empty.
        public func characterIndex(at point: CGPoint) -> Int? {
            characterIndexAtPoint(point)
        }

        /// Selects all text in this label, or across every member of its group.
        public func selectAll() {
            if let selectionGroup {
                if isSelectable {
                    selectionGroup.selectAll()
                }
            } else if let range = selectAllRange() {
                selectionRange = range
            }
        }

        /// Selects the word containing the character at `index`.
        public func selectWord(at index: Int) {
            selectWordAtIndex(index)
        }

        /// Selects the paragraph containing the character at `index`, excluding its line break.
        public func selectLine(at index: Int) {
            selectLineAtIndex(index)
        }

        /// Whether `location` in view coordinates falls within the selected text.
        public func selectionContains(_ location: CGPoint) -> Bool {
            guard let range = selectionRange, range.length > 0 else { return false }
            return textLayout.rects(for: range).contains { convertRectFromTextLayout($0, insetForInteraction: true).contains(location) }
        }

        /// The label's selected attributed text with attachments replaced by their text representations.
        public func selectedAttributedText() -> NSAttributedString? {
            guard let safeRange = NSRange.sanitized(selectionRange, within: textLayout.attributedString.length) else { return nil }
            let mutableResult = NSMutableAttributedString(attributedString: textLayout.attributedString.attributedSubstring(from: safeRange))
            mutableResult.enumerateAttribute(.litextAttachment, in: NSRange(location: 0, length: mutableResult.length), options: []) { value, range, _ in
                if let attachment = value as? TextLabel.Attachment {
                    mutableResult.replaceCharacters(in: range, with: attachment.attributedStringRepresentation())
                }
            }
            return mutableResult
        }

        /// The plain string of `selectedAttributedText()`.
        public func selectedPlainText() -> String? {
            selectedAttributedText()?.string
        }

        func selectWordAtIndex(_ index: Int) {
            selectBoundary(at: index) { $0.rangeOfWord(at: $1) }
        }

        func selectLineAtIndex(_ index: Int) {
            selectBoundary(at: index) { $0.rangeOfLine(at: $1) }
        }

        private func selectBoundary(at index: Int, finder: (NSString, Int) -> NSRange) {
            let text = textLayout.attributedString
            guard isSelectable, text.length > 0, index < text.length else { return }
            let range = finder(text.string as NSString, index)
            guard range.location != NSNotFound, range.length > 0 else { return }
            selectionRange = range
        }

        func selectAllRange() -> NSRange? {
            guard isSelectable, textLayout.attributedString.length > 0 else { return nil }
            return NSRange(location: 0, length: textLayout.attributedString.length)
        }

        func updateSelectionRange(withLocation location: CGPoint) {
            if let selectionGroup {
                selectionGroup.extendDrag(from: interactionState.initialTouchLocation, in: self, toWindowPoint: convert(location, to: nil))
                return
            }
            guard let startIndex = textLayout.nearestTextIndex(at: convertPointForTextLayout(interactionState.initialTouchLocation)),
                  let endIndex = textLayout.nearestTextIndex(at: convertPointForTextLayout(location))
            else { return }
            selectionRange = NSRange(location: min(startIndex, endIndex), length: abs(endIndex - startIndex))
        }

        func nearestTextIndexAtPoint(_ point: CGPoint) -> Int? {
            textLayout.nearestTextIndex(at: convertPointForTextLayout(point))
        }

        func characterIndexAtPoint(_ point: CGPoint) -> Int? {
            textLayout.characterIndex(at: convertPointForTextLayout(point))
        }

        func textIndexAtPoint(_ point: CGPoint) -> Int? {
            textLayout.textIndex(at: convertPointForTextLayout(point))
        }

        var hasCommandSelection: Bool {
            selectionGroup?.hasSelection ?? ((selectionRange?.length ?? 0) > 0)
        }

        func secondaryClickPassesThrough(at point: CGPoint) -> Bool {
            !hasCommandSelection && visibleCharacterIndexAtPoint(point) == nil
        }

        func visibleCharacterIndexAtPoint(_ point: CGPoint) -> Int? {
            let string = textLayout.attributedString.string as NSString
            guard let index = characterIndexAtPoint(point), index < string.length else { return nil }
            let range = string.rangeOfComposedCharacterSequence(at: index)
            guard !string.substring(with: range).unicodeScalars.allSatisfy(CharacterSet.whitespacesAndNewlines.contains),
                  textLayout.rects(for: range).contains(where: { convertRectFromTextLayout($0, insetForInteraction: false).contains(point) })
            else { return nil }
            return index
        }

        var isEntireTextSelected: Bool {
            selectionGroup?.isEntireTextSelected ?? (selectionRange == selectAllRange())
        }

        func commandSelectedText() -> NSAttributedString? {
            selectionGroup != nil ? selectionGroup?.selectedAttributedText() : selectedAttributedText()
        }

        func reportSelectionDrag(at location: CGPoint) {
            if let selectionGroup {
                guard selectionGroup.hasSelection else { return }
                selectionGroup.delegate?.textSelectionGroup(selectionGroup, didDragSelectionIn: self, at: location)
            } else if selectionRange != nil {
                delegate?.textLabelView(self, didDragSelectionAt: location)
            }
        }

        @discardableResult
        func copySelectionOrNestedSelection() -> Bool {
            copySelection().length > 0 || copyFromSubviewsRecursively()
        }

        func writeToPasteboard(_ string: String) {
            #if canImport(UIKit) && !os(tvOS)
                UIPasteboard.general.string = string
            #elseif canImport(AppKit)
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(string, forType: .string)
            #endif
        }

        func copyFromSubviewsRecursively(in view: PlatformView? = nil) -> Bool {
            (view ?? self).subviews.contains { subview in
                if let label = subview as? TextLabelView {
                    return label.copySelection().length > 0
                }
                return copyFromSubviewsRecursively(in: subview)
            }
        }

        #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
            final class LongPressSelectionRecognizer: UILongPressGestureRecognizer {}

            func installLongPressSelection() {
                let recognizer = LongPressSelectionRecognizer(target: self, action: #selector(handleLongPressSelection(_:)))
                recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
                addGestureRecognizer(recognizer)
            }

            override open func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
                gestureRecognizer is LongPressSelectionRecognizer
                    ? longPressWord(at: gestureRecognizer.location(in: self)) != nil
                    : super.gestureRecognizerShouldBegin(gestureRecognizer)
            }

            func longPressWord(at location: CGPoint) -> NSRange? {
                guard isSelectable, !isLocationAboveAttachmentView(location: location),
                      let index = characterIndexAtPoint(location)
                else { return nil }
                let word = (textLayout.attributedString.string as NSString).rangeOfWord(at: index)
                return word.location != NSNotFound && word.length > 0 ? word : nil
            }

            @objc private func handleLongPressSelection(_ recognizer: UILongPressGestureRecognizer) {
                longPressSelection(recognizer.state, at: recognizer.location(in: self))
            }

            func longPressSelection(_ state: UIGestureRecognizer.State, at location: CGPoint) {
                switch state {
                case .began:
                    guard let word = longPressWord(at: location) else { return }
                    interactionState.longPressWordRange = word
                    isInteractionInProgress = true
                    hideSelectionMenuController()
                    setSelectionRange(word, presentsMenu: false)
                    broadcastSelection()
                    #if !os(visionOS)
                        beginSelectionLoupe(at: location, kind: .end)
                    #endif
                case .changed:
                    guard let word = interactionState.longPressWordRange, let index = nearestTextIndexAtPoint(location) else { return }
                    let lower = min(word.location, index)
                    setSelectionRange(NSRange(location: lower, length: max(NSMaxRange(word), index) - lower), presentsMenu: false)
                    reportSelectionDrag(at: location)
                    #if !os(visionOS)
                        moveSelectionLoupe(at: location, kind: index < word.location ? .start : .end)
                    #endif
                case .ended, .cancelled, .failed:
                    #if !os(visionOS)
                        endSelectionLoupe()
                    #endif
                    guard interactionState.longPressWordRange != nil else { return }
                    interactionState.longPressWordRange = nil
                    isInteractionInProgress = false
                    selectionGroup?.presentSelection() ?? updateSelectionLayer()
                default: break
                }
            }
        #endif
    }

#endif // !os(watchOS)
