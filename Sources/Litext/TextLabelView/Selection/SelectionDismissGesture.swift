#if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)

    import UIKit

    /// Window-level recognizer that clears a label's selection on taps elsewhere on its screen,
    /// or when a text field/view in the same window begins editing.
    @MainActor
    final class SelectionDismissGesture: NSObject, UIGestureRecognizerDelegate {
        private weak var label: TextLabelView?
        let recognizer = UITapGestureRecognizer()

        init(label: TextLabelView) {
            self.label = label
            super.init()
            recognizer.cancelsTouchesInView = false
            recognizer.delaysTouchesBegan = false
            recognizer.delaysTouchesEnded = false
            recognizer.delegate = self
            recognizer.addTarget(self, action: #selector(handleTap))
            for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(editingDidBegin), name: name, object: nil)
            }
        }

        var window: UIWindow? {
            recognizer.view as? UIWindow
        }

        func attach(to window: UIWindow?) {
            guard recognizer.view !== window else { return }
            detach()
            window?.addGestureRecognizer(recognizer)
        }

        func detach() {
            recognizer.view?.removeGestureRecognizer(recognizer)
        }

        nonisolated func detachWhenLabelDeallocates() {
            if Thread.isMainThread {
                MainActor.assumeIsolated { detach() }
            } else {
                DispatchQueue.main.async { self.detach() }
            }
        }

        func dismissesSelection(atWindowPoint point: CGPoint, on hitView: UIView?, at time: TimeInterval) -> Bool {
            guard let label, let window, label.window === window, let hitView,
                  !label.selectionMenuShowed(atTouchTime: time)
            else { return false }
            let members = label.selectionGroup?.labels ?? [label]
            if members.contains(where: { hitView.isDescendant(of: $0) })
                || members.contains(where: { $0.selectionHandleKind(atWindowPoint: point, in: window) != nil })
            {
                return false
            }
            var controller = label.parentViewController
            while let parent = controller?.parent {
                controller = parent
            }
            return hitView.isDescendant(of: controller?.view ?? window)
        }

        func dismiss() {
            label?.clearSelection()
        }

        @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            dismiss()
        }

        @objc private func editingDidBegin(_ notification: Notification) {
            guard let window, let editor = notification.object as? UIView, editor.window === window else { return }
            dismiss()
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            dismissesSelection(atWindowPoint: touch.location(in: nil), on: touch.view, at: touch.timestamp)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
            true
        }
    }

    extension TextLabelView {
        func updateSelectionDismissGesture() {
            guard (selectionRange?.length ?? 0) > 0, !isHidden, let window else {
                selectionDismissGesture?.detach()
                return
            }
            let gesture = selectionDismissGesture ?? SelectionDismissGesture(label: self)
            selectionDismissGesture = gesture
            gesture.attach(to: window)
        }
    }

#endif
