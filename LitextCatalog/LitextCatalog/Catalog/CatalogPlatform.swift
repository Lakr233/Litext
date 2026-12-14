import CoreText
import Litext
import Observation
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    extension NSColor {
        static let label = NSColor.labelColor
        static let link = NSColor.linkColor
        static let secondaryLabel = NSColor.secondaryLabelColor
        static let tertiaryLabel = NSColor.tertiaryLabelColor
        static let separator = NSColor.separatorColor
    }
#endif

#if canImport(UIKit)
    typealias CatalogFontDesign = UIFontDescriptor.SystemDesign
#else
    typealias CatalogFontDesign = NSFontDescriptor.SystemDesign
#endif

extension PlatformFont {
    static func catalogFont(
        ofSize size: CGFloat,
        weight: PlatformFont.Weight = .regular,
        design: CatalogFontDesign = .default,
        italic: Bool = false,
        bold: Bool = false,
        monospaced: Bool = false,
    ) -> PlatformFont {
        let base: PlatformFont = monospaced ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        var desc = design == .default ? base.fontDescriptor : (base.fontDescriptor.withDesign(design) ?? base.fontDescriptor)
        #if canImport(UIKit)
            let traits = desc.symbolicTraits.union(italic ? .traitItalic : []).union(bold ? .traitBold : [])
            desc = desc.withSymbolicTraits(traits) ?? desc
            return PlatformFont(descriptor: desc, size: size)
        #else
            let traits = desc.symbolicTraits.union(italic ? .italic : []).union(bold ? .bold : [])
            return PlatformFont(descriptor: desc.withSymbolicTraits(traits), size: size) ?? base
        #endif
    }

    var catalogLineHeight: CGFloat {
        let f = self as CTFont
        return CTFontGetAscent(f) + CTFontGetDescent(f) + CTFontGetLeading(f)
    }
}

enum CatalogSwatch: String, CaseIterable, Identifiable {
    case label, blue, pink, green, orange, purple, yellow, teal, indigo, red
    static let standard: [CatalogSwatch] = [.label, .blue, .pink, .green, .orange, .purple]
    static let accents: [CatalogSwatch] = [.blue, .pink, .green, .orange, .purple]
    static let highlightOptions: [(String, PlatformColor?)] = [
        ("Default", nil), ("Yellow", PlatformColor.systemYellow.withAlphaComponent(0.35)),
        ("Green", PlatformColor.systemGreen.withAlphaComponent(0.25)), ("Pink", PlatformColor.systemPink.withAlphaComponent(0.25)),
    ]

    var id: Self {
        self
    }

    var title: String {
        rawValue.capitalized
    }

    var color: PlatformColor {
        switch self {
        case .label: .label
        case .blue: .systemBlue
        case .pink: .systemPink
        case .green: .systemGreen
        case .orange: .systemOrange
        case .purple: .systemPurple
        case .yellow: .systemYellow
        case .teal: .systemTeal
        case .indigo: .systemIndigo
        case .red: .systemRed
        }
    }
}

struct AttrBuilder {
    var text = NSMutableAttributedString()
    var font: PlatformFont
    var color: PlatformColor
    var paragraph: NSParagraphStyle?

    private func attrs(font: PlatformFont? = nil, color: PlatformColor? = nil, extra: [NSAttributedString.Key: Any] = [:]) -> [NSAttributedString.Key: Any] {
        var out: [NSAttributedString.Key: Any] = [.font: font ?? self.font, .foregroundColor: color ?? self.color]
        if let paragraph {
            out[.paragraphStyle] = paragraph
        }
        return out.merging(extra) { _, new in new }
    }

    mutating func add(_ string: String, font: PlatformFont? = nil, color: PlatformColor? = nil, extra: [NSAttributedString.Key: Any] = [:]) {
        text.append(NSAttributedString(string: string, attributes: attrs(font: font, color: color, extra: extra)))
    }

