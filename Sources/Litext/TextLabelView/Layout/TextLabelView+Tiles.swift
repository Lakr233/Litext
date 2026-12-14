#if canImport(UIKit) && !os(watchOS)

    import QuartzCore
    import UIKit

    /// Backing layer that suppresses its own bitmap while the label draws in tiles.
    final class TextLabelBackingLayer: CALayer {
        nonisolated(unsafe) var isTiled = false

        private var tiles: [TextLabelTileLayer] {
            sublayers?.compactMap { $0 as? TextLabelTileLayer } ?? []
        }

        override func display() {
            guard !isTiled else { return }
            super.display()
        }

        override func setNeedsDisplay() {
            guard isTiled else {
                super.setNeedsDisplay()
                return
            }
            tiles.forEach { $0.setNeedsDisplay() }
        }

        override func setNeedsDisplay(_ rect: CGRect) {
            guard isTiled else {
                super.setNeedsDisplay(rect)
                return
            }
            guard !rect.isInfinite, !rect.isNull else {
                setNeedsDisplay()
                return
            }
            for tile in tiles {
                let dirty = rect.intersection(tile.frame)
                guard !dirty.isNull, !dirty.isEmpty else { continue }
                tile.setNeedsDisplay(dirty.offsetBy(dx: -tile.frame.minX, dy: -tile.frame.minY))
            }
        }

        override func render(in context: CGContext) {
            guard isTiled else {
                super.render(in: context)
                return
            }
            let tiles = tiles
            let wasHidden = tiles.map(\.isHidden)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tiles.forEach { $0.isHidden = true }
            isTiled = false
            super.setNeedsDisplay()
            super.render(in: context)
            contents = nil
            isTiled = true
            zip(tiles, wasHidden).forEach { $0.isHidden = $1 }
            CATransaction.commit()
        }
    }

    class TextLabelOwnedTileLayer: CALayer {
        nonisolated(unsafe) weak var label: TextLabelView?

        override init() {
            super.init()
        }

        override init(layer: Any) {
            super.init(layer: layer)
            label = (layer as? TextLabelOwnedTileLayer)?.label
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        override func action(forKey _: String) -> (any CAAction)? {
            nil
        }
    }

    /// One horizontal strip of a tiled label, rendered through the label's `draw(_:)`.
    final class TextLabelTileLayer: TextLabelOwnedTileLayer {
        nonisolated(unsafe) var index = 0

        override init() {
            super.init()
        }

        override init(layer: Any) {
            super.init(layer: layer)
            if let other = layer as? TextLabelTileLayer {
                index = other.index
            }
        }

        override func display() {
            guard superlayer != nil else { return }
            super.display()
        }

        override func draw(in context: CGContext) {
            nonisolated(unsafe) let context = context
            nonisolated(unsafe) let tile = self
            MainActor.assumeIsolated { tile.label?.drawTile(tile, in: context) }
        }
    }

    /// Invisible 1×1 layer displayed during a CA commit so the label refreshes tiles post-layout.
    final class TextLabelTileLookLayer: TextLabelOwnedTileLayer {
        override func draw(in _: CGContext) {
            nonisolated(unsafe) let look = self
            MainActor.assumeIsolated { look.label?.displayTiles() }
        }
    }

    extension TextLabelView {
        static let tileHeight: CGFloat = 512
        static let tileDrawingMargin: CGFloat = 96
        private static let tileGapFilled = 8

        var isDrawingInTiles: Bool {
            (layer as? TextLabelBackingLayer)?.isTiled ?? false
        }

        func updateTiledDrawing() {
            guard let backing = layer as? TextLabelBackingLayer else { return }
            let shouldTile = tiledDrawing.map { bounds.height.isFinite && bounds.height > $0.threshold } ?? false
            if !shouldTile, !backing.isTiled, tileLookLayer == nil, tileScrollObservations.isEmpty, tileLayers.isEmpty {
                return
            }
            if shouldTile != backing.isTiled {
                backing.isTiled = shouldTile
                if shouldTile {
                    backing.contents = nil
                } else {
                    removeTiles()
                    backing.setNeedsDisplay()
                }
            }
            guard shouldTile, window != nil else {
                TextLabelTileTracker.shared.remove(self)
                tileScrollObservations.removeAll()
                tileLookLayer?.removeFromSuperlayer()
                tileLookLayer = nil
                if shouldTile {
                    removeTiles()
                }
                return
            }
            TextLabelTileTracker.shared.add(self)
            observeScrollAncestors()
            if tileLookLayer == nil {
                let look = TextLabelTileLookLayer()
                look.label = self
                look.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
                layer.addSublayer(look)
                tileLookLayer = look
            }
            layoutTiles()
            updateTiles()
        }

        private func tileFrame(at index: Int) -> CGRect {
            let top = CGFloat(index) * Self.tileHeight
            return CGRect(x: 0, y: top, width: bounds.width, height: max(0, min(Self.tileHeight, bounds.height - top)))
        }

        private func layoutTiles() {
            let scale = displayScale
            for (index, tile) in tileLayers {
                let frame = tileFrame(at: index)
                guard frame.height > 0, frame.width > 0 else {
                    tile.removeFromSuperlayer()
                    tileLayers[index] = nil
                    tileIndices = nil
                    continue
                }
                if tile.contentsScale != scale || tile.frame != frame {
                    tile.contentsScale = scale
                    tile.frame = frame
                    tile.setNeedsDisplay()
                }
            }
        }

        func updateTiles() {
            guard isDrawingInTiles else { return }
            let region = tiledRegion()
            var wanted = tileIndices(in: region.settled)
            if let shown = region.shown {
                let moving = tileIndices(in: shown)
                for case let (lo?, hi?) in [(wanted.last, moving.first), (moving.last, wanted.first)]
                    where hi > lo && hi - lo <= Self.tileGapFilled
                {
                    wanted.insert(integersIn: lo ... hi)
                }
                wanted.formUnion(moving)
            }
            guard !wanted.isEmpty else {
                removeTiles()
                return
            }
            guard wanted != tileIndices else { return }
            tileIndices = wanted

            // Keep 1-tile hysteresis at boundaries to avoid thrashing on edge wobble.
            for (index, tile) in tileLayers
                where !wanted.contains(index) && !wanted.contains(index - 1) && !wanted.contains(index + 1)
            {
                tile.removeFromSuperlayer()
                tileLayers[index] = nil
            }
            for index in wanted where tileLayers[index] == nil {
                let frame = tileFrame(at: index)
                guard frame.height > 0, frame.width > 0 else { continue }
                let tile = TextLabelTileLayer()
                tile.label = self
                tile.index = index
                tile.isOpaque = false
                tile.contentsScale = displayScale
                tile.zPosition = -2
                tile.frame = frame
                layer.insertSublayer(tile, at: 0)
                tile.setNeedsDisplay()
                tileLayers[index] = tile
            }
        }

        private func tileIndices(in rect: CGRect) -> IndexSet {
            guard !rect.isNull, rect.height > 0, rect.width > 0 else { return IndexSet() }
            let h = Self.tileHeight
            let last = max(0, Int((bounds.height / h).rounded(.up)) - 1)
            let first = min(last, max(0, Int((rect.minY / h).rounded(.down))))
            let end = min(last, max(first, Int((rect.maxY / h).rounded(.up)) - 1))
            return IndexSet(integersIn: first ... end)
        }

        private func removeTiles() {
            tileIndices = nil
            tileLayers.values.forEach { $0.removeFromSuperlayer() }
            tileLayers.removeAll()
        }

        func tiledRegion() -> (settled: CGRect, shown: CGRect?) {
            guard let window else { return (.null, nil) }
            let reach = (tiledDrawing?.reach).flatMap { $0.isFinite ? max(0, $0) : nil }
                ?? max(Self.tileHeight, window.bounds.height / 2)
            var isAnimating = false
            let settled = tiledRegion(in: window, reach: reach, presented: false, isAnimating: &isAnimating)
            guard isAnimating else { return (settled, nil) }
            return (settled, tiledRegion(in: window, reach: reach, presented: true, isAnimating: &isAnimating))
        }

        private func tiledRegion(in window: UIWindow, reach: CGFloat, presented: Bool, isAnimating: inout Bool) -> CGRect {
            func shown(_ layer: CALayer) -> CALayer {
                presented ? layer.presentation() ?? layer : layer
            }
            let root = window.layer
            var current = layer
            var rect = bounds
            while current !== root {
                guard let parent = current.superlayer, !current.isHidden else { return .null }
                if current.animationKeys()?.isEmpty == false {
                    isAnimating = true
                }
                rect = shown(current).convert(rect, to: shown(parent))
                if parent.masksToBounds || parent === root {
                    rect = rect.intersection(shown(parent).bounds.insetBy(dx: 0, dy: -reach))
                    guard !rect.isNull, !rect.isEmpty else { return .null }
                }
                current = parent
            }
            guard !root.isHidden else { return .null }
            return shown(layer).convert(rect, from: shown(root)).intersection(bounds)
        }

        struct ScrollObservation {
            weak var scrollView: UIScrollView?
            let observation: NSKeyValueObservation
        }

        func observeScrollAncestors() {
            let scrollViews = sequence(first: self, next: \.superview).dropFirst().compactMap { $0 as? UIScrollView }
            let isCurrent = scrollViews.count == tileScrollObservations.count
                && zip(scrollViews, tileScrollObservations).allSatisfy { $0 === $1.scrollView }
            guard !isCurrent else { return }
            tileScrollObservations = scrollViews.map { scrollView in
                let observation = scrollView.observe(\.bounds) { [weak self] _, _ in
                    guard Thread.isMainThread else { return }
                    MainActor.assumeIsolated {
                        guard let self, self.isDrawingInTiles, self.window != nil else { return }
                        self.updateTiles()
                        self.tileLookLayer?.setNeedsDisplay()
                    }
                }
                return ScrollObservation(scrollView: scrollView, observation: observation)
            }
        }

        func trackTiles() {
            guard isDrawingInTiles else { return }
            guard window != nil else {
                TextLabelTileTracker.shared.remove(self)
                return
            }
            updateTiles()
        }

        func displayTiles() {
            trackTiles()
            tileLayers.values.filter { $0.needsDisplay() }.forEach { $0.displayIfNeeded() }
        }

        func drawTile(_ tile: TextLabelTileLayer, in context: CGContext) {
            let frame = tileFrame(at: tile.index)
            guard frame.height > 0 else { return }
            context.saveGState()
            defer { context.restoreGState() }
            if !tile.contentsAreFlipped() {
                context.translateBy(x: 0, y: tile.bounds.height)
                context.scaleBy(x: 1, y: -1)
            }
            context.translateBy(x: -frame.minX, y: -frame.minY)
            let layout = textLayout
            layout.drawingReach = Self.tileDrawingMargin
            traitCollection.performAsCurrent {
                UIGraphicsPushContext(context)
                draw(frame.insetBy(dx: 0, dy: -Self.tileDrawingMargin))
                UIGraphicsPopContext()
            }
            layout.drawingReach = 0
        }
    }

    /// Tracks tiled labels in a window on main run-loop `beforeWaiting` (ahead of CA commit at 2,000,000).
    @MainActor
    final class TextLabelTileTracker {
        static let shared = TextLabelTileTracker()

        private let labels = NSHashTable<TextLabelView>.weakObjects()
        private var observer: CFRunLoopObserver?
        private static let observerOrder: CFIndex = 1_999_000

        func add(_ label: TextLabelView) {
            guard !labels.contains(label) else { return }
            labels.add(label)
            guard observer == nil else { return }
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, Self.observerOrder) { _, _ in
                MainActor.assumeIsolated { TextLabelTileTracker.shared.trackLabels() }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            self.observer = observer
        }

        func remove(_ label: TextLabelView) {
            labels.remove(label)
        }

        func contains(_ label: TextLabelView) -> Bool {
            labels.contains(label)
        }

        private func trackLabels() {
            let tracked = labels.allObjects
            guard !tracked.isEmpty else {
                if let observer {
                    CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
                    self.observer = nil
                }
                return
            }
            for item in tracked {
                item.observeScrollAncestors()
                item.trackTiles()
            }
        }
    }

#endif
