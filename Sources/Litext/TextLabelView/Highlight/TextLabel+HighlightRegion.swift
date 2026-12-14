// swiftlint:disable nesting

import CoreGraphics
import Foundation

#if !os(watchOS)
    import QuartzCore
#endif

public extension TextLabel {
    /// A link or attachment range in a laid-out `TextLabel.Layout`.
    @MainActor
    final class HighlightRegion {
        public enum Kind: Sendable { case link, attachment }

        /// The region's rects in CoreText layout space (lower-left origin).
        public private(set) var rects: [CGRect] = []
        public private(set) var attributes: [NSAttributedString.Key: Any]
        public private(set) var stringRange: NSRange
        public let kind: Kind
        nonisolated(unsafe) var associatedObject: AnyObject?

        /// The region's `.link` attribute resolved as a `URL`.
        public var linkURL: URL? {
            Self.linkURL(from: attributes[.link])
        }

        init(kind: Kind, attributes: [NSAttributedString.Key: Any], stringRange: NSRange) {
            self.kind = kind
            self.attributes = attributes
            self.stringRange = stringRange
        }

        nonisolated static func linkURL(from value: Any?) -> URL? {
            (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
        }

        func addRect(_ rect: CGRect) {
            rects.append(rect)
        }
    }
}

// swiftlint:enable nesting

#if !os(watchOS)
    extension TextLabelView {
        /// The link or attachment region at `point` in view coordinates, preferring attachments over links.
        public func highlightRegion(at point: CGPoint) -> TextLabel.HighlightRegion? {
            highlightRegions.first { $0.kind == .attachment && isHighlightRegion($0, containsPoint: point) }
                ?? highlightRegions.first { isHighlightRegion($0, containsPoint: point) }
        }

        func highlightRegionForTap(at point: CGPoint) -> TextLabel.HighlightRegion? {
            highlightRegion(at: point)
        }

        func activateLinkRegion(at location: CGPoint) -> Bool {
            guard let hitRegion = linkRegion(at: location) else { return false }
            addActiveHighlightRegion(hitRegion)
            return true
        }

        func linkRegion(at point: CGPoint) -> TextLabel.HighlightRegion? {
            highlightRegions.first { $0.kind == .link && isHighlightRegion($0, containsPoint: point) }
        }

        func isHighlightRegion(_ highlightRegion: TextLabel.HighlightRegion, containsPoint point: CGPoint) -> Bool {
            highlightRegion.rects.contains { convertRectFromTextLayout($0, insetForInteraction: true).contains(point) }
        }

        func addActiveHighlightRegion(_ highlightRegion: TextLabel.HighlightRegion) {
            deactivateHighlightRegion()
            pendingHighlightRemovalLayers.forEach { $0.removeFromSuperlayer() }
            pendingHighlightRemovalLayers.removeAll()
            activeHighlightRegion = highlightRegion

            let highlightPath = CGMutablePath()
            let cornerRadius = max(linkHighlightCornerRadius, 0)
            for rect in highlightRegion.rects {
                let converted = convertRectFromTextLayout(rect, insetForInteraction: true)
                let radius = min(cornerRadius, converted.width / 2, converted.height / 2)
                if radius > 0 {
                    highlightPath.addRoundedRect(in: converted, cornerWidth: radius, cornerHeight: radius)
                } else {
                    highlightPath.addRect(converted)
                }
            }

            let highlightColor = linkHighlightColor
                ?? ((highlightRegion.attributes[.foregroundColor] as? PlatformColor) ?? defaultLinkHighlightFallbackColor)
                .withAlphaComponent(0.1)

            let highlightLayer = CAShapeLayer()
            highlightLayer.path = highlightPath
            highlightLayer.fillColor = highlightColor.cgColor
            backingLayer?.addSublayer(highlightLayer)
            highlightRegion.associatedObject = highlightLayer
        }

        func deactivateHighlightRegion() {
            guard let activeHighlightRegion else { return }
            if let highlightLayer = activeHighlightRegion.associatedObject as? CALayer {
                pendingHighlightRemovalLayers.append(highlightLayer)
                highlightLayer.opacity = 0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak highlightLayer] in
                    guard let highlightLayer else { return }
                    highlightLayer.removeFromSuperlayer()
                    self?.pendingHighlightRemovalLayers.removeAll { $0 === highlightLayer }
                }
            }
            activeHighlightRegion.associatedObject = nil
            self.activeHighlightRegion = nil
        }
    }
#endif // !os(watchOS)