    mutating func link(_ string: String, url: String, font: PlatformFont? = nil, color: PlatformColor = .systemBlue, extra: [NSAttributedString.Key: Any] = [:]) {
        add(string, font: font, color: color, extra: URL(string: url).map { extra.merging([.link: $0]) { _, new in new } } ?? extra)
    }

    mutating func attachment(_ attachment: TextLabel.Attachment, extra: [NSAttributedString.Key: Any] = [:]) {
        text.append(attachment.attributedString(attributes: attrs(extra: extra)))
    }

    static func build(
        font: PlatformFont? = nil,
        size: CGFloat = 17,
        weight: PlatformFont.Weight = .regular,
        color: PlatformColor = .label,
        paragraph: NSParagraphStyle? = nil,
        _ body: (inout AttrBuilder) -> Void,
    ) -> NSAttributedString {
        var b = AttrBuilder(font: font ?? .catalogFont(ofSize: size, weight: weight), color: color, paragraph: paragraph)
        body(&b)
        return b.text
    }
}

func makeParagraphStyle(_ configure: (NSMutableParagraphStyle) -> Void) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    configure(style)
    return style
}

enum CatalogAttachmentViews {
    static func symbol(_ systemName: String, color: PlatformColor, size: CGSize) -> PlatformView {
        #if canImport(UIKit)
            let v = UIImageView(image: UIImage(systemName: systemName))
            v.tintColor = color; v.contentMode = .scaleAspectFit
        #else
            let v = NSImageView()
            v.image = NSImage(systemSymbolName: systemName, accessibilityDescription: nil)
            v.contentTintColor = color; v.imageScaling = .scaleProportionallyUpOrDown
        #endif
        v.frame = CGRect(origin: .zero, size: size)
        return v
    }

    static func hosting(_ content: some View, size: CGSize) -> PlatformView {
        let v = CatalogHostingView(rootView: content)
        v.frame = CGRect(origin: .zero, size: size)
        return v
    }
}

#if canImport(UIKit)
    final class CatalogHostingView<Content: View>: UIView {
        private let controller: UIHostingController<Content>
        init(rootView: Content) {
            controller = UIHostingController(rootView: rootView)
            super.init(frame: .zero)
            controller.view.backgroundColor = .clear; controller.view.frame = bounds
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(controller.view)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }
    }
#else
    typealias CatalogHostingView = NSHostingView
#endif

struct PlatformViewHost<Content: PlatformView> {
    let make: () -> Content
    var update: (Content) -> Void = { _ in }
    var fittingSize: ((Content, ProposedViewSize) -> CGSize?)?
}

#if canImport(UIKit)
    extension PlatformViewHost: UIViewRepresentable {
        func makeUIView(context _: Context) -> Content {
            let v = make(); update(v); return v
        }

        func updateUIView(_ uiView: Content, context _: Context) {
            update(uiView)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: Content, context _: Context) -> CGSize? {
            fittingSize?(uiView, proposal)
        }
    }
#else
    extension PlatformViewHost: NSViewRepresentable {
        func makeNSView(context _: Context) -> Content {
            let v = make(); update(v); return v
        }

        func updateNSView(_ nsView: Content, context _: Context) {
            update(nsView)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: Content, context _: Context) -> CGSize? {
            fittingSize?(nsView, proposal)
        }
    }
#endif

extension PlatformViewHost where Content: TextLabelView {
    static func label(make: @escaping () -> Content, update: @escaping (Content) -> Void = { _ in }) -> PlatformViewHost {
        PlatformViewHost(make: make, update: update, fittingSize: { label, proposal in
            let maxDim = CGFloat.greatestFiniteMagnitude
            guard let width = proposal.width, width.isFinite else {
                let n = label.textLayout.sizeThatFits(CGSize(width: maxDim, height: maxDim))
                return CGSize(width: n.width.rounded(.up), height: n.height.rounded(.up))
            }
            let w = max(width, 0)
            return CGSize(width: w, height: label.textLayout.sizeThatFits(CGSize(width: w, height: maxDim)).height.rounded(.up))
        })
    }

