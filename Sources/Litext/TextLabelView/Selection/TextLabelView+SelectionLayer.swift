#if !os(watchOS)

    import CoreGraphics
    import CoreText
    import Foundation
    import QuartzCore

    private let kDeduplicateSelectionNotification = Notification.Name("TextLabelViewDeduplicateSelectionNotification")

    extension TextLabelView {
        var hasIdleSelectionUI: Bool {
            guard selectionGroup == nil, selectionRange == nil, selectionLayer == nil else { return false }
            #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)
                guard selectionHandleStart.isHidden,
                      selectionHandleEnd.isHidden,
                      !interactionState.isDraggingSelectionHandle,
                      selectionHandleGrabGesture?.window == nil,
                      selectionDismissGesture?.window == nil
                else { return false }
                #if !os(visionOS)
                    guard selectionLoupe == nil, systemSelectionDisplayStorage == nil else { return false }
                #endif
            #endif
            return true
        }

        func updateSelectionLayer(presentsMenu: Bool = true) {
            if !presentsMenu, hasIdleSelectionUI {
                return
            }
            #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(visionOS)
                if updateSystemSelectionDisplay(presentsMenu: presentsMenu) {
                    return
                }
            #endif
            #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
                selectionHandleStart.isHidden = true
                selectionHandleEnd.isHidden = true
                defer { updateSelectionWindowGestures() }
            #endif

            let selectionRects = selectionRange.flatMap { $0.location != NSNotFound && $0.length > 0 ? textLayout.rects(for: $0) : nil } ?? []
            guard let range = selectionRange, !selectionRects.isEmpty else {
                #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
                    if presentsMenu {
                        hideSelectionMenuController()
                    }
                    #if !os(visionOS)
                        if selectionGroup?.hasSelection != true {
                            endSelectionLoupe()
                        }
                    #endif
                #endif
                clearSelectionLayer()
                return
            }

            let path = CGMutablePath()
            for rect in selectionRects {
                path.addRect(convertRectFromTextLayout(rect, insetForInteraction: false))
            }
            updateSelectionLayer(withPath: path)

            #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS)
                if presentsMenu {
                    showSelectionMenuController(selectionRects: selectionRects)
                }
                selectionHandleStart.isHidden = !(selectionGroup?.showsHandle(true, in: self) ?? true)
                selectionHandleEnd.isHidden = !(selectionGroup?.showsHandle(false, in: self) ?? true)

                let handleColor = selectionBackgroundColor?.withAlphaComponent(1.0)
                selectionHandleStart.updateHandleColor(handleColor)
                selectionHandleEnd.updateHandleColor(handleColor)

                func handleRect(char: Int, caret: Int) -> CGRect {
                    let raw = textLayout.rects(for: NSRange(location: char, length: 1)).first
                        ?? textLayout.caretRect(at: caret, onLineOf: char) ?? .zero
                    return convertRectFromTextLayout(raw, insetForInteraction: false)
                }
                let lastChar = NSMaxRange(range) - 1
                selectionHandleStart.frame = selectionHandleStart.frame(forLineRect: handleRect(char: range.location, caret: range.location))
                selectionHandleEnd.frame = selectionHandleEnd.frame(forLineRect: handleRect(char: lastChar, caret: lastChar + 1))
            #endif

            if presentsMenu {
                broadcastSelection()
            }
        }

        func broadcastSelection() {
            NotificationCenter.default.post(name: kDeduplicateSelectionNotification, object: self)
        }

        func registerNotificationCenterForSelectionDeduplicate() {
            NotificationCenter.default.addObserver(self, selector: #selector(deduplicateSelection), name: kDeduplicateSelectionNotification, object: nil)
        }

        @objc private func deduplicateSelection(_ notification: Notification) {
            guard let object = notification.object as? TextLabelView, object != self else { return }
            if let selectionGroup {
                if object.selectionGroup !== selectionGroup, selectionGroup.hasSelection {
                    selectionGroup.clearSelection()
                }
            } else {
                clearSelection()
            }
        }

        private func updateSelectionLayer(withPath path: CGPath) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let layer = selectionLayer ?? {
                let created = CAShapeLayer()
                backingLayer?.insertSublayer(created, at: 0)
                selectionLayer = created
                return created
            }()
            layer.path = path
            layer.fillColor = (selectionBackgroundColor ?? defaultSelectionTint).cgColor
        }

        func clearSelectionLayer() {
            selectionLayer?.removeFromSuperlayer()
            selectionLayer = nil
        }
    }

#endif // !os(watchOS)
