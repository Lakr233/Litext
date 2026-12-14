#if canImport(UIKit) && !os(tvOS) && !os(watchOS)

    import UIKit

    /// One of the two selection grabbers on iOS and visionOS.
    open class SelectionHandle: UIView {
        static let knobDiameter: CGFloat = 16.5
        static let knobRadius: CGFloat = knobDiameter / 2
        static let knobOverlap: CGFloat = 3
        static let knobExtent: CGFloat = knobDiameter - knobOverlap
        static let handleWidth: CGFloat = knobDiameter * 2
        static let stickOutset: CGFloat = 1
        static let stickWidth: CGFloat = 2
        static let knobExtraResponsiveArea: CGFloat = 20

        /// Which end of the selection a handle marks.
        public enum Kind { case start, end }

        /// The end of the selection this handle marks.
        public let kind: Kind

        private let knobView = UIView()
        private let stickView = UIView()
        private(set) var handleColor: UIColor = defaultSelectionHandleTint {
            didSet {
                knobView.backgroundColor = handleColor
                stickView.backgroundColor = handleColor
            }
        }

        func updateHandleColor(_ color: UIColor?) {
            handleColor = color ?? defaultSelectionHandleTint
        }

        /// Creates a handle for one end of a selection.
        public init(kind: Kind) {
            self.kind = kind
            super.init(frame: .zero)
            setupView()
        }

        public required init?(coder: NSCoder) {
            kind = .start
            super.init(coder: coder)
            setupView()
        }

        private func setupView() {
            backgroundColor = .clear
            isUserInteractionEnabled = false
            stickView.backgroundColor = handleColor
            stickView.layer.cornerRadius = Self.stickWidth / 2
            knobView.backgroundColor = handleColor
            knobView.layer.cornerRadius = Self.knobRadius
            knobView.layer.shadowColor = UIColor.black.cgColor
            knobView.layer.shadowOffset = CGSize(width: 0, height: 2)
            knobView.layer.shadowOpacity = 0.3
            knobView.layer.shadowRadius = 8
            addSubview(stickView)
            addSubview(knobView)
        }

        func frame(forLineRect lineRect: CGRect) -> CGRect {
            let isStart = kind == .start
            let x = (isStart ? lineRect.minX - Self.stickOutset : lineRect.maxX + Self.stickOutset) - Self.handleWidth / 2
            return CGRect(x: x, y: isStart ? lineRect.minY - Self.knobExtent : lineRect.minY, width: Self.handleWidth, height: lineRect.height + Self.knobExtent)
        }

        var lineAnchor: CGPoint {
            let isStart = kind == .start
            return CGPoint(x: bounds.midX, y: (isStart ? Self.knobExtent + bounds.height : bounds.height - Self.knobExtent) / 2)
        }

        /// Lays out the knob and stick for the handle's kind.
        override open func layoutSubviews() {
            super.layoutSubviews()
            let isStart = kind == .start
            let stickMinY: CGFloat = isStart ? Self.knobRadius : 0
            let stickMaxY: CGFloat = isStart ? bounds.height : bounds.height - Self.knobRadius
            stickView.frame = CGRect(x: bounds.midX - Self.stickWidth / 2, y: stickMinY, width: Self.stickWidth, height: max(0, stickMaxY - stickMinY))
            knobView.frame = CGRect(x: bounds.midX - Self.knobRadius, y: isStart ? 0 : bounds.height - Self.knobDiameter, width: Self.knobDiameter, height: Self.knobDiameter)
            knobView.layer.shadowPath = UIBezierPath(ovalIn: knobView.bounds).cgPath
        }

        var grabArea: CGRect {
            frame.insetBy(dx: -Self.knobExtraResponsiveArea, dy: -Self.knobExtraResponsiveArea)
        }

        func knobDistance(to point: CGPoint) -> CGFloat {
            hypot(point.x - frame.midX, point.y - (kind == .start ? frame.minY + Self.knobRadius : frame.maxY - Self.knobRadius))
        }
    }

    #if !targetEnvironment(macCatalyst)

        /// Window-level recognizer driving selection handle drags directly from touches,
        /// avoiding iOS 18 context-menu action delays and out-of-bounds clipping.
        @MainActor
        final class SelectionHandleGrabGesture: NSObject, UIGestureRecognizerDelegate {
            private weak var label: TextLabelView?
            let recognizer = Recognizer()
            private var drag: (kind: SelectionHandle.Kind, anchor: CGPoint, touchLocation: CGPoint)?

            init(label: TextLabelView) {
                self.label = label
                super.init()
                recognizer.delaysTouchesBegan = true
                recognizer.delegate = self
                recognizer.grab = self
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
                guard let view = recognizer.view else { return }
                view.removeGestureRecognizer(recognizer)
                endDrag()
            }

            nonisolated func detachWhenLabelDeallocates() {
                if Thread.isMainThread {
                    MainActor.assumeIsolated { detach() }
                } else {
                    DispatchQueue.main.async { self.detach() }
                }
            }

            func handleKind(atWindowPoint point: CGPoint) -> SelectionHandle.Kind? {
                guard let label, let window else { return nil }
                return label.selectionHandleKind(atWindowPoint: point, in: window)
            }

            fileprivate func touchDidBegin(_ touch: UITouch) {
                guard drag == nil, let label, let kind = handleKind(atWindowPoint: touch.location(in: nil)) else { return }
                let anchor: CGPoint
                #if !os(visionOS)
                    guard let point = label.selectionHandleAnchor(kind) else { return }
                    anchor = point
                #else
                    let handle = label.selectionHandle(kind)
                    anchor = handle.convert(handle.lineAnchor, to: label)
                #endif
                let touchLocation = touch.location(in: label)
                drag = (kind, anchor, touchLocation)
                label.selectionHandleDidBeginDrag(kind)
                #if !os(visionOS)
                    label.beginSelectionLoupe(at: touchLocation, kind: kind, fromHandle: true)
                #endif
            }

            fileprivate func touchDidMove(_ touch: UITouch) {
                guard let drag, let label else { return }
                let location = touch.location(in: label)
                let point = CGPoint(x: drag.anchor.x + location.x - drag.touchLocation.x, y: drag.anchor.y + location.y - drag.touchLocation.y)
                label.selectionHandleDidMove(drag.kind, toLocationInSuperView: point)
                #if !os(visionOS)
                    label.moveSelectionLoupe(at: location, kind: drag.kind)
                #endif
            }

            fileprivate func endDrag() {
                guard let drag else { return }
                self.drag = nil
                #if !os(visionOS)
                    label?.endSelectionLoupe()
                #endif
                label?.selectionHandleDidEndDrag(drag.kind)
            }

            func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
                handleKind(atWindowPoint: touch.location(in: nil)) != nil
            }

            final class Recognizer: UIGestureRecognizer {
                fileprivate weak var grab: SelectionHandleGrabGesture?

                override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
                    super.touchesBegan(touches, with: event)
                    guard let touch = touches.first, let grab, grab.handleKind(atWindowPoint: touch.location(in: nil)) != nil else {
                        state = .failed
                        return
                    }
                    grab.touchDidBegin(touch)
                    state = .began
                }

                override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
                    super.touchesMoved(touches, with: event)
                    guard let touch = touches.first else { return }
                    grab?.touchDidMove(touch)
                    state = .changed
                }

                override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
                    super.touchesEnded(touches, with: event)
                    state = .ended
                    grab?.endDrag()
                }

                override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
                    super.touchesCancelled(touches, with: event)
                    state = .cancelled
                    grab?.endDrag()
                }

                override func canPrevent(_ other: UIGestureRecognizer) -> Bool {
                    grab?.label?.interactionState.isDraggingSelectionHandle == true && !(other.delegate is SelectionHandleGrabGesture)
                }

                override func canBePrevented(by other: UIGestureRecognizer) -> Bool {
                    grab?.label?.interactionState.isDraggingSelectionHandle == true ? false : super.canBePrevented(by: other)
                }

                override func reset() {
                    super.reset()
                    grab?.endDrag()
                }
            }
        }

        extension TextLabelView {
            func selectionHandle(_ kind: SelectionHandle.Kind) -> SelectionHandle {
                kind == .start ? selectionHandleStart : selectionHandleEnd
            }

            func selectionHandleKind(at point: CGPoint) -> SelectionHandle.Kind? {
                [SelectionHandle.Kind.start, .end].compactMap { kind -> (SelectionHandle.Kind, CGFloat)? in
                    #if !os(visionOS)
                        if #available(iOS 17.0, *), usesSystemSelectionDisplay {
                            guard let handle = displayedSelectionHandle(kind) else { return nil }
                            let rect = handle.convert(handle.bounds, to: self)
                            guard rect.insetBy(dx: -22, dy: -22).contains(point) else { return nil }
                            return (kind, hypot(point.x - rect.midX, point.y - (kind == .start ? rect.minY : rect.maxY)))
                        }
                    #endif
                    let handle = selectionHandle(kind)
                    guard !handle.isHidden, handle.grabArea.contains(point) else { return nil }
                    return (kind, handle.knobDistance(to: point))
                }.min { $0.1 < $1.1 }?.0
            }

            private static var isTestingHandleOcclusion = false

            func selectionHandleKind(atWindowPoint point: CGPoint, in window: UIWindow) -> SelectionHandle.Kind? {
                guard self.window === window, isVisibleForHandleGrab,
                      let kind = selectionHandleKind(at: window.convert(point, to: self))
                else { return nil }
                // Avoid recursing when a host calls `isSelectionHandle(atWindowPoint:)` from `hitTest(_:with:)`.
                guard !Self.isTestingHandleOcclusion else { return kind }
                Self.isTestingHandleOcclusion = true
                defer { Self.isTestingHandleOcclusion = false }
                if window.hitTest(point, with: nil) != nil, !isOnOwnScreen(atWindowPoint: point) {
                    return nil
                }
                return kind
            }

            var isVisibleForHandleGrab: Bool {
                window != nil && !sequence(first: self as UIView, next: \.superview)
                    .prefix { !($0 is UIWindow) }
                    .contains { $0.isHidden || $0.alpha < 0.01 || !$0.isUserInteractionEnabled }
            }

            func updateSelectionWindowGestures() {
                updateSelectionHandleGrabGesture()
                updateSelectionDismissGesture()
            }

            func updateSelectionHandleGrabGesture() {
                #if !os(visionOS)
                    let showsHandles = displayedSelectionHandle(.start) != nil || displayedSelectionHandle(.end) != nil
                #else
                    let showsHandles = !selectionHandleStart.isHidden || !selectionHandleEnd.isHidden
                #endif
                guard showsHandles || interactionState.isDraggingSelectionHandle, !isHidden, let window else {
                    selectionHandleGrabGesture?.detach()
                    return
                }
                let gesture = selectionHandleGrabGesture ?? SelectionHandleGrabGesture(label: self)
                selectionHandleGrabGesture = gesture
                gesture.attach(to: window)
            }

            func selectionHandleDidBeginDrag(_: SelectionHandle.Kind) {
                interactionState.isDraggingSelectionHandle = true
                isInteractionInProgress = true
                hideSelectionMenu()
            }

            func selectionHandleDidMove(_ kind: SelectionHandle.Kind, toLocationInSuperView point: CGPoint) {
                if let selectionGroup {
                    selectionGroup.moveEnd(isStart: kind == .start, toWindowPoint: convert(point, to: nil))
                    reportSelectionDrag(at: point)
                    return
                }
                guard let selectionRange, let textLocation = nearestTextIndexAtPoint(point) else { return }
                let start = kind == .start ? min(textLocation, NSMaxRange(selectionRange) - 1) : selectionRange.location
                let end = kind == .start ? NSMaxRange(selectionRange) : max(textLocation, selectionRange.location + 1)
                setSelectionRange(NSRange(location: start, length: end - start), presentsMenu: false)
                reportSelectionDrag(at: point)
            }

            func selectionHandleDidEndDrag(_: SelectionHandle.Kind) {
                interactionState.isDraggingSelectionHandle = false
                isInteractionInProgress = false
                if let selectionGroup {
                    updateSelectionWindowGestures()
                    selectionGroup.presentSelection()
                } else if selectionRange != nil {
                    updateSelectionLayer()
                }
            }
        }

        #if !os(visionOS)
            public extension TextLabelView {
                /// Whether a touch at `point`, in the label's window coordinates, lands on one of its selection handles.
                func isSelectionHandle(atWindowPoint point: CGPoint) -> Bool {
                    guard let window else { return false }
                    return selectionHandleKind(atWindowPoint: point, in: window) != nil
                }
            }

            public extension TextSelectionGroup {
                /// Whether a touch at `point`, in window coordinates, lands on a selection handle of a member in that window.
                func isSelectionHandle(atWindowPoint point: CGPoint) -> Bool {
                    labels.contains { $0.isSelectionHandle(atWindowPoint: point) }
                }
            }
        #endif

    #endif

#endif
