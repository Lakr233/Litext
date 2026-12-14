import CoreFoundation
import CoreText
import Foundation
import QuartzCore

#if canImport(UIKit) && !os(watchOS)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

#if !os(watchOS)

    /// Receives link/attachment taps, selection changes, and selection menu requests from a `TextLabelView`.
    @MainActor
    public protocol TextLabelViewDelegate: AnyObject {
        /// Called when a link or attachment is tapped (`location` is in view coordinates).
        func textLabelView(_ textLabelView: TextLabelView, didTapHighlightRegion region: TextLabel.HighlightRegion, at location: CGPoint)
        /// Called when the label's selection range changes.
        func textLabelView(_ textLabelView: TextLabelView, didChangeSelection selection: NSRange?)
        /// Called while a drag extends the selection (`location` is in view coordinates).
        func textLabelView(_ textLabelView: TextLabelView, didDragSelectionAt location: CGPoint)

        #if canImport(UIKit) && !os(tvOS)
            /// Returns a custom edit menu for the selection, or `nil` for the system menu.
            @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
            func textLabelView(_ textLabelView: TextLabelView, editMenuForSelection selection: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu?
        #elseif canImport(AppKit)
            /// Returns a custom context menu for the selection, or `nil` for the default menu.
            func textLabelView(_ textLabelView: TextLabelView, menu: NSMenu, forSelection selection: NSRange, event: NSEvent) -> NSMenu?
        #endif
    }

    public extension TextLabelViewDelegate {
        func textLabelView(_: TextLabelView, didTapHighlightRegion _: TextLabel.HighlightRegion, at _: CGPoint) {}
        func textLabelView(_: TextLabelView, didChangeSelection _: NSRange?) {}
        func textLabelView(_: TextLabelView, didDragSelectionAt _: CGPoint) {}

        #if canImport(UIKit) && !os(tvOS)
            @available(iOS 16.0, macCatalyst 16.0, visionOS 1.0, *)
            func textLabelView(_: TextLabelView, editMenuForSelection _: NSRange, suggestedActions _: [UIMenuElement]) -> UIMenu? {
                nil
            }
        #elseif canImport(AppKit)
            func textLabelView(_: TextLabelView, menu _: NSMenu, forSelection _: NSRange, event _: NSEvent) -> NSMenu? {
                nil
            }
        #endif
    }

    /// A CoreText rich-text label with tappable links, inline attachments, and optional text selection.
    @MainActor
    open class TextLabelView: PlatformView, Identifiable {
        /// A stable identity unique to each label instance.
        public let id: UUID = .init()
        /// The highlight color shown while a link is pressed; `nil` derives it from the link color.
        open var linkHighlightColor: PlatformColor?
        /// The corner radius of the pressed-link highlight, in points.
        open var linkHighlightCornerRadius: CGFloat = 4
        /// Whether a touch or mouse interaction that began on the label is still active.
        public internal(set) var isInteractionInProgress = false
        /// Receives link/attachment taps, selection changes, and menu requests.
        open weak var delegate: TextLabelViewDelegate?
        /// The selection group this label belongs to, if any.
        public internal(set) var selectionGroup: TextSelectionGroup?

        /// The attributed text displayed by the label; copied on assignment and compared for equality.
        open var attributedText: NSAttributedString = .init() {
            didSet {
                // Keep an immutable snapshot so in-place caller edits still trigger updates.
                attributedText = attributedText.copy() as! NSAttributedString
                if attributedText === oldValue || attributedText.isEqual(to: oldValue) {
                    if !textLayout.hasReusableTypesetting {
                        if let prebuilt = pendingPrebuiltLayout {
                            textLayout.adoptTypesetting(from: prebuilt)
                        } else if let prepared = pendingPreparedLayout {
                            textLayout.adoptPreparedLayout(prepared)
                        }
                    }
                    return
                }
                resetInteractionForNewText(replacing: oldValue)
                if let prebuilt = pendingPrebuiltLayout {
                    TextLabel.Layout.cloningSource = prebuilt
                    let layout = makeTextLayout(attributedText)
                    TextLabel.Layout.cloningSource = nil
                    if !layout.hasReusableTypesetting {
                        layout.adoptTypesetting(from: prebuilt)
                    }
                    textLayout = layout
                    return
                }
                if let prepared = pendingPreparedLayout {
                    TextLabel.Layout.preparedSource = prepared
                    let layout = makeTextLayout(attributedText)
                    TextLabel.Layout.preparedSource = nil
                    if !layout.hasReusableTypesetting {
                        layout.adoptPreparedLayout(prepared)
                    }
                    textLayout = layout
                    return
                }
                let layout = makeTextLayout(attributedText)
                layout.reuseTypesetting(from: textLayout)
                textLayout = layout
            }
        }

        /// Sets the text using immutable typesetting caches from a pre-built `TextLabel.Layout`.
        open func setTextLayout(_ layout: TextLabel.Layout) {
            pendingPrebuiltLayout = layout
            defer { pendingPrebuiltLayout = nil }
            attributedText = layout.attributedString
        }

        /// Sets the text from a `TextLabel.PreparedLayout` computed ahead of time (e.g. off the main thread).
        open func setPreparedLayout(_ prepared: TextLabel.PreparedLayout) {
            pendingPreparedLayout = prepared
            defer { pendingPreparedLayout = nil }
            attributedText = prepared.attributedString
        }

        /// Builds a fresh `TextLabel.Layout` for each new `attributedText`.
        open func makeTextLayout(_ attributedText: NSAttributedString) -> TextLabel.Layout {
            TextLabel.Layout(attributedString: attributedText)
        }

        /// The preferred wrapping width for `intrinsicContentSize`; zero wraps at the last layout width.
        open var preferredMaxLayoutWidth: CGFloat = 0 {
            didSet {
                guard preferredMaxLayoutWidth != oldValue else { return }
                invalidateTextLayout()
            }
        }

        /// Moving the label preserves the text layout; resizing invalidates it.
        override open var frame: CGRect {
            get { super.frame }
            set {
                let oldFrame = super.frame
                guard newValue != oldFrame else { return }
                super.frame = newValue
                guard newValue.size != oldFrame.size else { return }
                invalidateTextLayout(invalidatesIntrinsicSize: newValue.width != oldFrame.width)
            }
        }

        /// Whether text selection is enabled; turning it off clears any selection held here.
        open var isSelectable: Bool = false {
            didSet {
                if !isSelectable {
                    clearSelectionHeldHere()
                }
                #if canImport(UIKit) && !os(tvOS)
                    removeInputProxyIfNotSelectable()
                #endif
            }
        }

        /// The background color for selected text; `nil` uses the system selection color.
        open var selectionBackgroundColor: PlatformColor? {
            didSet {
                #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS) && !os(visionOS)
                    if #available(iOS 17.0, *), let selectionGroup {
                        for member in selectionGroup.labels {
                            member.updateSelectionLayer(presentsMenu: false)
                        }
                        return
                    }
                #endif
                updateSelectionLayer()
            }
        }

        /// The CoreText layout backing `attributedText`.
        public internal(set) var textLayout: TextLabel.Layout = .init(attributedString: .init()) {
            didSet {
                textLayout.lineRenderer = lineRenderer
                invalidateTextLayout()
            }
        }

        /// Optional custom line renderer; `nil` draws lines with `CTLineDraw`.
        open var lineRenderer: TextLabel.LineRenderer? {
            didSet {
                guard lineRenderer !== oldValue else { return }
                textLayout.lineRenderer = lineRenderer
                setNeedsTextDisplay()
            }
        }

        /// The selected range of `attributedText`, or `nil` when nothing is selected.
        open var selectionRange: NSRange? {
            get { _selectionRange }
            set { setSelectionRange(newValue, presentsMenu: true) }
        }

        var attachmentViews: Set<PlatformView> = []
        var highlightRegions: [TextLabel.HighlightRegion] {
            textLayout.highlightRegions
        }

        nonisolated(unsafe) var pendingHighlightRemovalLayers: [CALayer] = []
        var activeHighlightRegion: TextLabel.HighlightRegion?
        var lastContainerSize: CGSize = .zero
        var highlightRegionsGeneration: Int?
        private var _selectionRange: NSRange?
        var selectedLinkForMenuAction: URL?
        nonisolated(unsafe) var selectionLayer: CAShapeLayer?
        var interactionState = InteractionState()
        var flags = Flags()
        private var pendingPrebuiltLayout: TextLabel.Layout?
        private var pendingPreparedLayout: TextLabel.PreparedLayout?

        #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)
            var selectionHandleStart: SelectionHandle = .init(kind: .start)
            var selectionHandleEnd: SelectionHandle = .init(kind: .end)
            nonisolated(unsafe) var selectionHandleGrabGesture: SelectionHandleGrabGesture?
            nonisolated(unsafe) var selectionDismissGesture: SelectionDismissGesture?
            #if !os(visionOS)
                var selectionLoupe: SelectionLoupe?
                var systemSelectionDisplayStorage: AnyObject?
            #endif
            var isEditMenuVisible = false
            var editMenuDismissalTime: TimeInterval = 0
            var editMenuTargetRect: CGRect = .zero
        #endif

        #if canImport(UIKit)
            /// Configuration for tiled drawing of tall labels; see `tiledDrawing`.
            public struct TiledDrawing: Equatable, Sendable {
                /// Height in points above which the label draws in tiles instead of one backing store.
                public var threshold: CGFloat
                /// Extra distance above and below the visible area to keep drawn (`nil` = max(tileHeight, windowHeight/2)).
                public var reach: CGFloat?

                public init(threshold: CGFloat = 4096, reach: CGFloat? = nil) {
                    self.threshold = threshold
                    self.reach = reach
                }
            }

            /// Draws labels taller than `threshold` in tiles around the visible region; `nil` keeps one backing store.
            open var tiledDrawing: TiledDrawing? {
                didSet {
                    guard tiledDrawing != oldValue else { return }
                    updateTiledDrawing()
                }
            }

            var tileLayers: [Int: TextLabelTileLayer] = [:]
            var tileIndices: IndexSet?
            var tileScrollObservations: [ScrollObservation] = []
            var tileLookLayer: TextLabelTileLookLayer?

            override open class var layerClass: AnyClass {
                TextLabelBackingLayer.self
            }
        #endif

        #if canImport(UIKit) && !os(tvOS) && !os(watchOS)
            var inputProxyStorage: UIView?
        #endif

        override public init(frame: CGRect) {
            super.init(frame: frame)
            registerNotificationCenterForSelectionDeduplicate()
            #if canImport(UIKit)
                backgroundColor = .clear
                #if !os(tvOS) && !os(watchOS)
                    // On iOS, right-click shows the menu from `touchesEnded` so a context menu interaction never delays handle drags.
                    #if targetEnvironment(macCatalyst)
                        flags.awaitsContextMenuInteraction = true
                    #else
                        installLongPressSelection()
                    #endif
                    installTextPointerInteraction()
                #endif
                #if !os(tvOS)
                    isMultipleTouchEnabled = false
                    isExclusiveTouch = true
                #endif
                #if !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)
                    clipsToBounds = false
                    for handle in [selectionHandleStart, selectionHandleEnd] {
                        handle.isHidden = true
                        addSubview(handle)
                    }
                #endif
                if #available(iOS 17.0, tvOS 17.0, visionOS 1.0, *) {
                    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
                        self.setNeedsTextDisplay()
                    }
                    registerForTraitChanges([UITraitDisplayScale.self]) { (self: Self, _) in
                        guard self.flags.laidOutDisplayScale != self.displayScale else { return }
                        self.invalidateTextLayout(invalidatesIntrinsicSize: true)
                    }
                }
            #elseif canImport(AppKit)
                wantsLayer = true
                layer?.backgroundColor = NSColor.clear.cgColor
            #endif
        }

        public convenience init(frame: CGRect = .zero, attributedText: NSAttributedString) {
            self.init(frame: frame)
            let initialLayout = textLayout
            self.attributedText = attributedText
            if textLayout === initialLayout {
                textLayout = makeTextLayout(self.attributedText)
            }
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError()
        }

        deinit {
            let shouldCancelPerform = interactionState.hasPendingContinuousStateReset
            selectionLayer?.removeFromSuperlayer()
            pendingHighlightRemovalLayers.forEach { $0.removeFromSuperlayer() }
            (activeHighlightRegion?.associatedObject as? CALayer)?.removeFromSuperlayer()
            NotificationCenter.default.removeObserver(self)
            if shouldCancelPerform {
                NSObject.cancelPreviousPerformRequests(withTarget: self)
            }
            #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)
                selectionHandleGrabGesture?.detachWhenLabelDeallocates()
                selectionDismissGesture?.detachWhenLabelDeallocates()
            #endif
        }

        #if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)
            /// Detaches selection chrome while hidden so handles stop intercepting touches.
            override open var isHidden: Bool {
                didSet {
                    #if !os(visionOS)
                        if isHidden {
                            endSelectionLoupe()
                            if #available(iOS 17.0, *) {
                                systemSelectionDisplay?.detach()
                            }
                        } else {
                            updateSelectionLayer(presentsMenu: false)
                        }
                    #endif
                    updateSelectionWindowGestures()
                }
            }

            /// Detaches selection gestures before leaving the current window.
            override open func willMove(toWindow newWindow: UIWindow?) {
                super.willMove(toWindow: newWindow)
                guard newWindow !== window else { return }
                #if !os(visionOS)
                    endSelectionLoupe()
                #endif
                selectionHandleGrabGesture?.detach()
                selectionDismissGesture?.detach()
            }
        #endif

        #if canImport(UIKit)
            /// Clears selection held here, updates tiling, and re-lays out only when display scale changes.
            override open func didMoveToWindow() {
                super.didMoveToWindow()
                clearSelectionHeldHere()
                updateTiledDrawing()
                guard window != nil, flags.laidOutDisplayScale != displayScale else { return }
                invalidateTextLayout()
            }
        #elseif canImport(AppKit)
            /// Clears selection held here and re-lays out only when display scale changes.
            override open func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                clearSelectionHeldHere()
                guard window != nil, flags.laidOutDisplayScale != displayScale else { return }
                invalidateTextLayout()
            }

            /// Redraws dynamic colors when appearance changes without re-running layout.
            override open func viewDidChangeEffectiveAppearance() {
                super.viewDidChangeEffectiveAppearance()
                setNeedsTextDisplay()
            }

            /// Re-lays out when moving to a display with a different backing scale.
            override open func viewDidChangeBackingProperties() {
                super.viewDidChangeBackingProperties()
                guard window != nil, flags.laidOutDisplayScale != displayScale else { return }
                invalidateTextLayout()
            }

            /// The layer's background color, mirroring `UIView.backgroundColor`.
            open var backgroundColor: NSColor? {
                get { layer?.backgroundColor.flatMap(NSColor.init(cgColor:)) }
                set {
                    wantsLayer = true
                    layer?.backgroundColor = newValue?.cgColor
                }
            }
        #endif

        func setSelectionRange(_ newValue: NSRange?, presentsMenu: Bool) {
            if let selectionGroup {
                selectionGroup.select(newValue, in: self, presentsMenu: presentsMenu)
            } else {
                commitSelectionRange(newValue, presentsMenu: presentsMenu, forceUpdate: false)
            }
        }

        func applyGroupSegment(_ range: NSRange?) {
            commitSelectionRange(range, presentsMenu: false, forceUpdate: true)
        }

        private func commitSelectionRange(_ range: NSRange?, presentsMenu: Bool, forceUpdate: Bool) {
            let sanitized = NSRange.sanitized(range, within: attributedText.length)
            let didChange = sanitized != _selectionRange
            guard didChange || forceUpdate else { return }
            if didChange {
                #if canImport(UIKit) && !os(tvOS)
                    performSelectionChange { _selectionRange = sanitized }
                #else
                    _selectionRange = sanitized
                #endif
            }
            updateSelectionLayer(presentsMenu: presentsMenu)
            guard didChange else { return }
            delegate?.textLabelView(self, didChangeSelection: sanitized)
        }

        func clearSelectionHeldHere() {
            if selectionGroup != nil, selectionRange == nil {
                updateSelectionLayer(presentsMenu: false)
            } else {
                clearSelection()
            }
        }

        private func resetInteractionForNewText(replacing oldText: NSAttributedString) {
            deactivateHighlightRegion()
            if interactionState.hasPendingContinuousStateReset {
                NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(performContinuousStateReset), object: nil)
            }
            performContinuousStateReset()
            if isInteractionInProgress {
                interactionState.isTapCancelled = true
            }
            guard let range = selectionRange else { return }
            let end = NSMaxRange(range)
            func attachments(in text: NSAttributedString) -> [TextLabel.Attachment] {
                var result: [TextLabel.Attachment] = []
                text.enumerateAttribute(.litextAttachment, in: NSRange(location: 0, length: end), options: []) { value, _, _ in
                    if let attachment = value as? TextLabel.Attachment {
                        result.append(attachment)
                    }
                }
                return result
            }
            // Keep selection across streaming appends when text and attachment identities up to selection end are unchanged.
            guard selectionGroup == nil, end <= oldText.length, end <= attributedText.length,
                  (oldText.string as NSString).substring(to: end) == (attributedText.string as NSString).substring(to: end),
                  attachments(in: oldText).elementsEqual(attachments(in: attributedText), by: ===)
            else {
                clearSelection()
                return
            }
        }

        struct InteractionState {
            var initialTouchLocation: CGPoint = .zero
            var clickCount: Int = 1
            var clickCountAtBegin: Int = 1
            var lastClickTime: TimeInterval = 0
            var isFirstMove: Bool = false
            var isForwardingToSuper: Bool = false
            var isTapCancelled: Bool = false
            var isDraggingSelectionHandle: Bool = false
            var isSecondaryClick: Bool = false
            var longPressWordRange: NSRange?
            var wasSelectionMenuVisible: Bool = false
            var hasPendingContinuousStateReset: Bool = false
        }

        struct Flags {
            var layoutIsDirty: Bool = false
            var awaitsContextMenuInteraction: Bool = false
            var laidOutDisplayScale: CGFloat = 0
        }
    }

#endif // !os(watchOS)
