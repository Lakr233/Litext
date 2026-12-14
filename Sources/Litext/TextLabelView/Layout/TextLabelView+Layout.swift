import CoreText
import Foundation
import QuartzCore

#if canImport(UIKit) && !os(watchOS)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

#if !os(watchOS)

    extension TextLabelView {
        /// Discards the cached CoreText layout and re-runs it on the next layout pass.
        public func reloadTextLayout() {
            textLayout.invalidateLayout()
            invalidateTextLayout()
        }

        /// Marks the text layout dirty so the next layout pass lays out and redraws the text.
        public func invalidateTextLayout() {
            invalidateTextLayout(invalidatesIntrinsicSize: true)
        }

        /// The size needed when wrapped at `preferredMaxLayoutWidth` or the last layout width.
        override open var intrinsicContentSize: CGSize {
            textSize(wrappingAt: preferredMaxLayoutWidth.isValidLayoutDimension && preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : lastContainerSize.width)
        }

        /// The laid-out lines in CoreText layout space, top to bottom.
        public var layoutLines: [TextLabel.LayoutLine] {
            textLayout.layoutLines
        }

        /// Returns laid-out glyph runs carrying `key`, with rects in CoreText layout space.
        public func layoutRuns(matching key: NSAttributedString.Key) -> [TextLabel.LayoutRun] {
            textLayout.layoutRuns(matching: key)
        }

        /// Redraws the text without re-running layout.
        public func setNeedsTextDisplay() {
            #if canImport(UIKit)
                setNeedsDisplay()
            #elseif canImport(AppKit)
                needsDisplay = true
            #endif
        }

        /// Converts a rect from CoreText layout space (lower-left origin) to view coordinates.
        public func viewRect(fromLayoutRect rect: CGRect) -> CGRect {
            textLayout.viewRect(fromLayoutRect: rect)
        }

        /// Converts a rect from view coordinates to CoreText layout space.
        public func layoutRect(fromViewRect rect: CGRect) -> CGRect {
            textLayout.layoutRect(fromViewRect: rect)
        }

        /// Converts a point from view coordinates to CoreText layout space.
        public func layoutPoint(fromViewPoint point: CGPoint) -> CGPoint {
            textLayout.layoutPoint(fromViewPoint: point)
        }

        #if canImport(UIKit)
            /// The size needed when wrapped at `size.width`, with unlimited height.
            override open func sizeThatFits(_ size: CGSize) -> CGSize {
                textSize(wrappingAt: size.width)
            }

            /// Lays out text when dirty, updates attachments/selection, and tracks tiles.
            override open func layoutSubviews() {
                super.layoutSubviews()
                performLayout()
                trackTiles()
            }

            #if !os(visionOS)
                /// Follows display scale and appearance changes prior to iOS 17 / tvOS 17.
                override open func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
                    super.traitCollectionDidChange(previousTraitCollection)
                    if #available(iOS 17.0, tvOS 17.0, *) {
                        return
                    }
                    guard let previousTraitCollection else {
                        invalidateTextLayout(invalidatesIntrinsicSize: false)
                        return
                    }
                    if previousTraitCollection.displayScale != traitCollection.displayScale {
                        invalidateTextLayout(invalidatesIntrinsicSize: true)
                    } else if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
                        setNeedsTextDisplay()
                    }
                }
            #endif

            /// Draws the laid-out text into the current graphics context.
            override open func draw(_ rect: CGRect) {
                guard canDrawTextLayout, let context = UIGraphicsGetCurrentContext() else { return }
                UIGraphicsPushContext(context)
                textLayout.draw(in: context, visibleRect: rect)
                UIGraphicsPopContext()
            }
        #elseif canImport(AppKit)
            /// The size needed when wrapped at `size.width`, with unlimited height.
            @objc open func sizeThatFits(_ size: CGSize) -> CGSize {
                textSize(wrappingAt: size.width)
            }

            /// Lays out text when dirty and updates attachment views and selection layers.
            override open func layout() {
                super.layout()
                performLayout()
            }

            /// Invalidates layout on frame resize without requesting display before layout catches up.
            override open func setFrameSize(_ newSize: NSSize) {
                let oldSize = frame.size
                super.setFrameSize(newSize)
                guard oldSize != newSize else { return }
                invalidateTextLayout(invalidatesIntrinsicSize: oldSize.width != newSize.width)
            }

            /// Invalidates layout when the bounds size changes.
            override open func setBoundsSize(_ newSize: NSSize) {
                let oldSize = bounds.size
                super.setBoundsSize(newSize)
                guard oldSize != newSize else { return }
                invalidateTextLayout(invalidatesIntrinsicSize: oldSize.width != newSize.width)
            }

            /// Invalidates layout once live resizing finishes.
            override open func viewDidEndLiveResize() {
                super.viewDidEndLiveResize()
                invalidateTextLayout()
            }

            /// Draws the laid-out text into the current graphics context.
            override open func draw(_ dirtyRect: NSRect) {
                super.draw(dirtyRect)
                guard canDrawTextLayout, let context = NSGraphicsContext.current?.cgContext else { return }
                textLayout.draw(in: context, visibleRect: dirtyRect)
            }

            /// Always `true` so view coordinates share UIKit's top-left origin.
            override public var isFlipped: Bool {
                true
            }
        #endif

        var canDrawTextLayout: Bool {
            bounds.size.isValidLayoutSize && textLayout.containerSize == bounds.size
        }

        func invalidateTextLayout(invalidatesIntrinsicSize: Bool) {
            if selectionRange != NSRange.sanitized(selectionRange, within: attributedText.length) {
                clearSelection()
            }
            flags.layoutIsDirty = true
            #if canImport(UIKit)
                setNeedsLayout()
            #elseif canImport(AppKit)
                needsLayout = true
            #endif
            guard invalidatesIntrinsicSize else { return }
            invalidateIntrinsicContentSize()
        }

        func convertRectFromTextLayout(_ rect: CGRect, insetForInteraction useInset: Bool) -> CGRect {
            let result = textLayout.viewRect(fromLayoutRect: rect)
            return useInset ? result.insetBy(dx: -4, dy: -4) : result
        }

        func convertPointForTextLayout(_ point: CGPoint) -> CGPoint {
            textLayout.layoutPoint(fromViewPoint: point)
        }

        var displayScale: CGFloat {
            #if os(visionOS)
                let scale = traitCollection.displayScale
            #elseif canImport(UIKit)
                let scale = window?.screen.scale ?? traitCollection.displayScale
            #elseif canImport(AppKit)
                let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
            #endif
            return scale > 0 ? scale : 1
        }

        func pixelCeil(_ value: CGFloat) -> CGFloat {
            let scale = displayScale
            return ceil(value * scale) / scale
        }

        func pixelAlign(_ rect: CGRect) -> CGRect {
            let scale = displayScale
            return CGRect(origin: CGPoint(x: (rect.origin.x * scale).rounded() / scale, y: (rect.origin.y * scale).rounded() / scale), size: rect.size)
        }

        var backingLayer: CALayer? {
            #if canImport(AppKit) && !canImport(UIKit)
                wantsLayer = true
            #endif
            return layer
        }

        func cgPath(from path: PlatformBezierPath) -> CGPath {
            #if canImport(UIKit)
                return path.cgPath
            #elseif canImport(AppKit)
                return path.quartzPath
            #endif
        }

        private func textSize(wrappingAt width: CGFloat) -> CGSize {
            let wrappingWidth = width.isValidLayoutDimension && width > 0 ? width : .greatestFiniteMagnitude
            let suggested = textLayout.sizeThatFits(CGSize(width: wrappingWidth, height: .greatestFiniteMagnitude))
            // Round up to the pixel grid without exceeding the wrapping width when the text fit.
            let ceiledWidth = pixelCeil(suggested.width)
            let finalWidth = suggested.width <= wrappingWidth ? min(ceiledWidth, wrappingWidth) : ceiledWidth
            return CGSize(width: finalWidth, height: pixelCeil(suggested.height))
        }

        private func performLayout() {
            let containerSize = bounds.size
            guard flags.layoutIsDirty || lastContainerSize != containerSize else { return }
            if lastContainerSize.width != containerSize.width {
                invalidateIntrinsicContentSize()
            }
            lastContainerSize = containerSize
            textLayout.containerSize = containerSize
            if highlightRegionsGeneration != textLayout.generation {
                textLayout.updateHighlightRegions()
                highlightRegionsGeneration = textLayout.generation
            }
            updateAttachmentViews()
            flags.layoutIsDirty = false
            flags.laidOutDisplayScale = displayScale
            updateSelectionLayer(presentsMenu: false)
            #if canImport(UIKit)
                updateTiledDrawing()
            #endif
            setNeedsTextDisplay()
        }
    }

#endif // !os(watchOS)
