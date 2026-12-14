import Foundation

public extension NSAttributedString.Key {
    /// Carries the `TextLabel.Attachment` shown in place of its replacement character.
    static let litextAttachment = NSAttributedString.Key("LTXAttachment")
    /// Carries a `TextLabel.LineDrawingAction`, called once for each line the range touches.
    static let litextLineDrawingAction = NSAttributedString.Key("LTXLineDrawingCallback")
}
