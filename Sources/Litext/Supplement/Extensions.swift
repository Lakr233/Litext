import CoreFoundation
import CoreGraphics
import Foundation

extension CGFloat {
    /// Finite and non-negative; zero and `.greatestFiniteMagnitude` both mean unconstrained.
    var isValidLayoutDimension: Bool {
        isFinite && self >= 0
    }
}

extension CGSize {
    var isValidLayoutSize: Bool {
        width.isValidLayoutDimension && height.isValidLayoutDimension
    }
}

extension NSRange {
    init(_ cfRange: CFRange) {
        self.init(location: cfRange.location, length: cfRange.length)
    }

    func contains(_ index: Int) -> Bool {
        index >= location && index < (location + length)
    }

    static func sanitized(_ range: NSRange?, within length: Int) -> NSRange? {
        guard let range, range.location != NSNotFound, range.location >= 0, range.length > 0, range.location < length else { return nil }
        return NSRange(location: range.location, length: min(range.length, length - range.location))
    }
}

extension NSString {
    func rangeOfWord(at index: Int) -> NSRange {
        var result = NSRange(location: NSNotFound, length: 0)
        enumerateSubstrings(in: NSRange(location: 0, length: length), options: [.byWords, .substringNotRequired]) { _, range, _, stop in
            if range.location > index {
                stop.pointee = true
            } else if range.contains(index) {
                result = range
                stop.pointee = true
            }
        }
        return result
    }

    func rangeOfLine(at index: Int) -> NSRange {
        let paragraph = paragraphRange(for: NSRange(location: index, length: 0))
        var end = paragraph.location + paragraph.length
        while end > paragraph.location, let scalar = Unicode.Scalar(character(at: end - 1)), CharacterSet.newlines.contains(scalar) {
            end -= 1
        }
        return NSRange(location: paragraph.location, length: end - paragraph.location)
    }
}

#if !canImport(UIKit) && canImport(AppKit)
    import AppKit

    extension NSBezierPath {
        var quartzPath: CGPath {
            if #available(macOS 14.0, *) {
                return cgPath
            }
            let path = CGMutablePath()
            var points = [NSPoint](repeating: .zero, count: 3)
            for i in 0 ..< elementCount {
                switch element(at: i, associatedPoints: &points) {
                case .moveTo: path.move(to: points[0])
                case .lineTo: path.addLine(to: points[0])
                case .curveTo: path.addCurve(to: points[2], control1: points[0], control2: points[1])
                case .closePath: path.closeSubpath()
                case .cubicCurveTo, .quadraticCurveTo: assertionFailure()
                @unknown default: break
                }
            }
            return path
        }
    }
#endif
