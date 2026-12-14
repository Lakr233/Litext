#if canImport(AppKit) && !targetEnvironment(macCatalyst)

    import AppKit
    import AVFoundation
    import SwiftUI
    import Translation

    extension TextLabelView {
        // Shared across labels so nested labels do not flicker by re-setting the same cursor.
        fileprivate static var appliedCursor: NSCursor?
        private static let pointerTrackingKey = "LitextPointerTracking"
        private static let speechSynthesizer = AVSpeechSynthesizer()
        private static var didRegisterServicesSendTypes = false

        override open var acceptsFirstResponder: Bool {
            isSelectable
        }

        override open func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, event.modifierFlags.contains(.command) else {
                return super.performKeyEquivalent(with: event)
            }
            switch event.charactersIgnoringModifiers {
            case "c" where hasCommandSelection:
                copy(nil)
                return true
            case "a" where isSelectable:
                selectAll()
                return true
            default: return false
            }
        }

        override open func rightMouseDown(with event: NSEvent) {
            setInteractionStateToBegin(initialLocation: convert(event.locationInWindow, from: nil))
            defer { isInteractionInProgress = false }
            super.rightMouseDown(with: event)
        }

        override open func mouseDown(with event: NSEvent) {
            guard !event.modifierFlags.contains(.control) else {
                super.mouseDown(with: event)
                return
            }
            let location = convert(event.locationInWindow, from: nil)
            setInteractionStateToBegin(initialLocation: location)
            if isSelectable || linkRegion(at: location) != nil {
                window?.makeFirstResponder(self)
            }
            if isLocationAboveAttachmentView(location: location) {
                interactionState.isForwardingToSuper = true
                super.mouseDown(with: event)
                return
            }
            guard !activateLinkRegion(at: location) else { return }

            interactionState.clickCount = event.clickCount
            guard isSelectable else {
                interactionState.isForwardingToSuper = true
                super.mouseDown(with: event)
                return
            }
            if interactionState.clickCount <= 1 {
                clearSelection()
            } else if let index = characterIndexAtPoint(location) {
                if interactionState.clickCount == 2 {
                    selectWordAtIndex(index)
                } else {
                    selectLineAtIndex(index)
                }
            }
        }

        override open func mouseDragged(with event: NSEvent) {
            if interactionState.isForwardingToSuper {
                super.mouseDragged(with: event)
                return
            }
            let location = convert(event.locationInWindow, from: nil)
            guard isTouchReallyMoved(location) else { return }
            deactivateHighlightRegion()
            if interactionState.isFirstMove {
                interactionState.isFirstMove = false
                selectionRange = nil
            }
            guard isSelectable else { return }
            updateSelectionRange(withLocation: location)
            reportSelectionDrag(at: location)
        }

        override open func mouseUp(with event: NSEvent) {
            isInteractionInProgress = false
            defer { deactivateHighlightRegion() }
            if interactionState.isForwardingToSuper {
                interactionState.isForwardingToSuper = false
                super.mouseUp(with: event)
                return
            }
            let location = convert(event.locationInWindow, from: nil)
            guard !isTouchReallyMoved(location), !interactionState.isTapCancelled,
                  let region = highlightRegion(at: location)
            else { return }
            delegate?.textLabelView(self, didTapHighlightRegion: region, at: location)
        }

        override open func hitTest(_ point: NSPoint) -> NSView? {
            switch hitTarget(at: superview.map { convert(point, from: $0) } ?? point) {
            case .outside: return nil
            case .attachment: return super.hitTest(point)
            case .interactiveText: return self
            case .passThrough:
                let hit = super.hitTest(point)
                return hit === self ? nil : hit
            }
        }

        override open func updateTrackingAreas() {
            super.updateTrackingAreas()
            guard !trackingAreas.contains(where: { $0.userInfo?[Self.pointerTrackingKey] as? Bool == true }) else { return }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: [Self.pointerTrackingKey: true]))
        }

        override open func cursorUpdate(with event: NSEvent) {
            // Do not call super; it would reset to the arrow cursor.
            updateCursor(for: event)
        }

        override open func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            updateCursor(for: event)
        }

        override open func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            applyCursor(.arrow)
            Self.appliedCursor = nil
        }

        override open func mouseMoved(with event: NSEvent) {
            super.mouseMoved(with: event)
            updateCursor(for: event)
        }

        private func updateCursor(for event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let cursor: NSCursor?
            if isLocationAboveAttachmentView(location: point) {
                let overNested = attachmentViews.contains {
                    $0.frame.contains(point) && ($0.hitTest(point).map { sequence(first: $0, next: \.superview).contains { $0 is TextLabelView } } ?? false)
                }
                cursor = overNested ? nil : .arrow
            } else {
                cursor = linkRegion(at: point) != nil ? .pointingHand : isSelectable ? .iBeam : .arrow
            }
            applyCursor(cursor)
        }

        private func applyCursor(_ cursor: NSCursor?) {
            guard let cursor, Self.appliedCursor !== cursor else { return }
            Self.appliedCursor = cursor
            cursor.set()
        }

        @available(*, deprecated, renamed: "copy(_:)")
        @objc public func copyAction(_ sender: Any?) {
            copy(sender)
        }

        // MARK: - Context Menu

        private static func menuItem(_ title: String, action: Selector?) -> NSMenuItem {
            NSMenuItem(title: title, action: action, keyEquivalent: "")
        }

        private static func makeMenu(_ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu()
            items.forEach(menu.addItem)
            return menu
        }

        override open func menu(for event: NSEvent) -> NSMenu? {
            let point = convert(event.locationInWindow, from: nil)
            if !selectionContains(point), let linkURL = linkRegion(at: point)?.linkURL {
                selectedLinkForMenuAction = linkURL
                return Self.makeMenu([
                    Self.menuItem(LocalizedText.openLink, action: #selector(openLink(_:))),
                    Self.menuItem(LocalizedText.copyLink, action: #selector(copyLink(_:))),
                ])
            }
            guard isSelectable, !secondaryClickPassesThrough(at: point) else { return super.menu(for: event) }
            if !selectionContains(point), let index = characterIndexAtPoint(point) {
                selectWordAtIndex(index)
            }
            guard let range = selectionRange, range.length > 0,
                  let text = commandSelectedText()?.string, !text.isEmpty
            else { return super.menu(for: event) }

            window?.makeFirstResponder(self)
            if !Self.didRegisterServicesSendTypes {
                Self.didRegisterServicesSendTypes = true
                NSApp.registerServicesMenuSendTypes([.string, .rtf], returnTypes: [])
            }
            let menu = selectionMenu(for: text)
            if let selectionGroup {
                return selectionGroup.delegate?.textSelectionGroup(selectionGroup, menu: menu, event: event) ?? menu
            }
            return delegate?.textLabelView(self, menu: menu, forSelection: range, event: event) ?? menu
        }

        private func selectionMenu(for text: String) -> NSMenu {
            let title = Self.menuTitleQuote(for: text)
            var items = [Self.menuItem(String(format: LocalizedText.lookUp, title), action: #selector(lookUpSelection(_:)))]
            if #available(macOS 14.4, *) {
                items.append(Self.menuItem(String(format: LocalizedText.translate, title), action: #selector(translateSelection(_:))))
            }
            items += [
                .separator(),
                Self.menuItem(LocalizedText.copy, action: #selector(copy(_:))),
                .separator(),
                shareMenuItem(for: text),
                .separator(),
                speechMenuItem(),
            ]
            return Self.makeMenu(items)
        }

        static func menuTitleQuote(for text: String) -> String {
            let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return words.count > 30 ? words.prefix(30).trimmingCharacters(in: .whitespaces) + "…" : words
        }

        @objc private func lookUpSelection(_: Any?) {
            guard let range = selectionRange, let text = commandSelectedText(),
                  let origin = textLayout.baselineOrigin(at: range.location)
            else { return }
            let point = viewRect(fromLayoutRect: CGRect(origin: origin, size: .zero)).origin
            guard canPresentSelectionUI(from: CGRect(origin: point, size: .zero)) else { return }
            showDefinition(for: text, at: point)
        }

        override open func quickLook(with event: NSEvent) {
            let string = textLayout.attributedString
            guard let index = characterIndexAtPoint(convert(event.locationInWindow, from: nil)),
                  case let wordRange = (string.string as NSString).rangeOfWord(at: index),
                  wordRange.location != NSNotFound, wordRange.length > 0,
                  let origin = textLayout.baselineOrigin(at: wordRange.location)
            else {
                super.quickLook(with: event)
                return
            }
            showDefinition(for: string.attributedSubstring(from: wordRange), at: viewRect(fromLayoutRect: CGRect(origin: origin, size: .zero)).origin)
        }

        @available(macOS 14.4, *)
        @objc private func translateSelection(_: Any?) {
            guard let range = selectionRange, let text = commandSelectedText()?.string, !text.isEmpty,
                  let anchor = textLayout.rects(for: range).first,
                  canPresentSelectionUI(from: viewRect(fromLayoutRect: anchor))
            else { return }
            subviews.filter { $0 is TranslationAnchorView }.forEach { $0.removeFromSuperview() }
            let host = TranslationAnchorView(rootView: TranslationPopoverAnchor(text: text))
            host.rootView.onDismiss = { [weak host] in host?.removeFromSuperview() }
            host.frame = viewRect(fromLayoutRect: anchor)
            addSubview(host)
        }

        private func shareMenuItem(for text: String) -> NSMenuItem {
            if #available(macOS 13.0, *) {
                return NSSharingServicePicker(items: [text]).standardShareMenuItem
            }
            let item = Self.menuItem(LocalizedText.shareEllipsis, action: nil)
            let submenu = Self.makeMenu(NSSharingService.sharingServices(forItems: [text]).map { service in
                let serviceItem = Self.menuItem(service.menuItemTitle, action: #selector(performShareService(_:)))
                serviceItem.image = service.image
                serviceItem.representedObject = service
                return serviceItem
            })
            item.submenu = submenu
            item.isEnabled = !submenu.items.isEmpty
            return item
        }

        @objc private func performShareService(_ sender: NSMenuItem) {
            guard let service = sender.representedObject as? NSSharingService,
                  let text = commandSelectedText()?.string
            else { return }
            service.perform(withItems: [text])
        }

        private func speechMenuItem() -> NSMenuItem {
            let item = Self.menuItem(LocalizedText.speech, action: nil)
            item.submenu = Self.makeMenu([
                Self.menuItem(LocalizedText.startSpeaking, action: #selector(startSpeaking(_:))),
                Self.menuItem(LocalizedText.stopSpeaking, action: #selector(stopSpeaking(_:))),
            ])
            return item
        }

        /// Speaks the selection, or the whole text when nothing is selected.
        @objc open func startSpeaking(_: Any?) {
            let text = commandSelectedText()?.string ?? attributedText.string
            guard !text.isEmpty else { return }
            Self.speechSynthesizer.stopSpeaking(at: .immediate)
            Self.speechSynthesizer.speak(AVSpeechUtterance(string: text))
        }

        /// Stops speech started by `startSpeaking(_:)`.
        @objc open func stopSpeaking(_: Any?) {
            Self.speechSynthesizer.stopSpeaking(at: .immediate)
        }

        @objc func copyLink(_: Any?) {
            guard let url = selectedLinkForMenuAction else { return }
            writeToPasteboard(url.absoluteString)
        }

        @objc func openLink(_: Any?) {
            guard let url = selectedLinkForMenuAction else { return }
            NSWorkspace.shared.open(url)
        }
    }

    extension TextLabelView: NSMenuItemValidation, @preconcurrency NSServicesMenuRequestor {
        /// Copies the selection.
        @objc open func copy(_: Any?) {
            copySelectionOrNestedSelection()
        }

        /// Selects the whole text.
        override open func selectAll(_: Any?) {
            selectAll()
        }

        open func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
            switch menuItem.action {
            case #selector(copy(_:)): hasCommandSelection
            case #selector(selectAll(_:)): selectAllRange() != nil
            case #selector(stopSpeaking(_:)): Self.speechSynthesizer.isSpeaking
            default: true
            }
        }

        override open func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
            returnType == nil && (sendType == nil || sendType == .string || sendType == .rtf) && hasCommandSelection
                ? self : super.validRequestor(forSendType: sendType, returnType: returnType)
        }

        public func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
            guard let text = commandSelectedText(), text.length > 0 else { return false }
            pboard.clearContents()
            let wroteString = types.contains(.string) && pboard.setString(text.string, forType: .string)
            let wroteRTF = types.contains(.rtf) && ((try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])).map { pboard.setData($0, forType: .rtf) } ?? false)
            return wroteString || wroteRTF
        }
    }

    @available(macOS 14.4, *)
    private final class TranslationAnchorView: NSHostingView<TranslationPopoverAnchor> {
        override func hitTest(_: NSPoint) -> NSView? {
            nil
        }
    }

    @available(macOS 14.4, *)
    private struct TranslationPopoverAnchor: View {
        let text: String
        var onDismiss: () -> Void = {}
        @State private var isPresented = false

        var body: some View {
            Color.clear
                .translationPresentation(isPresented: $isPresented, text: text)
                .onAppear { isPresented = true }
                .onChange(of: isPresented) { _, presented in
                    guard !presented else { return }
                    onDismiss()
                }
        }
    }

#endif
