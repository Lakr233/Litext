import CoreText
import Foundation

#if os(watchOS)
    import SwiftUI
#endif

extension TextLabel {
    /// Provides the attributed text used when an attachment view is copied.
    @MainActor
    public protocol AttachmentRepresentable {
        func attributedStringRepresentation() -> NSAttributedString
    }

    /// An inline attachment occupying `size` in CoreText layout.
    @MainActor
    open class Attachment: NSObject {
        /// The object replacement character an attachment occupies in the string.
        public nonisolated static let replacementText = "\u{FFFC}"

        /// The size CoreText reserves for this attachment.
        open var size: CGSize = .zero {
            didSet { runMetrics.size = size }
        }

        /// Distance below the baseline in points; `nil` defaults to 10% of `size.height`.
        open var descent: CGFloat? {
            didSet { runMetrics.descent = descent }
        }

        nonisolated let runMetrics = RunMetrics()
        private var cachedRunDelegate: CTRunDelegate?

        #if !os(watchOS)
            /// The inline platform view embedded at this attachment's rect.
            open var view: PlatformView?
        #else
            /// The inline SwiftUI view embedded at this attachment's rect.
            open var swiftUIView: AnyView?
        #endif

        /// Creates an empty attachment.
        override public init() {
            super.init()
        }

        #if !os(watchOS)
            /// Creates an attachment with a size and an optional platform view.
            public convenience init(size: CGSize, view: PlatformView? = nil) {
                self.init()
                self.size = size
                self.view = view
            }
        #else
            /// Creates an attachment with a size and an optional SwiftUI view.
            public convenience init(size: CGSize, swiftUIView: AnyView? = nil) {
                self.init()
                self.size = size
                self.swiftUIView = swiftUIView
            }
        #endif

        /// Returns a one-character attributed string representing this attachment.
        open func attributedString(attributes: [NSAttributedString.Key: Any] = [:]) -> NSAttributedString {
            var merged = attributes
            merged[.litextAttachment] = self
            merged[kCTRunDelegateAttributeName as NSAttributedString.Key] = runDelegate
            return NSAttributedString(string: Self.replacementText, attributes: merged)
        }

        /// Returns the attributed text copied for this attachment.
        open func attributedStringRepresentation() -> NSAttributedString {
            #if !os(watchOS)
                if let view = view as? AttachmentRepresentable {
                    return view.attributedStringRepresentation()
                }
            #endif
            return NSAttributedString(string: " ")
        }

        /// The cached CoreText run delegate reporting this attachment's metrics.
        open var runDelegate: CTRunDelegate {
            syncRunMetrics()
            if let cachedRunDelegate {
                return cachedRunDelegate
            }
            var callbacks = RunMetrics.callbacks
            let unmanagedMetrics = Unmanaged.passRetained(runMetrics)
            guard let delegate = CTRunDelegateCreate(&callbacks, unmanagedMetrics.toOpaque()) else {
                unmanagedMetrics.release()
                fatalError("Unable to create CTRunDelegate for TextLabel.Attachment")
            }
            cachedRunDelegate = delegate
            return delegate
        }

        @discardableResult
        func syncRunMetrics() -> (size: CGSize, descent: CGFloat?) {
            runMetrics.size = size
            runMetrics.descent = descent
            return (runMetrics.size, runMetrics.descent)
        }
    }
}

extension TextLabel.Attachment {
    /// Metrics box retained by the run delegate instead of the attachment itself.
    final class RunMetrics: @unchecked Sendable {
        var size: CGSize = .zero
        var descent: CGFloat?

        /// Kept outside the @MainActor Attachment so CoreText can call `dealloc` from any thread.
        static let callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateVersion1,
            dealloc: { Unmanaged<RunMetrics>.fromOpaque($0).release() },
            getAscent: {
                let m = Unmanaged<RunMetrics>.fromOpaque($0).takeUnretainedValue()
                return m.size.height - m.resolvedDescent
            },
            getDescent: { Unmanaged<RunMetrics>.fromOpaque($0).takeUnretainedValue().resolvedDescent },
            getWidth: { Unmanaged<RunMetrics>.fromOpaque($0).takeUnretainedValue().size.width },
        )

        var resolvedDescent: CGFloat {
            guard let descent, descent.isFinite else { return size.height * 0.1 }
            return min(max(descent, 0), max(size.height, 0))
        }
    }
}

#if !os(watchOS)
    extension TextLabelView {
        func isLocationAboveAttachmentView(location: CGPoint) -> Bool {
            attachmentViews.contains { $0.frame.contains(location) }
        }

        func updateAttachmentViews() {
            guard !highlightRegions.isEmpty || !attachmentViews.isEmpty else { return }
            var newViews: Set<PlatformView> = []
            for region in highlightRegions where region.kind == .attachment {
                guard let view = (region.attributes[.litextAttachment] as? TextLabel.Attachment)?.view,
                      let firstRect = region.rects.first
                else { continue }
                if view.superview != self {
                    addSubview(view)
                }
                newViews.insert(view)
                view.frame = pixelAlign(convertRectFromTextLayout(firstRect, insetForInteraction: false))
            }
            // Leave views already claimed by another label.
            attachmentViews.subtracting(newViews).filter { $0.superview === self }.forEach { $0.removeFromSuperview() }
            attachmentViews = newViews
        }
    }
#endif // !os(watchOS)
