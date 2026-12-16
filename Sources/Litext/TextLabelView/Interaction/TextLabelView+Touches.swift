#if canImport(UIKit) && !os(watchOS)

    import CoreText
    import Foundation
    import UIKit

    extension TextLabelView {
        fileprivate static var menuOwnerIdentifier: UUID = .init()

        /// Handles ⌘C and ⌘A from a hardware keyboard while selectable.
        override open func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var handled = false
            for key in presses.compactMap(\.key) where isSelectable && key.modifierFlags.contains(.command) {
                if key.keyCode == .keyboardC {
                    handled = copySelectionOrNestedSelection()
                } else if key.keyCode == .keyboardA {
                    selectAll()
                    handled = true
                }
            }
            if !handled {
                super.pressesBegan(presses, with: event)
            }
        }

        override open var canBecomeFocused: Bool {
            isSelectable
        }

        override open func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            switch hitTarget(at: point) {
            case .outside, .passThrough: false
            case .attachment: super.point(inside: point, with: event)
            case .interactiveText: !isPassThroughSecondaryClick(at: point, with: event)
            }
        }

        #if !os(tvOS)
            override open func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
                if event?.type != .hover, isUserInteractionEnabled, !isHidden, alpha > 0.01, bounds.contains(point) {
                    installDeferredInteractions()
                }
                return super.hitTest(point, with: event)
            }

            func installDeferredInteractions() {
                if flags.awaitsContextMenuInteraction {
                    installContextMenuInteraction()
                }
                if #available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *) {
                    _ = inputProxy
                }
            }
        #endif

        private func isPassThroughSecondaryClick(at point: CGPoint, with event: UIEvent?) -> Bool {
            #if os(tvOS)
                false
            #else
                isSelectable && event?.buttonMask == .secondary && secondaryClickPassesThrough(at: point)
            #endif
        }

        override open func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard touches.count == 1, let firstTouch = touches.first else {
                super.touchesBegan(touches, with: event)
                return
            }
            let location = firstTouch.location(in: self)
            if isPassThroughSecondaryClick(at: location, with: event) {
                interactionState.isForwardingToSuper = true
                super.touchesBegan(touches, with: event)
                return
            }
            if isSelectable {
                #if os(tvOS)
                    _ = isFirstResponder || becomeFirstResponder()
                #else
                    becomeSelectionFirstResponder()
                #endif
            }

            setInteractionStateToBegin(initialLocation: location)
            #if !targetEnvironment(macCatalyst) && !os(tvOS)
                interactionState.wasSelectionMenuVisible = selectionMenuShowed(atTouchTime: firstTouch.timestamp)
            #endif
            #if !os(tvOS)
                if isSelectable, event?.buttonMask == .secondary {
                    interactionState.isSecondaryClick = true
                    if !selectionContains(location), let index = characterIndexAtPoint(location) {
                        selectWordAtIndex(index)
                    }
                    return
                }
            #endif
            if isLocationAboveAttachmentView(location: location) {
                interactionState.isForwardingToSuper = true
                super.touchesBegan(touches, with: event)
                return
            }
            guard !activateLinkRegion(at: location) else { return }

            bumpClickCountIfWithinTimeGap()
            interactionState.clickCountAtBegin = interactionState.clickCount
            guard isSelectable else { return }

            if interactionState.clickCount <= 1 {
                if isPointerDevice(touch: firstTouch) {
                    textIndexAtPoint(location).map { selectionRange = NSRange(location: $0, length: 0) } ?? clearSelection()
                }
            } else if let index = characterIndexAtPoint(location) {
                let selectsLine = interactionState.clickCount > 2
                func applySelection(to label: TextLabelView) {
                    if selectsLine {
                        label.selectLineAtIndex(index)
                    } else {
                        label.selectWordAtIndex(index)
                    }
                }
                applySelection(to: self)
                let text = attributedText
                DispatchQueue.main.async { [weak self] in
                    guard let self, attributedText.isEqual(to: text) else { return }
                    applySelection(to: self)
                }
            }
        }

        override open func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard !interactionState.isForwardingToSuper, touches.count == 1, let firstTouch = touches.first else {
                super.touchesMoved(touches, with: event)
                return
            }
            let location = firstTouch.location(in: self)
            guard !interactionState.isSecondaryClick, isTouchReallyMoved(location) else { return }
            deactivateHighlightRegion()
            performContinuousStateReset()
            guard isSelectable, isPointerDevice(touch: firstTouch) else { return }
            updateSelectionRange(withLocation: location)
            reportSelectionDrag(at: location)
        }

        override open func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            endInteractionUnlessHeldByGesture()
            defer { deactivateHighlightRegion() }
            if interactionState.isForwardingToSuper {
                interactionState.isForwardingToSuper = false
                super.touchesEnded(touches, with: event)
                return
            }
            guard touches.count == 1, let firstTouch = touches.first else {
                super.touchesEnded(touches, with: event)
                return
            }
            let location = firstTouch.location(in: self)
            if interactionState.isSecondaryClick {
                #if !targetEnvironment(macCatalyst) && !os(tvOS)
                    if selectionContains(location) {
                        showSelectionMenuController()
                    }
                #endif
                return
            }
            if !isTouchReallyMoved(location), interactionState.clickCountAtBegin <= 1 {
                if selectionContains(location) {
                    #if !targetEnvironment(macCatalyst) && !os(tvOS)
                        if interactionState.wasSelectionMenuVisible {
                            hideSelectionMenu()
                        } else {
                            showSelectionMenuController()
                        }
                    #endif
                } else {
                    clearSelection()
                }
            }
            guard selectionRange == nil, !isTouchReallyMoved(location), !interactionState.isTapCancelled,
                  let region = highlightRegion(at: location)
            else { return }
            delegate?.textLabelView(self, didTapHighlightRegion: region, at: location)
        }

        override open func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            endInteractionUnlessHeldByGesture()
            defer { deactivateHighlightRegion() }
            if interactionState.isForwardingToSuper {
                interactionState.isForwardingToSuper = false
                super.touchesCancelled(touches, with: event)
                return
            }
            guard touches.count == 1 else {
                super.touchesCancelled(touches, with: event)
                return
            }
            cancelAndResetContinuousState()
        }

        private func endInteractionUnlessHeldByGesture() {
            if !interactionState.isDraggingSelectionHandle, interactionState.longPressWordRange == nil {
                isInteractionInProgress = false
            }
        }

        func isPointerDevice(touch: UITouch) -> Bool {
            #if targetEnvironment(macCatalyst)
                true
            #else
                touch.type == .indirectPointer || touch.type == .pencil
            #endif
        }

        #if !os(tvOS)
            #if !os(visionOS)
                private static let fallbackMenuItems: [(action: Selector, title: String, symbol: String)] = [
                    (#selector(copyMenuItemTapped), LocalizedText.copy, "doc.on.doc"),
                    (#selector(selectAllTapped), LocalizedText.selectAll, "selection.pin.in.out"),
                    (#selector(shareMenuItemTapped), LocalizedText.share, "square.and.arrow.up"),
                ]
            #endif

            /// Adds a context menu interaction. Installed automatically only on Mac Catalyst at first hit test;
            /// on iOS 18 it holds back selection handle drags started over the label.
            public func installContextMenuInteraction() {
                flags.awaitsContextMenuInteraction = false
                addInteraction(UIContextMenuInteraction(delegate: self))
            }

            /// Adds a pointer interaction showing the text beam over selectable text.
            public func installTextPointerInteraction() {
                addInteraction(UIPointerInteraction(delegate: self))
            }

            func showSelectionMenuController(selectionRects: [CGRect]? = nil) {
                if let menuLabel = selectionGroup?.menuLabel, menuLabel !== self {
                    menuLabel.showSelectionMenuController()
                    return
                }
                guard hasCommandSelection,
                      let range = selectionRange ?? selectionGroup?.selectedSegments.last?.range,
                      // Presenting UIEditMenuInteraction off-window makes UIKit retain the view indefinitely.
                      window != nil
                else { return }

                let rects = selectionGroup?.selectionRects(in: self)
                    ?? (selectionRects ?? textLayout.rects(for: range)).map { convertRectFromTextLayout($0, insetForInteraction: true) }
                guard let first = rects.first else { return }
                let unionRect = rects.dropFirst().reduce(first) { $0.union($1) }

                #if targetEnvironment(macCatalyst)
                    let isMenuVisible = false
                #else
                    let isMenuVisible = isEditMenuVisible
                #endif
                guard canPresentSelectionUI(from: unionRect, hitTests: !isMenuVisible) else {
                    hideSelectionMenuController()
                    return
                }
                if #available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *) {
                    #if !targetEnvironment(macCatalyst)
                        showEditMenuController(from: unionRect)
                    #endif
                    return
                }
                #if !os(visionOS)
                    let items = Self.fallbackMenuItems.filter { canPerformAction($0.action, withSender: nil) }
                    guard !items.isEmpty else { return }
                    let menuController = UIMenuController.shared
                    menuController.menuItems = items.map { UIMenuItem(title: $0.title, action: $0.action) }
                    Self.menuOwnerIdentifier = id
                    menuController.showMenu(from: self, rect: unionRect.insetBy(dx: -8, dy: -8))
                #endif
            }

            func selectionMenuShowed(atTouchTime time: TimeInterval) -> Bool {
                if let menuLabel = selectionGroup?.menuLabel, menuLabel !== self {
                    return menuLabel.selectionMenuShowed(atTouchTime: time)
                }
                guard Self.menuOwnerIdentifier == id else { return false }
                #if targetEnvironment(macCatalyst)
                    return false
                #else
                    if #available(iOS 16.0, visionOS 1.0, *) {
                        return isEditMenuVisible || editMenuDismissalTime >= time
                    }
                    #if os(visionOS)
                        return false
                    #else
                        return UIMenuController.shared.isMenuVisible
                    #endif
                #endif
            }

            func hideSelectionMenu() {
                selectionGroup?.hideMenu() ?? hideSelectionMenuController()
            }

            func hideSelectionMenuController() {
                guard Self.menuOwnerIdentifier == id else { return }
                #if !targetEnvironment(macCatalyst)
                    if #available(iOS 16.0, visionOS 1.0, *) {
                        existingInputProxy?.editMenuInteraction.dismissMenu()
                        return
                    }
                #endif
                #if !os(visionOS)
                    UIMenuController.shared.hideMenu()
                #endif
            }

            @objc func copyMenuItemTapped() {
                copySelectionOrNestedSelection()
                clearSelection()
            }

            @objc func selectAllTapped() {
                selectAll()
                DispatchQueue.main.async { self.showSelectionMenuController() }
            }

            @objc func shareMenuItemTapped() {
                guard let text = commandSelectedText()?.string, !text.isEmpty else { return }
                let anchor = selectionRange.flatMap { textLayout.rects(for: $0).first }
                    .map { convertRectFromTextLayout($0, insetForInteraction: false) } ?? bounds
                guard let controller = parentViewController, canPresentSelectionUI(from: anchor) else { return }
                let activityController = UIActivityViewController(activityItems: [text], applicationActivities: nil)
                activityController.popoverPresentationController?.sourceView = self
                activityController.popoverPresentationController?.sourceRect = anchor
                controller.present(activityController, animated: true)
            }

            override open var canBecomeFirstResponder: Bool {
                isSelectable
            }

            override open func canPerformAction(_ action: Selector, withSender _: Any?) -> Bool {
                switch action {
                case #selector(copyMenuItemTapped): hasCommandSelection
                case #selector(selectAllTapped): selectAllRange() != nil && !isEntireTextSelected
                case #selector(shareMenuItemTapped): !(commandSelectedText()?.string ?? "").isEmpty
                default: false
                }
            }

            #if !targetEnvironment(macCatalyst)
                @available(iOS 16.0, visionOS 1.0, *)
                private func showEditMenuController(from unionRect: CGRect) {
                    guard let proxy = inputProxy, becomeSelectionFirstResponder() else { return }
                    let interaction = proxy.editMenuInteraction
                    editMenuTargetRect = unionRect
                    Self.menuOwnerIdentifier = id
                    if isEditMenuVisible {
                        interaction.updateVisibleMenuPosition(animated: false)
                        return
                    }
                    isEditMenuVisible = true
                    let sourcePoint = convert(CGPoint(x: unionRect.midX, y: unionRect.midY), to: proxy)
                    interaction.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: sourcePoint))
                }
            #endif
        #endif
    }

    #if !os(tvOS)
        extension TextLabelView: UIContextMenuInteractionDelegate, UIPointerInteractionDelegate {
            public func contextMenuInteraction(_: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
                #if targetEnvironment(macCatalyst)
                    if #available(macCatalyst 16.0, *) {
                        return nil
                    }
                    guard hasCommandSelection else { return nil }
                    let menuItems: [UIMenuElement] = Self.fallbackMenuItems
                        .filter { canPerformAction($0.action, withSender: nil) }
                        .map { item in
                            UIAction(title: item.title, image: UIImage(systemName: item.symbol)) { [weak self] _ in self?.perform(item.action) }
                        }
                    return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(children: menuItems) }
                #else
                    DispatchQueue.main.async {
                        guard self.isSelectable, self.selectionContains(location) else { return }
                        self.showSelectionMenuController()
                    }
                    return nil
                #endif
            }

            public func pointerInteraction(_: UIPointerInteraction, regionFor request: UIPointerRegionRequest, defaultRegion: UIPointerRegion) -> UIPointerRegion? {
                isSelectable && !isLocationAboveAttachmentView(location: request.location) ? defaultRegion : nil
            }

            public func pointerInteraction(_: UIPointerInteraction, styleFor _: UIPointerRegion) -> UIPointerStyle? {
                guard isSelectable, parentViewController?.presentedViewController == nil else { return nil }
                return UIPointerStyle(shape: .verticalBeam(length: 1), constrainedAxes: [])
            }
        }
    #endif

    #if !targetEnvironment(macCatalyst) && !os(tvOS)
        @available(iOS 16.0, visionOS 1.0, *)
        extension TextLabelView: @preconcurrency UIEditMenuInteractionDelegate {
            public func editMenuInteraction(_: UIEditMenuInteraction, menuFor _: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
                selectionMenu(suggestedActions: suggestedActions)
            }

            public func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor _: UIEditMenuConfiguration) -> CGRect {
                convert(editMenuTargetRect, to: interaction.view)
            }

            public func editMenuInteraction(_: UIEditMenuInteraction, willDismissMenuFor _: UIEditMenuConfiguration, animator _: UIEditMenuInteractionAnimating) {
                isEditMenuVisible = false
                editMenuDismissalTime = ProcessInfo.processInfo.systemUptime
            }
        }
    #endif

#endif
