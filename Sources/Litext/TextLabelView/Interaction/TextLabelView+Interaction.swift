import Foundation

#if !os(watchOS)

    private let kMinimalDistanceToMove: CGFloat = 3.0
    private let kMultiClickTimeThreshold: TimeInterval = 0.25

    extension TextLabelView {
        enum HitTarget {
            case outside, attachment, interactiveText, passThrough
        }

        func hitTarget(at localPoint: CGPoint) -> HitTarget {
            guard bounds.contains(localPoint) else { return .outside }
            if isLocationAboveAttachmentView(location: localPoint) {
                return .attachment
            }
            return isSelectable || linkRegion(at: localPoint) != nil ? .interactiveText : .passThrough
        }

        func setInteractionStateToBegin(initialLocation: CGPoint) {
            interactionState.initialTouchLocation = initialLocation
            interactionState.isFirstMove = true
            interactionState.clickCountAtBegin = 1
            interactionState.isForwardingToSuper = false
            interactionState.isTapCancelled = false
            interactionState.isSecondaryClick = false
            isInteractionInProgress = true
        }

        func bumpClickCountIfWithinTimeGap() {
            let now = Date().timeIntervalSince1970
            if now - interactionState.lastClickTime <= kMultiClickTimeThreshold {
                interactionState.clickCount += 1
            }
            interactionState.lastClickTime = now
            scheduleContinuousStateReset()
        }

        func scheduleContinuousStateReset() {
            if interactionState.hasPendingContinuousStateReset {
                NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(performContinuousStateReset), object: nil)
            }
            interactionState.hasPendingContinuousStateReset = true
            perform(#selector(performContinuousStateReset), with: nil, afterDelay: kMultiClickTimeThreshold)
        }

        func cancelAndResetContinuousState() {
            if interactionState.hasPendingContinuousStateReset {
                NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(performContinuousStateReset), object: nil)
            }
            performContinuousStateReset()
        }

        @objc func performContinuousStateReset() {
            interactionState.hasPendingContinuousStateReset = false
            interactionState.clickCount = 1
            interactionState.lastClickTime = 0
        }

        func isTouchReallyMoved(_ point: CGPoint) -> Bool {
            hypot(point.x - interactionState.initialTouchLocation.x, point.y - interactionState.initialTouchLocation.y) > kMinimalDistanceToMove
        }
    }

#endif // !os(watchOS)
