import CoreText
import Foundation

extension TextLabel.Layout {
    private struct ReplacementMetrics: Hashable {
        var ascent: CGFloat
        var descent: CGFloat
    }

    // Shared per-metrics run delegates preserve identity equality for `reuseTypesetting(from:)`.
    private nonisolated static let replacementRunDelegatesLock = NSLock()
    private nonisolated(unsafe) static var replacementRunDelegates: [ReplacementMetrics: CTRunDelegate] = [:]
    private nonisolated static let replacementRunDelegateLimit = 64
    private nonisolated static let fontKey = NSAttributedString.Key(kCTFontAttributeName as String)
    private nonisolated static let runDelegateKey = NSAttributedString.Key(kCTRunDelegateAttributeName as String)

    /// Assigns a zero-width run delegate to any bare U+FFFC whose font does not already map it to an empty glyph.
    nonisolated static func typesettingString(for string: NSAttributedString) -> NSAttributedString {
        let text = string.string as NSString
        let replacement = TextLabel.Attachment.replacementText
        var found = text.range(of: replacement, options: .literal)
        guard found.location != NSNotFound else { return string }

        var result: NSMutableAttributedString?
        var lastFont: CTFont?
        var lastFontShowsEmpty = false
        while found.location != NSNotFound {
            if string.attribute(runDelegateKey, at: found.location, effectiveRange: nil) == nil {
                let rawFont = string.attribute(fontKey, at: found.location, effectiveRange: nil)
                let font = rawFont.flatMap { CFGetTypeID($0 as CFTypeRef) == CTFontGetTypeID() ? ($0 as! CTFont) : nil }
                    ?? CTFontCreateWithName("Helvetica" as CFString, 12, nil)
                if lastFont.map({ CFEqual($0, font) }) != true {
                    lastFont = font
                    var ch: UniChar = 0xFFFC
                    var glyph: CGGlyph = 0
                    lastFontShowsEmpty = CTFontGetGlyphsForCharacters(font, &ch, &glyph, 1)
                        && CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1) == 0
                }
                if !lastFontShowsEmpty, let delegate = Self.replacementRunDelegate(for: font) {
                    let mutable = result ?? NSMutableAttributedString(attributedString: string)
                    mutable.addAttribute(runDelegateKey, value: delegate, range: found)
                    result = mutable
                }
            }
            let next = NSMaxRange(found)
            found = text.range(of: replacement, options: .literal, range: NSRange(location: next, length: text.length - next))
        }
        return result?.copy() as? NSAttributedString ?? string
    }

    private nonisolated static func replacementRunDelegate(for font: CTFont) -> CTRunDelegate? {
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        guard ascent.isFinite, descent.isFinite, descent >= 0, ascent + descent >= 0 else { return nil }
        let key = ReplacementMetrics(ascent: ascent, descent: descent)
        if let delegate = replacementRunDelegatesLock.withLock({ replacementRunDelegates[key] }) {
            return delegate
        }
        let metrics = TextLabel.Attachment.RunMetrics()
        metrics.size = CGSize(width: 0, height: ascent + descent)
        metrics.descent = descent
        var callbacks = TextLabel.Attachment.RunMetrics.callbacks
        let unmanaged = Unmanaged.passRetained(metrics)
        guard let delegate = CTRunDelegateCreate(&callbacks, unmanaged.toOpaque()) else {
            unmanaged.release()
            return nil
        }
        return replacementRunDelegatesLock.withLock {
            if let existing = replacementRunDelegates[key] {
                return existing
            }
            if replacementRunDelegates.count >= replacementRunDelegateLimit {
                replacementRunDelegates.removeAll()
            }
            replacementRunDelegates[key] = delegate
            return delegate
        }
    }
}
