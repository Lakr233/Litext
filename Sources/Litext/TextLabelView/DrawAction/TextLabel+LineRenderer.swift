import CoreGraphics
import CoreText
import Foundation

extension TextLabel {
    /// Custom per-line drawing callback attached via `.litextLineDrawingAction`.
    @MainActor
    open class LineDrawingAction: NSObject {
        /// Draws custom content for one line in CoreText's coordinate space.
        open var action: (CGContext, CTLine, CGPoint) -> Void

        /// Creates a line drawing action with the given callback.
        public init(action: @escaping (CGContext, CTLine, CGPoint) -> Void) {
            self.action = action
            super.init()
        }
    }

    /// Custom two-step renderer drawing each line's background and glyphs in CoreText space.
    @MainActor
    open class LineRenderer {
        public init() {}

        /// Draws content behind `line`'s glyphs. The default does nothing.
        open func drawBackground(of _: CTLine, at _: Int, in _: CGContext, layout _: TextLabel.Layout) {}

        /// Draws `line`'s glyphs at the context's text position. The default calls `CTLineDraw`.
        open func drawGlyphs(of line: CTLine, at _: Int, in context: CGContext, layout _: TextLabel.Layout) {
            CTLineDraw(line, context)
        }
    }
}
