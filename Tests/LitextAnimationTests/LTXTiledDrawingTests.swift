//
//  Created by Litext Team.
//  Copyright (c) 2026 Litext Team. All rights reserved.
//
//  An animatable label narrows drawing to the context's clip; each tile clips to its own
//  bounds, so the label must reach past the clip by as much as a tile draws past its edges.
//

#if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)

    import CoreText
    @testable import Litext
    @testable import LitextAnimation
    import Testing
    import UIKit

    @MainActor
    @Suite("Tiled drawing of an animatable label", .serialized)
    struct LTXTiledDrawingTests {
        private final class OverflowingRenderer: TextLabel.LineRenderer {
            override func drawBackground(of line: CTLine, at index: Int, in context: CGContext, layout _: TextLabel.Layout) {
                guard index.isMultiple(of: 2) else { return }
                let origin = context.textPosition, width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                context.setFillColor(UIColor.systemTeal.withAlphaComponent(0.35).cgColor)
                context.fill(CGRect(x: origin.x, y: origin.y - 40, width: width / 2, height: 90))
            }
        }

        private static let width: CGFloat = 260
        private static var windows: [UIWindow] = []

        private static func string(paragraphs: Int) -> NSAttributedString {
            (0 ..< paragraphs).reduce(into: NSMutableAttributedString()) { result, index in
                let font: UIFont = index.isMultiple(of: 3) ? .boldSystemFont(ofSize: 19) : .systemFont(ofSize: 15)
                let line = "Paragraph \(index) of a long reply, with gÿpq descenders and 中文, wrapping onto another line. \n"
                result.append(NSAttributedString(string: line, attributes: [.font: font, .foregroundColor: UIColor.label]))
            }
        }

        private static func apply(_ text: NSAttributedString, to label: LTXAnimatableLabel) {
            label.attributedText = text
            let height = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            label.frame = CGRect(x: 0, y: 0, width: width, height: height)
            label.window?.frame = label.frame; label.window?.layoutIfNeeded(); label.layoutIfNeeded()
        }

        private static func tiledLabel(_ text: NSAttributedString, tiled: Bool) -> LTXAnimatableLabel {
            let label = makeLabel(nil, animator: LTXFadeInAnimator(), size: .zero)
            label.lineRenderer = OverflowingRenderer(); label.tiledDrawing = tiled ? .init(threshold: 300) : nil
            apply(text, to: label)
            let window = UIWindow(frame: label.frame)
            window.isHidden = false; windows.append(window); window.addSubview(label)
            window.layoutIfNeeded(); label.layoutIfNeeded()
            return label
        }

        private static func tiles(of label: TextLabelView) -> [TextLabelTileLayer] {
            (label.layer.sublayers ?? []).compactMap { $0 as? TextLabelTileLayer }.sorted { $0.index < $1.index }
        }

        private static func bitmap(size: CGSize, _ draw: (CGContext) -> Void) throws -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2; format.opaque = false
            let image = UIGraphicsImageRenderer(size: size, format: format).image { draw($0.cgContext) }
            return try #require(image.cgImage?.dataProvider?.data as Data?)
        }

        private static func render(_ label: LTXAnimatableLabel, tiled: Bool) throws -> Data {
            if tiled {
                return try bitmap(size: label.bounds.size) { ctx in
                    for tile in tiles(of: label) {
                        tile.contentsScale = 2; tile.setNeedsDisplay()
                        ctx.saveGState(); ctx.translateBy(x: tile.frame.minX, y: tile.frame.minY); ctx.clip(to: tile.bounds)
                        tile.render(in: ctx); ctx.restoreGState()
                    }
                }
            }
            label.contentScaleFactor = 2; label.setNeedsDisplay()
            let over = (label.layer.sublayers ?? []).filter { !$0.isHidden }
            over.forEach { $0.isHidden = true }
            defer { over.forEach { $0.isHidden = false } }
            return try bitmap(size: label.bounds.size) { label.layer.render(in: $0) }
        }

        @Test(arguments: [false, true])
        func `tiles match a single backing store at rest and while streaming`(streaming: Bool) throws {
            let text = Self.string(paragraphs: 70)
            let whole = Self.tiledLabel(text, tiled: false), tiled = Self.tiledLabel(text, tiled: true)
            if streaming {
                let more = Self.string(paragraphs: 78)
                [whole, tiled].forEach { Self.apply(more, to: $0) }
                #expect(tiled.isAnimating == whole.isAnimating && tiled.animationRegion == whole.animationRegion)
            } else {
                #expect(tiled.isDrawingInTiles && !whole.isDrawingInTiles && Self.tiles(of: tiled).count > 3)
            }
            #expect(tiled.bounds.size == whole.bounds.size)
            let reference = try Self.render(whole, tiled: false)
            #expect(streaming || reference.contains { $0 != 0 })
            #expect(try Self.render(tiled, tiled: true) == reference)
        }
    }

#endif
