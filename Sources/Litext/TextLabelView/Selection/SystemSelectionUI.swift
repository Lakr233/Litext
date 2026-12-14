#if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS) && !os(visionOS)

    import UIKit

    /// Hosts one `UITextSelectionDisplayInteraction` for a label or `TextSelectionGroup`.
    @available(iOS 17.0, *)
    @MainActor
    final class SystemSelectionDisplay: NSObject {
        private let interaction: UITextSelectionDisplayInteraction
        private weak var proxy: TextLabelInputProxy?

        var owner: TextLabelView? {
            proxy?.label
        }

        init(proxy: TextLabelInputProxy) {
            self.proxy = proxy
            interaction = UITextSelectionDisplayInteraction(textInput: proxy, delegate: proxy)
            super.init()
        }

        func update() {
            guard let proxy else { detach(); return }
            let view = proxy.textInputView
            let hiddenSelection = proxy.documentLabels.contains { $0.isHidden && ($0.selectionRange?.length ?? 0) > 0 }
            guard proxy.selectedTextRange?.isEmpty == false, view.window != nil, !view.isHidden, !hiddenSelection else {
                interaction.isActivated = false
                return
            }
            if interaction.view !== view {
                detach()
                view.addInteraction(interaction)
            }
            interaction.isActivated = true
            interaction.setNeedsSelectionUpdate()
            interaction.layoutManagedSubviews()
            interaction.highlightView.isUserInteractionEnabled = false
            interaction.handleViews.forEach { $0.isUserInteractionEnabled = false }
        }

        func handle(_ kind: SelectionHandle.Kind, in label: TextLabelView) -> UIView? {
            guard interaction.isActivated, label.selectionGroup?.showsHandle(kind == .start, in: label) ?? true else { return nil }
            let edge: NSDirectionalRectEdge = kind == .start ? .leading : .trailing
            return interaction.handleViews.first { $0.direction.contains(edge) && !$0.isHidden }
        }

        func detach() {
            interaction.isActivated = false
            interaction.view?.removeInteraction(interaction)
        }

        isolated deinit { detach() }
    }

    @available(iOS 17.0, *)
    extension TextLabelInputProxy: UITextSelectionDisplayInteractionDelegate {}

    /// One loupe session per selection gesture, even across labels in a group.
    @MainActor
    final class SelectionLoupe {
        private var sessionStorage: AnyObject?
        private(set) weak var coordinateView: UIView?

        func begin(at point: CGPoint, from widget: UIView?, in view: UIView) {
            invalidate()
            coordinateView = view
            if #available(iOS 17.0, *) {
                sessionStorage = UITextLoupeSession.begin(at: point, fromSelectionWidgetView: widget, in: view)
            }
        }

        func move(to point: CGPoint, caret: CGRect) {
            if #available(iOS 17.0, *), let session = sessionStorage as? UITextLoupeSession {
                session.move(to: point, withCaretRect: caret, trackingCaret: !caret.isNull)
            }
        }

        func invalidate() {
            if #available(iOS 17.0, *) {
                (sessionStorage as? UITextLoupeSession)?.invalidate()
            }
            sessionStorage = nil
            coordinateView = nil
        }

        isolated deinit { invalidate() }
    }

    extension TextLabelView {
        var usesSystemSelectionDisplay: Bool {
            guard #available(iOS 17.0, *) else { return false }
            if let group = selectionGroup {
                return group.labels.allSatisfy { $0.selectionBackgroundColor == nil }
            }
            return selectionBackgroundColor == nil
        }

        @available(iOS 17.0, *)
        var systemSelectionDisplay: SystemSelectionDisplay? {
            get { (selectionGroup != nil ? selectionGroup?.systemSelectionDisplayStorage : systemSelectionDisplayStorage) as? SystemSelectionDisplay }
            set {
                if let group = selectionGroup {
                    group.systemSelectionDisplayStorage = newValue
                } else {
                    systemSelectionDisplayStorage = newValue
                }
            }
        }

        func updateSystemSelectionDisplay(presentsMenu: Bool) -> Bool {
            guard #available(iOS 17.0, *) else { return false }
            guard usesSystemSelectionDisplay else {
                systemSelectionDisplay?.detach()
                systemSelectionDisplay = nil
                return false
            }
            clearSelectionLayer()
            selectionHandleStart.isHidden = true
            selectionHandleEnd.isHidden = true
            let hasSelection = hasCommandSelection
            let selectable = selectionGroup?.labels.filter(\.isSelectable) ?? [self]
            let owner = selectable.first { $0.window != nil && !$0.isHidden } ?? selectable.first ?? self
            if hasSelection, systemSelectionDisplay?.owner !== owner {
                systemSelectionDisplay?.detach()
                systemSelectionDisplay = owner.inputProxy.map(SystemSelectionDisplay.init)
            }
            systemSelectionDisplay?.update()
            updateSelectionWindowGestures()
            if !hasSelection {
                endSelectionLoupe()
            }
            if presentsMenu {
                if hasSelection {
                    showSelectionMenuController()
                    broadcastSelection()
                } else {
                    hideSelectionMenuController()
                }
            }
            return true
        }

        func displayedSelectionHandle(_ kind: SelectionHandle.Kind) -> UIView? {
            if #available(iOS 17.0, *), usesSystemSelectionDisplay {
                return systemSelectionDisplay?.handle(kind, in: self)
            }
            let handle = selectionHandle(kind)
            return handle.isHidden ? nil : handle
        }

        func selectionHandleAnchor(_ kind: SelectionHandle.Kind) -> CGPoint? {
            guard displayedSelectionHandle(kind) != nil else { return nil }
            if #available(iOS 17.0, *), usesSystemSelectionDisplay, let proxy = existingInputProxy, let range = selectionRange {
                let local = kind == .start ? range.location : NSMaxRange(range)
                let rect = proxy.caretRect(for: TextLabelTextPosition(proxy.documentOffset(in: self) + local))
                guard !rect.isNull else { return nil }
                return proxy.textInputView.convert(CGPoint(x: rect.midX, y: rect.midY), to: self)
            }
            let old = selectionHandle(kind)
            return old.convert(old.lineAnchor, to: self)
        }

        func beginSelectionLoupe(at point: CGPoint, kind: SelectionHandle.Kind, fromHandle: Bool = false) {
            guard window != nil else { return }
            let loupe = SelectionLoupe()
            selectionLoupe?.invalidate()
            selectionLoupe = loupe
            loupe.begin(at: point, from: fromHandle ? displayedSelectionHandle(kind) : nil, in: self)
            moveSelectionLoupe(at: point, kind: kind)
        }

        func moveSelectionLoupe(at point: CGPoint, kind: SelectionHandle.Kind) {
            guard let window, let loupe = selectionLoupe, let coordinateView = loupe.coordinateView else { return }
            let endpointLabel: TextLabelView? = if let group = selectionGroup, let selection = group.selection {
                group.memberLabel(at: (kind == .start ? selection.start : selection.end).member)
            } else {
                self
            }
            guard let endpointLabel, endpointLabel.window === window, let range = endpointLabel.selectionRange, range.length > 0 else {
                endSelectionLoupe()
                return
            }
            let index = kind == .start ? range.location : NSMaxRange(range)
            let caret = endpointLabel.textLayout.caretRect(at: index, onLineOf: kind == .start ? range.location : index - 1).map {
                var rect = endpointLabel.convertRectFromTextLayout($0, insetForInteraction: false)
                rect.size.width = max(1, rect.width)
                return endpointLabel.convert(rect, to: coordinateView)
            } ?? .null
            loupe.move(to: convert(point, to: coordinateView), caret: caret)
        }

        func endSelectionLoupe() {
            selectionLoupe?.invalidate()
            selectionLoupe = nil
        }
    }

#endif