    static func label(_ update: @escaping (Content) -> Void) -> PlatformViewHost {
        label(make: { Content() }, update: update)
    }
}

extension TextLabelView {
    func setTextIfNeeded(_ text: NSAttributedString) {
        if attributedText !== text, !attributedText.isEqual(to: text) {
            attributedText = text
        }
    }
}

final class OverlayLabelView: TextLabelView {
    var overlay: ((OverlayLabelView, CGContext) -> Void)?

    #if canImport(UIKit)
        override func draw(_ rect: CGRect) {
            super.draw(rect)
            if let overlay, let ctx = UIGraphicsGetCurrentContext() {
                drawOverlay(overlay, in: ctx)
            }
        }
    #else
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            if let overlay, let ctx = NSGraphicsContext.current?.cgContext {
                drawOverlay(overlay, in: ctx)
            }
        }
    #endif

    func baselineSegment(of line: TextLabel.LayoutLine) -> (start: CGPoint, end: CGPoint) {
        let s = viewRect(fromLayoutRect: CGRect(x: line.rect.minX, y: line.baselineOrigin.y, width: line.rect.width, height: 0))
        return (CGPoint(x: s.minX, y: s.minY), CGPoint(x: s.maxX, y: s.minY))
    }

    private func drawOverlay(_ overlay: (OverlayLabelView, CGContext) -> Void, in ctx: CGContext) {
        guard textLayout.containerSize == bounds.size else { return }
        ctx.saveGState(); overlay(self, ctx); ctx.restoreGState()
    }
}

enum OverlayPainter {
    static func stroke(_ rect: CGRect, color: PlatformColor, in ctx: CGContext, fillAlpha: CGFloat = 0.12, dash: [CGFloat] = []) {
        ctx.setFillColor(color.withAlphaComponent(fillAlpha).cgColor); ctx.fill(rect)
        ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(1); ctx.setLineDash(phase: 0, lengths: dash)
        ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
    }

    static func line(from a: CGPoint, to b: CGPoint, color: PlatformColor, in ctx: CGContext, width: CGFloat = 1, dash: [CGFloat] = []) {
        ctx.setStrokeColor(color.cgColor); ctx.setLineWidth(width); ctx.setLineDash(phase: 0, lengths: dash)
        ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
    }
}

@Observable
final class CatalogLabelEvents: TextLabelViewDelegate {
    @ObservationIgnored weak var label: TextLabelView?
    @ObservationIgnored var onTap: ((TextLabel.HighlightRegion, CGPoint) -> Void)?
    var lastRegion = "none"
    var lastURL = "none"
    var lastValueType = "none"
    var lastRegionRange = "none"
    var lastPoint = "none"
    var tapCount = 0
    var selectionChanges = 0
    var selectionRange = "nil"
    var attributedSummary = "nil"
    var pieces = "0"
    var dragLocation = "none"
    var isInteractionInProgress = "false"
    var copied = "nothing yet"
    var plain: String?

    var selectedText: String {
        plain ?? "none"
    }

    var quotedSelection: String {
        plain.map { "“\($0)”" } ?? "nil"
    }

    var counts: String {
        "\(plain?.count ?? 0) / \(plain?.unicodeScalars.count ?? 0) / \(plain?.utf16.count ?? 0)"
    }

    var charUTF16: String {
        "\(plain?.count ?? 0) / \(plain?.utf16.count ?? 0)"
    }

