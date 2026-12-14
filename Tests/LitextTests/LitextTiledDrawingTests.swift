//
//  Created by Litext Team.
//  Copyright (c) 2026 Litext Team. All rights reserved.
//

#if canImport(UIKit) && !targetEnvironment(macCatalyst) && !os(tvOS) && !os(watchOS)

    import CoreText
    @testable import Litext
    import Testing
    import UIKit

    @MainActor
    @Suite("Tiled drawing", .serialized)
    struct LitextTiledDrawingTests {
        private final class OverflowingRenderer: TextLabel.LineRenderer {
            override func drawBackground(of line: CTLine, at index: Int, in context: CGContext, layout _: TextLabel.Layout) {
                guard index.isMultiple(of: 3) else { return }
                let origin = context.textPosition, width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                context.setFillColor(UIColor.systemYellow.withAlphaComponent(0.4).cgColor)
                context.fill(CGRect(x: origin.x, y: origin.y - 30, width: width / 2, height: 70))
            }
        }

        private final class DirectScrollView: UIScrollView {
            override var contentOffset: CGPoint {
                get { super.contentOffset } set { super.contentOffset = newValue }
            }
        }

        private static let width: CGFloat = 240
        private static let tileHeight = TextLabelView.tileHeight

        private static func text(paragraphs: Int, attachment: TextLabel.Attachment? = nil) -> NSAttributedString {
            let result = NSMutableAttributedString()
            let fonts: [UIFont] = [.systemFont(ofSize: 15), .boldSystemFont(ofSize: 22), .monospacedSystemFont(ofSize: 13, weight: .regular), .italicSystemFont(ofSize: 17)]
            let colors: [UIColor] = [.label, .systemBlue, .systemRed, .secondaryLabel]
            for index in 0 ..< paragraphs {
                let style = NSMutableParagraphStyle()
                style.paragraphSpacing = CGFloat(4 + index % 5 * 3); style.lineSpacing = CGFloat(index % 3)
                if index % 4 == 1 {
                    style.headIndent = 18; style.firstLineHeadIndent = 18
                }
                var attrs: [NSAttributedString.Key: Any] = [.font: fonts[index % fonts.count], .foregroundColor: colors[index % colors.count], .paragraphStyle: style]
                if index % 7 == 3 {
                    attrs[.link] = URL(string: "https://example.com/\(index)")!; attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
                if let attachment, index % 9 == 4 {
                    result.append(attachment.attributedString(attributes: attrs))
                }
                result.append(NSAttributedString(string: "Paragraph \(index) 中文混排 with emoji 🎉👩‍👩‍👧 and gÿpq descenders, long enough to wrap onto a second line. \n", attributes: attrs))
            }
            return result
        }

        private static func fittingHeight(_ label: TextLabelView, width: CGFloat = width) -> CGFloat {
            label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        }

        private static func makeLabel(_ text: NSAttributedString, threshold: CGFloat?, reach: CGFloat? = nil, viewport: CGSize = CGSize(width: width, height: 600)) -> (label: TextLabelView, scrollView: UIScrollView, window: UIWindow) {
            let window = UIWindow(frame: CGRect(origin: .zero, size: viewport))
            window.isHidden = false; TestWindows.keepAlive(window)
            let scrollView = UIScrollView(frame: window.bounds); window.addSubview(scrollView)
            let label = TextLabelView(frame: .zero)
            label.lineRenderer = OverflowingRenderer()
            label.tiledDrawing = threshold.map { TextLabelView.TiledDrawing(threshold: $0, reach: reach) }
            label.attributedText = text
            label.frame = CGRect(x: 0, y: 0, width: width, height: fittingHeight(label))
            scrollView.contentSize = label.frame.size; scrollView.addSubview(label)
            window.layoutIfNeeded(); label.layoutIfNeeded()
            return (label, scrollView, window)
        }

        private static func spinRunLoop() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        private static func setDark(_ window: UIWindow, _ label: TextLabelView) {
            window.overrideUserInterfaceStyle = .dark
            if #available(iOS 17.0, *) {
                window.updateTraitsIfNeeded()
            }
            window.layoutIfNeeded(); label.layoutIfNeeded()
        }

        private static func scrollAndExpect(_ sv: UIScrollView, _ label: TextLabelView, to offset: CGFloat, viewport: CGFloat = 600, reach: CGFloat = tileHeight, track: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) {
            sv.contentOffset = CGPoint(x: 0, y: offset)
            if track {
                label.trackTiles()
            }
            expectCoverage(of: label, offset: offset, viewportHeight: viewport, reach: reach, sourceLocation: sourceLocation)
        }

        private static func tiles(of label: TextLabelView) -> [TextLabelTileLayer] {
            (label.layer.sublayers ?? []).compactMap { $0 as? TextLabelTileLayer }.sorted { $0.index < $1.index }
        }

        private static func coveredRows(of label: TextLabelView, sourceLocation: SourceLocation = #_sourceLocation) -> ClosedRange<CGFloat>? {
            let tiles = tiles(of: label)
            guard let first = tiles.first, let last = tiles.last else { return nil }
            #expect(Set(tiles.map(\.index)).count == tiles.count && tiles.count == last.index - first.index + 1, "tiles repeated or gapped", sourceLocation: sourceLocation)
            for tile in tiles {
                let top = CGFloat(tile.index) * tileHeight
                #expect(top < label.bounds.height && tile.frame == CGRect(x: 0, y: top, width: label.bounds.width, height: min(tileHeight, label.bounds.height - top)) && tile.superlayer === label.layer, "tile \(tile.index) geometry", sourceLocation: sourceLocation)
            }
            return first.frame.minY ... last.frame.maxY
        }

        private static func expectCoverage(of label: TextLabelView, offset: CGFloat, viewportHeight: CGFloat, reach: CGFloat, sourceLocation: SourceLocation = #_sourceLocation) {
            let top = max(0, offset - reach), bottom = min(label.bounds.height, offset + viewportHeight + reach)
            let covered = coveredRows(of: label, sourceLocation: sourceLocation)
            guard bottom > top else { #expect(covered == nil, "tiles far from screen at \(offset)", sourceLocation: sourceLocation); return }
            guard let covered else { Issue.record("no tiles at \(offset)", sourceLocation: sourceLocation); return }
            #expect(covered.lowerBound <= top && covered.upperBound >= bottom, "uncovered at \(offset)", sourceLocation: sourceLocation)
            #expect(covered.lowerBound > top - 2 * tileHeight && covered.upperBound < bottom + 2 * tileHeight, "too many tiles at \(offset)", sourceLocation: sourceLocation)
        }

        private struct Bitmap {
            var data: Data, bytesPerRow: Int, scale: CGFloat
            func rows(_ top: CGFloat, _ bottom: CGFloat) -> Data {
                let first = Int((top * scale).rounded(.up)) * bytesPerRow, end = min(data.count, Int((bottom * scale).rounded(.down)) * bytesPerRow)
                return end > first ? data.subdata(in: first ..< end) : Data()
            }
        }

        private static func bitmap(size: CGSize, scale: CGFloat, _ draw: (CGContext) -> Void) throws -> Bitmap {
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = scale; fmt.opaque = false
            let img = UIGraphicsImageRenderer(size: size, format: fmt).image { draw($0.cgContext) }
            let cg = try #require(img.cgImage), data = try #require(cg.dataProvider?.data as Data?)
            return Bitmap(data: data, bytesPerRow: cg.bytesPerRow, scale: scale)
        }

        private static func tiledBitmap(_ label: TextLabelView, scale: CGFloat) throws -> Bitmap {
            try bitmap(size: label.bounds.size, scale: scale) { ctx in
                for tile in tiles(of: label) {
                    tile.contentsScale = scale; tile.setNeedsDisplay()
                    ctx.saveGState(); ctx.translateBy(x: tile.frame.minX, y: tile.frame.minY); ctx.clip(to: tile.bounds)
                    tile.render(in: ctx); ctx.restoreGState()
                }
            }
        }

        private static func renderedBitmap(_ label: TextLabelView, scale: CGFloat) throws -> Bitmap {
            label.contentScaleFactor = scale; label.setNeedsDisplay()
            return try bitmap(size: label.bounds.size, scale: scale) { label.layer.render(in: $0) }
        }

        private static func differingBytes(_ lhs: Data, _ rhs: Data) -> Int {
            lhs.count == rhs.count ? zip(lhs, rhs).count { $0 != $1 } : max(lhs.count, rhs.count)
        }

        private static func expectTilesMatch(_ label: TextLabelView, _ reference: Bitmap, _ context: String = "", sourceLocation: SourceLocation = #_sourceLocation) throws {
            let composed = try tiledBitmap(label, scale: reference.scale)
            #expect(composed.bytesPerRow == reference.bytesPerRow, sourceLocation: sourceLocation)
            for tile in tiles(of: label) {
                let shown = composed.rows(tile.frame.minY, tile.frame.maxY), expected = reference.rows(tile.frame.minY, tile.frame.maxY)
                #expect(!shown.isEmpty && differingBytes(shown, expected) == 0, "tile \(tile.index) differs \(context)", sourceLocation: sourceLocation)
            }
        }

        @Test func `opt-in tiling, toggling, threshold boundaries, and short labels`() throws {
            let (untiled, scrollView, _) = Self.makeLabel(Self.text(paragraphs: 400), threshold: nil)
            #expect(untiled.tiledDrawing == nil && untiled.bounds.height > 12000 && !untiled.isDrawingInTiles && Self.tiles(of: untiled).isEmpty && !TextLabelTileTracker.shared.contains(untiled) && untiled.layer.needsDisplay())
            scrollView.contentOffset = CGPoint(x: 0, y: 8000); untiled.trackTiles(); untiled.tileLookLayer?.setNeedsDisplay(); untiled.setNeedsDisplay(CGRect(x: 0, y: 600, width: 10, height: 10))
            #expect(untiled.tileScrollObservations.isEmpty && untiled.tileLookLayer == nil && Self.tiles(of: untiled).isEmpty && (untiled.layer.sublayers ?? []).allSatisfy { !($0 is TextLabelTileLayer) })

            let (toggle, _, _) = Self.makeLabel(Self.text(paragraphs: 60), threshold: nil), reference = try Self.renderedBitmap(toggle, scale: 2)
            toggle.layer.displayIfNeeded(); #expect(toggle.layer.contents != nil)
            toggle.tiledDrawing = .init(threshold: 300)
            #expect(toggle.isDrawingInTiles && toggle.layer.contents == nil && !Self.tiles(of: toggle).isEmpty && TextLabelTileTracker.shared.contains(toggle))
            try Self.expectTilesMatch(toggle, reference)
            toggle.tiledDrawing = nil
            #expect(try !toggle.isDrawingInTiles && Self.tiles(of: toggle).isEmpty && !TextLabelTileTracker.shared.contains(toggle) && toggle.layer.needsDisplay() && Self.differingBytes(Self.renderedBitmap(toggle, scale: 2).data, reference.data) == 0)

            let (thresh, _, _) = Self.makeLabel(Self.text(paragraphs: 30), threshold: nil), h = thresh.bounds.height
            for (t, expected) in [(h, false), (h - 1, true), (.greatestFiniteMagnitude, false)] as [(CGFloat, Bool)] {
                thresh.tiledDrawing = .init(threshold: t); #expect(thresh.isDrawingInTiles == expected)
            }
            let short = Self.makeLabel(Self.text(paragraphs: 4), threshold: 4096).label
            #expect(TextLabelView.TiledDrawing().threshold == 4096 && TextLabelView.TiledDrawing().reach == nil && !short.isDrawingInTiles && Self.tiles(of: short).isEmpty && !TextLabelTileTracker.shared.contains(short))
        }

        @Test(arguments: [1.0, 2.0, 3.0] as [CGFloat])
        func `tiles show the pixels of one backing store`(scale: CGFloat) throws {
            let text = Self.text(paragraphs: 60), whole = Self.makeLabel(text, threshold: nil)
            let reference = try Self.renderedBitmap(whole.label, scale: scale)
            #expect(!whole.label.isDrawingInTiles && reference.data.contains { $0 != 0 })
            let tiled = Self.makeLabel(text, threshold: 300, viewport: CGSize(width: Self.width, height: whole.label.bounds.height))
            let expectedTiles = Int((tiled.label.bounds.height / Self.tileHeight).rounded(.up))
            #expect(tiled.label.isDrawingInTiles && tiled.label.bounds.size == whole.label.bounds.size && Self.tiles(of: tiled.label).count == expectedTiles && expectedTiles > 3)
            #expect(try Self.differingBytes(Self.tiledBitmap(tiled.label, scale: scale).data, reference.data) == 0)
        }

        @Test func `pixel parity across scrolling, dark mode, text/width changes, and layer snapshots`() throws {
            let text120 = Self.text(paragraphs: 120)
            let ref120 = try Self.renderedBitmap(Self.makeLabel(text120, threshold: nil).label, scale: 2)
            let (scrolled, scrollView, _) = Self.makeLabel(text120, threshold: 300)
            var rng = SeededGenerator(seed: StressMode.environment["LITEXT_FUZZ_SEED"].flatMap(UInt64.init) ?? 11)
            for _ in 0 ..< 12 {
                let offset = CGFloat(Int.random(in: 0 ..< Int(scrolled.bounds.height - 600), using: &rng))
                Self.scrollAndExpect(scrollView, scrolled, to: offset)
                try Self.expectTilesMatch(scrolled, ref120, "at \(offset)")
            }

            let text60 = Self.text(paragraphs: 60), whole = Self.makeLabel(text60, threshold: nil), light = try Self.renderedBitmap(whole.label, scale: 2)
            Self.setDark(whole.window, whole.label); let dark = try Self.renderedBitmap(whole.label, scale: 2)
            #expect(Self.differingBytes(dark.data, light.data) > 0)
            let darkTiled = Self.makeLabel(text60, threshold: 300, viewport: CGSize(width: Self.width, height: whole.label.bounds.height))
            try Self.expectTilesMatch(darkTiled.label, light, "light"); Self.tiles(of: darkTiled.label).forEach { $0.displayIfNeeded() }
            Self.setDark(darkTiled.window, darkTiled.label)
            #expect(Self.tiles(of: darkTiled.label).allSatisfy { $0.needsDisplay() }); try Self.expectTilesMatch(darkTiled.label, dark, "dark")

            let (mut, mutScroll, _) = Self.makeLabel(Self.text(paragraphs: 80), threshold: 300)
            mutScroll.contentOffset = CGPoint(x: 0, y: 900); mut.trackTiles(); Self.tiles(of: mut).forEach { $0.displayIfNeeded() }
            let changed = Self.text(paragraphs: 97); mut.attributedText = changed; mut.frame.size.height = Self.fittingHeight(mut); mut.layoutIfNeeded()
            var refMut = Self.makeLabel(changed, threshold: nil)
            #expect(Self.tiles(of: mut).allSatisfy { $0.needsDisplay() } && refMut.label.bounds.size == mut.bounds.size)
            try Self.expectTilesMatch(mut, Self.renderedBitmap(refMut.label, scale: 2), "text change")
            let wider: CGFloat = 331; mutScroll.frame.size.width = wider; mut.frame.size = CGSize(width: wider, height: Self.fittingHeight(mut, width: wider)); mut.layoutIfNeeded()
            refMut = Self.makeLabel(changed, threshold: nil, viewport: CGSize(width: wider, height: 600)); refMut.label.frame.size = mut.frame.size; refMut.label.layoutIfNeeded()
            #expect(Self.tiles(of: mut).allSatisfy { $0.frame.width == wider }); _ = Self.coveredRows(of: mut)
            try Self.expectTilesMatch(mut, Self.renderedBitmap(refMut.label, scale: 2), "width change")

            let snapTiled = Self.makeLabel(text60, threshold: 300), beforeIDs = Self.tiles(of: snapTiled.label).map(ObjectIdentifier.init)
            #expect(snapTiled.label.isDrawingInTiles && beforeIDs.count < Int(snapTiled.label.bounds.height / Self.tileHeight))
            for _ in 0 ..< 2 {
                #expect(try Self.differingBytes(Self.renderedBitmap(snapTiled.label, scale: 2).data, light.data) == 0 && Self.tiles(of: snapTiled.label).map(ObjectIdentifier.init) == beforeIDs && Self.tiles(of: snapTiled.label).allSatisfy { !$0.isHidden } && snapTiled.label.isDrawingInTiles && snapTiled.label.layer.contents == nil)
            }
            func holderBitmap(threshold: CGFloat?, inWindow: Bool) throws -> (Bitmap, TextLabelView) {
                let (l, sv, _) = Self.makeLabel(text60, threshold: threshold), holder = UIView(frame: l.frame.insetBy(dx: -10, dy: -20)), inner = UIView(frame: holder.bounds)
                holder.addSubview(inner); l.frame.origin = CGPoint(x: 10, y: 20); inner.addSubview(l)
                if inWindow {
                    sv.addSubview(holder)
                }
                holder.layoutIfNeeded(); l.contentScaleFactor = 2; l.setNeedsDisplay()
                return try (Self.bitmap(size: holder.bounds.size, scale: 2) { holder.layer.render(in: $0) }, l)
            }
            let (holderRef, _) = try holderBitmap(threshold: nil, inWindow: true); #expect(holderRef.data.contains { $0 != 0 })
            for inWindow in [true, false] {
                let (rendered, l) = try holderBitmap(threshold: 300, inWindow: inWindow)
                #expect(l.isDrawingInTiles && Self.tiles(of: l).count < 4 && Self.differingBytes(rendered.data, holderRef.data) == 0 && l.layer.contents == nil)
            }
        }

        @Test func `tile coverage, reach, off-screen pre-rendering, clipping, hierarchy moves, and animation`() {
            let text400 = Self.text(paragraphs: 400)
            let (label, sv, _) = Self.makeLabel(text400, threshold: 1024)
            #expect(label.bounds.height > 12000 && Self.tiles(of: label).count <= 5 && TextLabelTileTracker.shared.contains(label))
            Self.expectCoverage(of: label, offset: 0, viewportHeight: 600, reach: Self.tileHeight)

            Self.scrollAndExpect(sv, label, to: 8000); #expect(Self.tiles(of: label).count <= 6)
            let before = Set(Self.tiles(of: label).map(ObjectIdentifier.init))
            sv.contentOffset = CGPoint(x: 0, y: 8040); label.trackTiles()
            #expect(Set(Self.tiles(of: label).map(ObjectIdentifier.init)).isSuperset(of: before))
            Self.scrollAndExpect(sv, label, to: label.bounds.height - 600)
            #expect(Self.coveredRows(of: label)?.upperBound == label.bounds.height)

            for reach: CGFloat in [0, 200, 1500, 4000] {
                let (rl, rsv, _) = Self.makeLabel(text400, threshold: 1024, reach: reach)
                ([0, 3000, 7777, rl.bounds.height - 600] as [CGFloat]).forEach { Self.scrollAndExpect(rsv, rl, to: $0, reach: reach) }
            }
            let tall = Self.makeLabel(text400, threshold: 1024, viewport: CGSize(width: Self.width, height: 1600))
            Self.scrollAndExpect(tall.scrollView, tall.label, to: 5000, viewport: 1600, reach: 800)

            let (near, nearSV, _) = Self.makeLabel(text400, threshold: 1024, reach: 700), bottom = 5000 + near.bounds.height
            near.frame.origin.y = 5000; nearSV.contentSize.height = bottom + 5000
            nearSV.contentOffset = CGPoint(x: 0, y: 3500); near.trackTiles(); #expect(Self.tiles(of: near).isEmpty)
            nearSV.contentOffset = CGPoint(x: 0, y: 4000); near.trackTiles(); #expect(Self.tiles(of: near).first?.index == 0 && Self.tiles(of: near).count <= 2)
            nearSV.contentOffset = CGPoint(x: 0, y: bottom + 400); near.trackTiles(); #expect(Self.coveredRows(of: near)?.upperBound == near.bounds.height && Self.tiles(of: near).count <= 2)
            nearSV.contentOffset = CGPoint(x: 0, y: bottom + 900); near.trackTiles(); #expect(Self.tiles(of: near).isEmpty)

            label.removeFromSuperview(); #expect(label.isDrawingInTiles && Self.tiles(of: label).isEmpty && label.layer.contents == nil && !TextLabelTileTracker.shared.contains(label))
            sv.addSubview(label); #expect(!Self.tiles(of: label).isEmpty && TextLabelTileTracker.shared.contains(label))

            let pre = TextLabelView(frame: .zero); pre.tiledDrawing = .init(threshold: 1024); pre.attributedText = Self.text(paragraphs: 200)
            pre.frame = CGRect(x: 0, y: 0, width: Self.width, height: Self.fittingHeight(pre)); pre.layoutIfNeeded()
            #expect(pre.isDrawingInTiles && Self.tiles(of: pre).isEmpty && !TextLabelTileTracker.shared.contains(pre))
            let win = UIWindow(frame: CGRect(x: 0, y: 0, width: Self.width, height: 600)); win.isHidden = false; TestWindows.keepAlive(win)
            win.addSubview(pre); Self.expectCoverage(of: pre, offset: 0, viewportHeight: 600, reach: Self.tileHeight)

            sv.contentSize.height = label.bounds.height + 5000
            sv.contentOffset = CGPoint(x: 0, y: label.bounds.height + 2000); label.trackTiles(); #expect(Self.tiles(of: label).isEmpty)
            sv.contentOffset = CGPoint(x: 0, y: label.bounds.height - 100); label.trackTiles(); #expect(!Self.tiles(of: label).isEmpty)

            let (side, sideSV, sideWin) = Self.makeLabel(text400, threshold: 1024), holder = UIView(frame: side.frame)
            sideSV.addSubview(holder); holder.addSubview(side); side.trackTiles(); #expect(!Self.tiles(of: side).isEmpty)
            holder.frame.origin.x = Self.width + 40; side.trackTiles(); #expect(Self.tiles(of: side).isEmpty)
            holder.frame.origin.x = 0; side.trackTiles(); #expect(!Self.tiles(of: side).isEmpty)
            holder.isHidden = true; side.trackTiles(); #expect(Self.tiles(of: side).isEmpty)
            holder.isHidden = false; side.trackTiles(); #expect(!Self.tiles(of: side).isEmpty && Self.tiles(of: side).first?.index == 0)

            holder.frame.origin.y = -6000; #expect(Self.tiles(of: side).first?.index == 0)
            side.trackTiles(); Self.expectCoverage(of: side, offset: 6000, viewportHeight: 600, reach: Self.tileHeight)
            Self.tiles(of: side).forEach { $0.displayIfNeeded() }
            for offset in [7000, 300, 11000] as [CGFloat] {
                holder.frame.origin.y = -offset; side.setNeedsLayout(); sideWin.layoutIfNeeded()
                Self.expectCoverage(of: side, offset: offset, viewportHeight: 600, reach: Self.tileHeight)
            }
            holder.frame.origin.y = 0; side.trackTiles()
            func indices() -> Set<Int> {
                Set(Self.tiles(of: side).map(\.index))
            }
            let resting = Int(2000 / Self.tileHeight) + 1
            #expect(indices().contains(0) && !indices().contains(resting))
            UIView.animate(withDuration: 0.3) { holder.frame.origin.y = -2000 }
            side.trackTiles(); #expect(indices().contains(resting) && (holder.layer.presentation() == nil || indices().isSuperset(of: Set(0 ... resting))))
            holder.layer.removeAllAnimations(); side.trackTiles(); #expect(!indices().contains(0) && indices().contains(resting))

            // Clipping pane bounds tiles.
            let (clipped, clipSV, _) = Self.makeLabel(text400, threshold: 1024, reach: 0)
            let pane = UIView(frame: CGRect(x: 0, y: 200, width: Self.width, height: 150)); pane.clipsToBounds = true
            clipSV.addSubview(pane); pane.addSubview(clipped); clipped.frame.origin.y = -3000; clipped.trackTiles()
            Self.expectCoverage(of: clipped, offset: 3000, viewportHeight: 150, reach: 0); #expect(Self.tiles(of: clipped).count <= 2)
            pane.clipsToBounds = false; clipped.trackTiles()
            Self.expectCoverage(of: clipped, offset: 2800, viewportHeight: 600, reach: 0)
        }

        @Test func `threshold transitions, streaming growth, exact tile boundaries, and bounded tile count`() throws {
            let (grow, _, _) = Self.makeLabel(Self.text(paragraphs: 12), threshold: 2000)
            #expect(!grow.isDrawingInTiles)
            grow.attributedText = Self.text(paragraphs: 200); grow.frame.size.height = Self.fittingHeight(grow); grow.layoutIfNeeded()
            #expect(grow.isDrawingInTiles && !Self.tiles(of: grow).isEmpty && grow.layer.contents == nil)
            grow.attributedText = Self.text(paragraphs: 12); grow.frame.size.height = Self.fittingHeight(grow); grow.layoutIfNeeded()
            #expect(!grow.isDrawingInTiles && Self.tiles(of: grow).isEmpty && grow.layer.needsDisplay())

            let (stream, streamSV, _) = Self.makeLabel(Self.text(paragraphs: 100), threshold: 1024)
            for p in stride(from: 104, through: 160, by: 4) {
                stream.attributedText = Self.text(paragraphs: p)
                let h = Self.fittingHeight(stream)
                stream.frame.size.height = h; streamSV.contentSize.height = h; streamSV.contentOffset.y = h - 600; stream.layoutIfNeeded()
                Self.expectCoverage(of: stream, offset: h - 600, viewportHeight: 600, reach: Self.tileHeight)
                #expect(Self.coveredRows(of: stream)?.upperBound == h)
            }
            try Self.expectTilesMatch(stream, Self.renderedBitmap(Self.makeLabel(Self.text(paragraphs: 160), threshold: nil).label, scale: 2), "streaming")

            let text80 = Self.text(paragraphs: 80), fitting = Self.makeLabel(text80, threshold: 300).label.bounds.height
            let n = (fitting / Self.tileHeight).rounded(.down)
            for h in [n * Self.tileHeight, n * Self.tileHeight + 1, n * Self.tileHeight - 1, fitting] {
                let (l, sv, _) = Self.makeLabel(text80, threshold: 300, viewport: CGSize(width: Self.width, height: h))
                l.frame.size.height = h; sv.contentSize.height = h; l.layoutIfNeeded(); l.trackTiles()
                #expect(Self.coveredRows(of: l) == 0 ... h && Self.tiles(of: l).count == Int((h / Self.tileHeight).rounded(.up)))
            }

            var counts: [Int] = []
            for p in [200, 400, 1600] {
                let (l, sv, _) = Self.makeLabel(Self.text(paragraphs: p), threshold: 1024)
                var most = 0, rng = SeededGenerator(seed: 5), limit = Int(l.bounds.height - 600)
                for step in 0 ..< 400 {
                    let offset = step.isMultiple(of: 5) ? CGFloat(Int.random(in: 0 ..< limit, using: &rng)) : min(CGFloat(limit), sv.contentOffset.y + CGFloat(Int.random(in: 0 ..< 300, using: &rng)))
                    sv.contentOffset = CGPoint(x: 0, y: offset); l.trackTiles(); most = max(most, Self.tiles(of: l).count)
                }
                counts.append(most)
            }
            #expect(counts.allSatisfy { $0 <= 7 } && counts.max() == counts.min())
        }

        @Test func `scroll observation, nested scroll views, commit looks, dirty rects, z-order, and deallocation`() throws {
            let text400 = Self.text(paragraphs: 400)
            let (label, sv, _) = Self.makeLabel(text400, threshold: 1024)
            #expect(label.tileScrollObservations.count == 1)
            for item in [9000, 40, 4321, label.bounds.height - 600] as [CGFloat] {
                Self.scrollAndExpect(sv, label, to: item, track: false)
                #expect(label.tileLookLayer?.needsDisplay() == true); label.tileLookLayer?.displayIfNeeded()
            }
            sv.setContentOffset(CGPoint(x: 0, y: 7000), animated: false); Self.expectCoverage(of: label, offset: 7000, viewportHeight: 600, reach: Self.tileHeight)
            sv.bounds.origin.y = 2500; Self.expectCoverage(of: label, offset: 2500, viewportHeight: 600, reach: Self.tileHeight)

            let direct = DirectScrollView(frame: sv.frame); direct.contentSize = sv.contentSize
            sv.superview?.addSubview(direct); direct.addSubview(label); label.trackTiles(); Self.spinRunLoop()
            #expect(label.tileScrollObservations.count == 1 && label.tileScrollObservations.first?.scrollView === direct)
            Self.scrollAndExpect(direct, label, to: 9000, track: false)

            let (nested, outerSV, _) = Self.makeLabel(text400, threshold: 1024)
            let pane = UIScrollView(frame: CGRect(x: 0, y: 0, width: Self.width, height: 600))
            pane.contentSize = nested.bounds.size; outerSV.addSubview(pane); pane.addSubview(nested)
            outerSV.contentSize = CGSize(width: Self.width, height: 3000); nested.trackTiles(); Self.spinRunLoop()
            #expect(nested.tileScrollObservations.count == 2)
            Self.scrollAndExpect(pane, nested, to: 5000, track: false)
            outerSV.contentOffset = CGPoint(x: 0, y: 300); Self.expectCoverage(of: nested, offset: 5300, viewportHeight: 300, reach: Self.tileHeight)
            nested.removeFromSuperview(); #expect(nested.tileScrollObservations.isEmpty && nested.tileLookLayer == nil)

            let (commit, commitSV, _) = Self.makeLabel(text400, threshold: 1024)
            let holder = UIView(frame: commit.frame); commitSV.addSubview(holder); holder.addSubview(commit); commit.trackTiles()
            let initialTiles = Self.tiles(of: commit); initialTiles.forEach { $0.displayIfNeeded() }
            let initialContents = initialTiles.map { $0.contents as AnyObject }
            for _ in 0 ..< 3 {
                commit.tileLookLayer?.setNeedsDisplay()
                #expect(commit.tileLookLayer?.needsDisplay() == true && initialTiles.allSatisfy { !$0.needsDisplay() })
                commit.tileLookLayer?.displayIfNeeded(); #expect(commit.tileLookLayer?.needsDisplay() == false); commit.trackTiles()
            }
            Self.spinRunLoop()
            let idleAfter = Self.tiles(of: commit)
            #expect(idleAfter.map(ObjectIdentifier.init) == initialTiles.map(ObjectIdentifier.init) && idleAfter.allSatisfy { !$0.needsDisplay() } && zip(idleAfter, initialContents).allSatisfy { $0.contents as AnyObject === $1 } && commit.tileLookLayer?.needsDisplay() == false)

            holder.frame.origin.y = -9000; #expect(Self.tiles(of: commit).first?.index == 0)
            commit.tileLookLayer?.setNeedsDisplay(); #expect(commit.tileLookLayer?.needsDisplay() == true)
            commit.tileLookLayer?.displayIfNeeded(); #expect(commit.tileLookLayer?.needsDisplay() == false)
            Self.expectCoverage(of: commit, offset: 9000, viewportHeight: 600, reach: Self.tileHeight)
            #expect(Self.tiles(of: commit).allSatisfy { !$0.needsDisplay() && $0.contents != nil } && commit.layer.contents == nil)

            holder.frame.origin.y = -1000; Self.spinRunLoop()
            Self.expectCoverage(of: commit, offset: 1000, viewportHeight: 600, reach: Self.tileHeight)

            // Dirty rects.
            let (dirty, _, _) = Self.makeLabel(text400, threshold: 1024)
            let dTiles = Self.tiles(of: dirty); #expect(dTiles.count >= 3)
            dTiles.forEach { $0.displayIfNeeded(); #expect(!$0.needsDisplay()) }
            dirty.setNeedsDisplay(CGRect(x: 0, y: Self.tileHeight + 10, width: 50, height: 20))
            #expect(dTiles.map { $0.needsDisplay() } == dTiles.map { $0.index == 1 })
            dTiles[1].displayIfNeeded(); dirty.setNeedsDisplay(CGRect(x: 0, y: Self.tileHeight - 5, width: 50, height: 10))
            #expect(dTiles.map { $0.needsDisplay() } == dTiles.map { $0.index <= 1 })
            dTiles.forEach { $0.displayIfNeeded() }; dirty.setNeedsDisplay()
            #expect(dTiles.allSatisfy { $0.needsDisplay() } && dirty.layer.contents == nil)

            let attView = UIView(), att = TextLabel.Attachment(size: CGSize(width: 40, height: 24), view: attView)
            let (layered, _, _) = Self.makeLabel(Self.text(paragraphs: 60, attachment: att), threshold: 300)
            layered.isSelectable = true; layered.selectionRange = NSRange(location: 0, length: 600); layered.layoutIfNeeded()
            let sublayers = layered.layer.sublayers ?? []
            func depth(_ layer: CALayer) throws -> (CGFloat, Int) {
                try (layer.zPosition, #require(sublayers.firstIndex { $0 === layer }))
            }
            let lTiles = Self.tiles(of: layered), others = sublayers.filter { !($0 is TextLabelTileLayer) }
            #expect(layered.isDrawingInTiles && attView.superview === layered && !lTiles.isEmpty && others.contains { $0 === attView.layer } && layered.layer.contents == nil)
            let otherDepths = try others.map(depth), tileDepths = try lTiles.map(depth)
            #expect(otherDepths.allSatisfy { o in tileDepths.allSatisfy { $0 < o } })

            // Deallocation.
            weak var gone: TextLabelView?
            for detachScrollView in [false, true] {
                autoreleasepool {
                    let (l, s, _) = Self.makeLabel(Self.text(paragraphs: 200), threshold: 1024)
                    #expect(TextLabelTileTracker.shared.contains(l)); gone = l
                    if detachScrollView {
                        s.removeFromSuperview()
                    }
                    l.removeFromSuperview(); #expect(!TextLabelTileTracker.shared.contains(l))
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.05)); #expect(gone == nil)
            }
        }

        @Test func `tiles stay right through any sequence of changes`() throws {
            let seeds = StressMode.environment["LITEXT_FUZZ_SEED"].flatMap(UInt64.init).map { [$0] } ?? Array(1 ... 4)
            let steps = StressMode.environment["LITEXT_FUZZ_ITERATIONS"].flatMap(Int.init).map { $0 * 60 } ?? 60
            for seed in seeds {
                var rng = SeededGenerator(seed: seed &* 2_654_435_761)
                var paragraphs = 40 + Int.random(in: 0 ..< 80, using: &rng), width: CGFloat = Self.width, reach: CGFloat?
                let viewportHeight: CGFloat = 600
                let (label, scrollView, window) = Self.makeLabel(Self.text(paragraphs: paragraphs), threshold: 700)
                for step in 0 ..< steps {
                    switch Int.random(in: 0 ..< 10, using: &rng) {
                    case 0, 1, 2: scrollView.contentOffset.y = CGFloat(Int.random(in: 0 ..< Int(label.bounds.height) + 900, using: &rng))
                    case 3: scrollView.contentOffset.y = max(0, scrollView.contentOffset.y + CGFloat(Int.random(in: 0 ..< 700, using: &rng)) - 350)
                    case 4: paragraphs = max(4, paragraphs + Int.random(in: 0 ..< 40, using: &rng) - 15); label.attributedText = Self.text(paragraphs: paragraphs)
                    case 5: width = try #require([180, 240, 331, 402.5].randomElement(using: &rng))
                    case 6: reach = try #require([nil, 0, 300, 2000].randomElement(using: &rng)); label.tiledDrawing = label.tiledDrawing.map { .init(threshold: $0.threshold, reach: reach) }
                    case 7: label.tiledDrawing = label.tiledDrawing == nil ? .init(threshold: 700, reach: reach) : nil
                    case 8: label.superview == nil ? scrollView.addSubview(label) : label.removeFromSuperview()
                    default: scrollView.isHidden.toggle()
                    }
                    let h = Self.fittingHeight(label, width: width)
                    label.frame.size = CGSize(width: width, height: h); scrollView.frame.size.width = width
                    scrollView.contentSize = CGSize(width: width, height: h + 1500)
                    scrollView.contentOffset.y = min(scrollView.contentOffset.y, h + 900)
                    window.layoutIfNeeded(); label.layoutIfNeeded(); label.trackTiles()

                    let context = "seed \(seed) step \(step)", isTiled = label.tiledDrawing != nil && label.bounds.height > 700
                    #expect(label.isDrawingInTiles == isTiled && TextLabelTileTracker.shared.contains(label) == (isTiled && label.window != nil), "\(context)")
                    guard isTiled, label.window != nil, !scrollView.isHidden else { #expect(Self.tiles(of: label).isEmpty, "\(context)"); continue }
                    Self.expectCoverage(of: label, offset: scrollView.contentOffset.y, viewportHeight: viewportHeight, reach: reach ?? Self.tileHeight)
                    #expect(label.layer.contents == nil, "\(context)")
                    if step.isMultiple(of: 10) {
                        let whole = Self.makeLabel(Self.text(paragraphs: paragraphs), threshold: nil, viewport: CGSize(width: width, height: viewportHeight))
                        whole.label.frame.size = label.frame.size; whole.label.layoutIfNeeded()
                        try Self.expectTilesMatch(label, Self.renderedBitmap(whole.label, scale: 2), context)
                    }
                }
            }
        }
    }

#endif
