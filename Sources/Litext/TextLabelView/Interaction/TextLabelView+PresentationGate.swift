#if canImport(UIKit) && !os(tvOS) && !os(watchOS)

    import UIKit

    extension TextLabelView {
        var parentViewController: UIViewController? {
            next.flatMap { sequence(first: $0, next: \.next).first { $0 is UIViewController } as? UIViewController }
        }

        func canPresentSelectionUI(from rect: CGRect, hitTests: Bool = true) -> Bool {
            guard let window, !window.isHidden else { return false }
            if let controller = parentViewController,
               controller.presentedViewController != nil
               || sequence(first: controller, next: \.parent).contains(where: { $0.isBeingDismissed || $0.isMovingFromParent })
            {
                return false
            }
            guard hitTests else { return true }
            let visible = convert(rect, to: window).intersection(window.bounds)
            guard !visible.isNull else { return false }
            return [visible.midY, visible.minY + 1, visible.maxY - 1].contains {
                isOnOwnScreen(atWindowPoint: CGPoint(x: visible.midX, y: min(max($0, visible.minY), visible.maxY)))
            }
        }

        func isOnOwnScreen(atWindowPoint point: CGPoint) -> Bool {
            guard let window, let hitView = window.hitTest(point, with: nil) else { return false }
            return hitView.isDescendant(of: parentViewController?.view ?? window)
        }
    }

#elseif canImport(AppKit) && !targetEnvironment(macCatalyst)

    import AppKit

    extension TextLabelView {
        func canPresentSelectionUI(from rect: CGRect) -> Bool {
            guard let window, window.isVisible, window.attachedSheet == nil,
                  let contentView = window.contentView, !visibleRect.isEmpty
            else { return false }
            let intersected = rect.intersection(visibleRect)
            let probe = intersected.isNull ? visibleRect : intersected
            let windowPoint = convert(CGPoint(x: probe.midX, y: probe.midY), to: nil)
            let point = contentView.superview?.convert(windowPoint, from: nil) ?? windowPoint
            guard let hitView = contentView.hitTest(point) else { return false }
            return hitView === self || hitView.isDescendant(of: self)
        }
    }

#endif