    func textLabelView(_: TextLabelView, didTapHighlightRegion region: TextLabel.HighlightRegion, at location: CGPoint) {
        let target = region.linkURL?.absoluteString ?? "attachment"
        lastRegion = "\(target) \(NSStringFromRange(region.stringRange))"
        lastURL = region.linkURL?.absoluteString ?? (region.kind == .link ? "invalid" : "attachment")
        lastValueType = region.attributes[.link] is URL ? "URL" : "String"
        lastRegionRange = "{\(region.stringRange.location), \(region.stringRange.length)}"
        lastPoint = "(\(Int(location.x)), \(Int(location.y)))"
        tapCount += 1
        onTap?(region, location)
    }

    func textLabelView(_ label: TextLabelView, didChangeSelection selection: NSRange?) {
        selectionChanges += 1
        selectionRange = selection.map { "{\($0.location), \($0.length)}" } ?? "nil"
        plain = label.selectedPlainText()
        pieces = selection.map { "\(label.textLayout.rects(for: $0).count)" } ?? "0"
        isInteractionInProgress = "\(label.isInteractionInProgress)"
        attributedSummary = Self.describeAttributed(label.selectedAttributedText())
    }

    func textLabelView(_ label: TextLabelView, didDragSelectionAt location: CGPoint) {
        dragLocation = "(\(Int(location.x)), \(Int(location.y))) inside: \(label.selectionContains(location))"
        isInteractionInProgress = "\(label.isInteractionInProgress)"
    }

    func select(containing fragment: String, line: Bool) {
        guard let label else { return }
        let loc = (label.attributedText.string as NSString).range(of: fragment).location
        guard loc != NSNotFound else { return }
        if line {
            label.selectLine(at: loc)
        } else {
            label.selectWord(at: loc)
        }
    }

    func copy() {
        guard let len = label?.copySelection().length else { return }
        copied = len == 0 ? "nothing selected" : "\(len) characters"
    }

    private static func describeAttributed(_ text: NSAttributedString?) -> String {
        guard let text else { return "nil" }
        var runs = 0, weights: [String] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, _, _ in
            runs += 1
            if attrs[.link] != nil {
                weights.append("link")
            } else if let font = attrs[.font] as? PlatformFont {
                weights.append(font.fontName.localizedCaseInsensitiveContains("bold") ? "bold" : "regular")
            }
        }
        return "\(runs) run\(runs == 1 ? "" : "s"): \(weights.joined(separator: ", "))"
    }
}

enum CatalogUtil {
    static func makeBitmapContext(size: CGSize) -> CGContext? {
        CGContext(
            data: nil, width: max(1, Int(size.width.rounded(.up))), height: max(1, Int(size.height.rounded(.up))),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
        )
    }

    static func copyToPasteboard(_ text: String) {
        #if canImport(UIKit) && !os(tvOS)
            UIPasteboard.general.string = text
        #elseif canImport(AppKit)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    static func measure(_ text: NSAttributedString, width: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        TextLabel.Layout(attributedString: text).sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    static func lineCount(_ text: NSAttributedString, width: CGFloat) -> Int {
        let layout = TextLabel.Layout(attributedString: text)
        layout.containerSize = CGSize(width: width, height: layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
        return layout.layoutLines.count
    }

    static func points(_ value: some BinaryFloatingPoint) -> String {
        Double(value).formatted(.number.precision(.fractionLength(1))) + " pt"
    }

    static func duration(_ ms: Double) -> String {
        String(format: ms < 1 ? "%.2f ms" : "%.1f ms", ms)
    }

    static func lineSpan(for range: NSRange, in line: CTLine, origin: CGPoint) -> (start: CGFloat, width: CGFloat)? {
        let cf = CTLineGetStringRange(line)
        let inter = NSIntersectionRange(NSRange(location: cf.location, length: cf.length), range)
        guard inter.length > 0 else { return nil }
        let a = CTLineGetOffsetForStringIndex(line, inter.location, nil), b = CTLineGetOffsetForStringIndex(line, NSMaxRange(inter), nil)
        return (origin.x + min(a, b), abs(b - a))
    }
}
