//
//  Created by Lakr233 & Helixform on 2025/2/18.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if canImport(UIKit) && !os(watchOS)

    import CoreText
    import Foundation
    import UIKit

    /// Subclasses that override a touch, press or hit-testing hook below must call
    /// `super` for the events they do not consume, or selection and link taps stop working.
    extension TextLabelView {
        fileprivate static var menuOwnerIdentifier: UUID = .init()

        /// Handles ⌘C and ⌘A from a hardware keyboard while the label is selectable,
        /// and passes other presses on.
        override open func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard isSelectable else {
                super.pressesBegan(presses, with: event)
                return
            }
            var didHandleEvent = false
            for press in presses {
                guard let key = press.key else { continue }
                // Use keyCode instead of charactersIgnoringModifiers for keyboard layout independence
                if key.keyCode == .keyboardC, key.modifierFlags.contains(.command) {
                    didHandleEvent = copySelectionOrNestedSelection()
                }
                if key.keyCode == .keyboardA, key.modifierFlags.contains(.command) {
                    selectAll()
                    didHandleEvent = true
                }
            }
            if !didHandleEvent {
                super.pressesBegan(presses, with: event)
            }
        }

        /// Whether the label takes focus: only while it is selectable.
        override open var canBecomeFocused: Bool {
            isSelectable
        }

        /// Claims points over links, and over any text while selectable. Elsewhere
        /// touches pass through to the views behind, and over an attachment view to
        /// that view.
        ///
        /// - Important: Performance-sensitive: UIKit asks on every touch. The test
        ///   walks the attachment views and the link rects, never typesetting. Only
        ///   a right click also looks up the character under it.
        override open func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            switch hitTarget(at: point) {
            case .outside, .passThrough:
                false
            case .attachment:
                super.point(inside: point, with: event)
            case .interactiveText:
                !isPassThroughSecondaryClick(at: point, with: event)
            }
        }

        #if !os(tvOS)
            /// Makes what a touch or the pointer over the label acts through, then
            /// finds the view under the point as usual.
            ///
            /// The input proxy and, on Mac Catalyst, the context menu interaction are
            /// only reached through an event, and UIKit hit-tests before it delivers
            /// one, so making them here leaves the label as it would be had it made
            /// them at once: the gesture recognizers they add are in place when the
            /// touch begins. See `inputProxy` for what waiting saves.
            override open func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
                if isUserInteractionEnabled, !isHidden, alpha > 0.01, bounds.contains(point) {
                    installDeferredInteractions()
                }
                return super.hitTest(point, with: event)
            }

            /// Installs what `hitTest(_:with:)` would, for a host that delivers events to
            /// the label without hit-testing it.
            func installDeferredInteractions() {
                if flags.awaitsContextMenuInteraction {
                    installContextMenuInteraction()
                }
                if #available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *) {
                    _ = inputProxy
                }
            }
        #endif

        /// Whether `event` is a right click that the label leaves to the views behind
        /// it, so their context menu opens instead of the label's.
        private func isPassThroughSecondaryClick(at point: CGPoint, with event: UIEvent?) -> Bool {
            #if os(tvOS)
                false
            #else
                isSelectable && event?.buttonMask == .secondary && secondaryClickPassesThrough(at: point)
            #endif
        }

        /// Starts a tap, link press or selection. Overrides must call `super` for
        /// every phase of a sequence they pass on, or the selection stalls.
        override open func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard touches.count == 1,
                  let firstTouch = touches.first
            else {
                super.touchesBegan(touches, with: event)
                return
            }

            if isPassThroughSecondaryClick(at: firstTouch.location(in: self), with: event) {
                // Hit-testing routes these clicks past the label. When one arrives anyway,
                // hand the whole sequence to the next responder, and leave focus alone.
                interactionState.isForwardingToSuper = true
                super.touchesBegan(touches, with: event)
                return
            }

            if isSelectable {
                // Become first responder so the label receives keyboard shortcuts such as Copy.
                #if os(tvOS)
                    _ = isFirstResponder || becomeFirstResponder()
                #else
                    becomeSelectionFirstResponder()
                #endif
            }

            let location = firstTouch.location(in: self)
            setInteractionStateToBegin(initialLocation: location)
            #if !targetEnvironment(macCatalyst) && !os(tvOS)
                interactionState.wasSelectionMenuVisible = selectionMenuShowed(atTouchTime: firstTouch.timestamp)
            #endif

            #if !os(tvOS)
                if isSelectable, event?.buttonMask == .secondary {
                    // A right click leaves the selection alone when it lands on it and
                    // otherwise selects the word under it, as the system text views do,
                    // so the menu that follows has text to act on.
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

            if activateLinkRegion(at: location) {
                return
            }

            bumpClickCountIfWithinTimeGap()
            interactionState.clickCountAtBegin = interactionState.clickCount
            if !isSelectable {
                return
            }

            if interactionState.clickCount <= 1 {
                // A pointer click clears the selection, inside it too, as on the Mac; a
                // drag rebuilds the range from the initial location. A finger tap on the
                // selection keeps it and shows the menu when it ends.
                if isPointerDevice(touch: firstTouch) {
                    if let index = textIndexAtPoint(location) {
                        selectionRange = NSRange(location: index, length: 0)
                    } else {
                        clearSelection()
                    }
                }
            } else if let index = characterIndexAtPoint(location) {
                let selectsLine = interactionState.clickCount > 2
                selectWordOrLine(at: index, selectsLine: selectsLine)
                // Apply the selection again on the next run-loop turn, in case UIKit
                // reverts it while it finishes delivering this touch. Skip it if the text
                // has been replaced since, as the index would then point into other text.
                let text = attributedText
                DispatchQueue.main.async { [weak self] in
                    guard let self, attributedText.isEqual(to: text) else { return }
                    selectWordOrLine(at: index, selectsLine: selectsLine)
                }
            }
        }

        private func selectWordOrLine(at index: Int, selectsLine: Bool) {
            if selectsLine {
                selectLineAtIndex(index)
            } else {
                selectWordAtIndex(index)
            }
        }

        /// Extends a selection drag. Overrides must call `super`.
        ///
        /// - Important: Performance-sensitive: this runs for every move, and
        ///   each one hit-tests the text to place the selection end.
        override open func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard !interactionState.isForwardingToSuper, touches.count == 1,
                  let firstTouch = touches.first
            else {
                super.touchesMoved(touches, with: event)
                return
            }

            let location = firstTouch.location(in: self)
            guard !interactionState.isSecondaryClick, isTouchReallyMoved(location) else { return }

            deactivateHighlightRegion()
            performContinuousStateReset()

            guard isSelectable else { return }

            if isPointerDevice(touch: firstTouch) {
                updateSelectionRange(withLocation: location)
                reportSelectionDrag(at: location)
            }
        }

        /// Finishes a tap, link press or selection: taps a link or attachment, or
        /// shows or hides the selection menu. Overrides must call `super`.
        override open func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            endInteractionUnlessHeldByGesture()
            if interactionState.isForwardingToSuper {
                interactionState.isForwardingToSuper = false
                deactivateHighlightRegion()
                super.touchesEnded(touches, with: event)
                return
            }
            guard touches.count == 1,
                  let firstTouch = touches.first
            else {
                super.touchesEnded(touches, with: event)
                return
            }
            let location = firstTouch.location(in: self)
            defer { deactivateHighlightRegion() }
            if interactionState.isSecondaryClick {
                #if !targetEnvironment(macCatalyst) && !os(tvOS)
                    if selectionContains(location) {
                        showSelectionMenuController()
                    }
                #endif
                return
            }

            if !isTouchReallyMoved(location),
               interactionState.clickCountAtBegin <= 1
            {
                if selectionContains(location) {
                    // As in the system text views, a tap on the selection hides the menu
                    // and keeps the selection, and the next tap shows the menu again.
                    #if !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)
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

            guard selectionRange == nil,
                  !isTouchReallyMoved(location),
                  !interactionState.isTapCancelled
            else { return }
            if let region = highlightRegionForTap(at: location) {
                delegate?.textLabelView(self, didTapHighlightRegion: region, at: location)
            }
        }

        /// Ends the sequence without tapping anything. Overrides must call `super`.
        override open func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            endInteractionUnlessHeldByGesture()
            if interactionState.isForwardingToSuper {
                interactionState.isForwardingToSuper = false
                deactivateHighlightRegion()
                super.touchesCancelled(touches, with: event)
                return
            }
            guard touches.count == 1 else {
                super.touchesCancelled(touches, with: event)
                return
            }
            if interactionState.hasPendingContinuousStateReset {
                NSObject.cancelPreviousPerformRequests(
                    withTarget: self,
                    selector: #selector(performContinuousStateReset),
                    object: nil,
                )
            }
            performContinuousStateReset()
            deactivateHighlightRegion()
        }

        /// A selection handle drag or a long press owns the interaction until it ends,
        /// even if touches the label receives meanwhile end or are cancelled.
        private func endInteractionUnlessHeldByGesture() {
            if !interactionState.isDraggingSelectionHandle, interactionState.longPressWordRange == nil {
                isInteractionInProgress = false
            }
        }

        #if !os(tvOS) && !os(watchOS)
            /// Adds a context menu interaction that shows the selection menu on a right
            /// click. The label installs one itself only on Mac Catalyst, at its first
            /// hit test.
            ///
            /// On iOS the label shows the menu for a right click without it. The
            /// interaction also watches every touch for a long press, and on iOS 18 that
            /// holds back a selection handle drag over the label until the finger lifts.
            public func installContextMenuInteraction() {
                flags.awaitsContextMenuInteraction = false
                let interaction = UIContextMenuInteraction(delegate: self)
                addInteraction(interaction)
            }

            /// Adds a pointer interaction that shows the text beam over a selectable
            /// label, except over attachment views. The label installs one itself.
            public func installTextPointerInteraction() {
                let pointerInteraction = UIPointerInteraction(delegate: self)
                addInteraction(pointerInteraction)
            }
        #endif
    }

    #if !os(tvOS) && !os(watchOS)
        extension TextLabelView {
            /// Shows the selection menu over the selection. Pass `selectionRects`, the
            /// selection's rects in layout space, when they are already at hand so they
            /// need not be computed again.
            func showSelectionMenuController(selectionRects: [CGRect]? = nil) {
                // A group shows its menu from the member where the selection ends, so
                // there is only ever one, whichever member asks.
                if let menuLabel = selectionGroup?.menuLabel, menuLabel !== self {
                    menuLabel.showSelectionMenuController()
                    return
                }
                guard hasCommandSelection, let range = selectionRange ?? selectionGroup?.selectedSegments.last?.range
                else { return }

                // A menu cannot appear for a view outside a window, and asking
                // UIEditMenuInteraction to present one there makes UIKit keep the view
                // alive for good. A selection set before the label is shown gets no menu.
                guard window != nil else { return }

                // A group's menu covers the selection in every member.
                let rects: [CGRect] = selectionGroup?.selectionRects(in: self)
                    ?? (selectionRects ?? textLayout.rects(for: range)).map {
                        convertRectFromTextLayout($0, insetForInteraction: true)
                    }
                guard !rects.isEmpty, var unionRect = rects.first else { return }

                for rect in rects.dropFirst() {
                    unionRect = unionRect.union(rect)
                }

                // Keep the menu off a controller that covers the label, such as a form
                // sheet or the share sheet, and off views laid over the label's screen.
                // A visible menu can cover the selection itself, so moving it only
                // checks for presented controllers.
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
                    // Mac Catalyst opens the system text menu on a right click by itself.
                    return
                }

                // visionOS always has the edit menu above.
                #if !os(visionOS)
                    let availableItems = availableTextSelectionMenuItems()
                    guard !availableItems.isEmpty else { return }

                    let menuController = UIMenuController.shared

                    menuController.menuItems = availableItems.map { item in
                        UIMenuItem(title: item.title, action: item.action)
                    }

                    Self.menuOwnerIdentifier = id
                    menuController.showMenu(
                        from: self,
                        rect: unionRect.insetBy(dx: -8, dy: -8),
                    )
                #endif
            }

            /// Whether the menu for the selection showed when a touch began at `time`:
            /// this label's, or in a group the one on the member where the selection ends.
            ///
            /// From iOS 16 a touch outside the edit menu dismisses it before the label
            /// sees the touch, so a menu that began to dismiss after `time` counts as
            /// showing.
            func selectionMenuShowed(atTouchTime time: TimeInterval) -> Bool {
                if let menuLabel = selectionGroup?.menuLabel, menuLabel !== self {
                    return menuLabel.selectionMenuShowed(atTouchTime: time)
                }
                guard Self.menuOwnerIdentifier == id else { return false }
                #if targetEnvironment(macCatalyst)
                    // Mac Catalyst shows the menu only for a right click.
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

            /// Hides the menu for the selection, wherever in a group it shows.
            func hideSelectionMenu() {
                if let selectionGroup {
                    selectionGroup.hideMenu()
                } else {
                    hideSelectionMenuController()
                }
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
                DispatchQueue.main.async {
                    self.showSelectionMenuController()
                }
            }

            @objc func shareMenuItemTapped() {
                guard let text = commandSelectedText()?.string, !text.isEmpty else { return }
                // Present from the label's own controller, and only while nothing covers
                // the label. Presenting from another controller would put the sheet over
                // whatever already covers the label.
                let anchor = selectionRange.flatMap { textLayout.rects(for: $0).first }
                    .map { convertRectFromTextLayout($0, insetForInteraction: false) } ?? bounds
                guard let controller = parentViewController,
                      canPresentSelectionUI(from: anchor)
                else { return }
                let activityController = UIActivityViewController(activityItems: [text], applicationActivities: nil)
                activityController.popoverPresentationController?.sourceView = self
                activityController.popoverPresentationController?.sourceRect = anchor
                controller.present(activityController, animated: true)
            }

            /// Whether the label can show the selection menu: only while it is selectable.
            override open var canBecomeFirstResponder: Bool {
                isSelectable
            }

            /// Enables the label's own menu commands — Copy, Select All, Share — for the
            /// current selection, and nothing else.
            override open func canPerformAction(
                _ action: Selector,
                withSender _: Any?,
            ) -> Bool {
                if action == #selector(copyMenuItemTapped) {
                    return hasCommandSelection
                }
                if action == #selector(selectAllTapped) {
                    return selectAllRange() != nil && !isEntireTextSelected
                }
                if action == #selector(shareMenuItemTapped) {
                    return (commandSelectedText()?.string ?? "").isEmpty == false
                }
                return false
            }

            func availableTextSelectionMenuItems() -> [TextLabelMenuItem] {
                TextLabelMenuItem.allCases.filter { item in
                    canPerformAction(item.action, withSender: nil)
                }
            }

            /// The available selection menu items as actions, for the edit menu and
            /// the Mac Catalyst context menu.
            func makeSelectionMenuActions() -> [UIAction] {
                availableTextSelectionMenuItems().map { item in
                    let selector = item.action
                    return UIAction(title: item.title, image: item.image) { [weak self] _ in
                        self?.perform(selector)
                    }
                }
            }

            #if !targetEnvironment(macCatalyst)
                @available(iOS 16.0, visionOS 1.0, *)
                private func showEditMenuController(from unionRect: CGRect) {
                    // The system offers its text commands only to the proxy, so the
                    // proxy presents the menu as the first responder.
                    guard let proxy = inputProxy, becomeSelectionFirstResponder() else { return }
                    let editMenuInteraction = proxy.editMenuInteraction
                    editMenuTargetRect = unionRect
                    Self.menuOwnerIdentifier = id

                    if isEditMenuVisible {
                        editMenuInteraction.updateVisibleMenuPosition(animated: false)
                        return
                    }

                    isEditMenuVisible = true
                    let sourcePoint = convert(CGPoint(x: unionRect.midX, y: unionRect.midY), to: proxy)
                    let configuration = UIEditMenuConfiguration(identifier: nil, sourcePoint: sourcePoint)
                    editMenuInteraction.presentEditMenu(with: configuration)
                }
            #endif
        }
    #endif

    #if !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)
        @available(iOS 16.0, visionOS 1.0, *)
        extension TextLabelView: @preconcurrency UIEditMenuInteractionDelegate {
            public func editMenuInteraction(
                _: UIEditMenuInteraction,
                menuFor _: UIEditMenuConfiguration,
                suggestedActions: [UIMenuElement],
            ) -> UIMenu? {
                selectionMenu(suggestedActions: suggestedActions)
            }

            public func editMenuInteraction(
                _ interaction: UIEditMenuInteraction,
                targetRectFor _: UIEditMenuConfiguration,
            ) -> CGRect {
                convert(editMenuTargetRect, to: interaction.view)
            }

            public func editMenuInteraction(
                _: UIEditMenuInteraction,
                willDismissMenuFor _: UIEditMenuConfiguration,
                animator _: UIEditMenuInteractionAnimating,
            ) {
                isEditMenuVisible = false
                editMenuDismissalTime = ProcessInfo.processInfo.systemUptime
            }
        }
    #endif

    extension TextLabelView {
        func isPointerDevice(touch: UITouch) -> Bool {
            #if targetEnvironment(macCatalyst)
                true // Mac Catalyst is always a pointer device
            #else
                switch touch.type {
                case .indirectPointer, .pencil:
                    true
                default:
                    false
                }
            #endif
        }
    }

#endif
