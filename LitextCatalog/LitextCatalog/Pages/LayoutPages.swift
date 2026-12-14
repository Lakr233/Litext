import CoreText
import Litext
import Observation
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

struct SizingPage: View {
    private static let text = AttrBuilder.build { b in
        b.add("Sizes come from typographic bounds, the way UILabel computes them. ")
        b.add("Narrow the width and the text wraps into more lines.", font: .systemFont(ofSize: 17, weight: .semibold))
    }

    @State private var width = 240.0
    @State private var preferredWidth = 0.0
    @State private var probeLabel = TextLabelView(attributedText: SizingPage.text)
    @State private var probeLayout = TextLabel.Layout(attributedString: SizingPage.text)

    var body: some View {
        let fitting = probeLabel.sizeThatFits(CGSize(width: width, height: 0))
        let intrinsic: CGSize = { probeLabel.preferredMaxLayoutWidth = preferredWidth; return probeLabel.intrinsicContentSize }()
        CatalogPageScaffold(.sizing) {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal) {
                    PlatformViewHost<TextLabelView>(
                        make: { TextLabelView(attributedText: Self.text) },
                        fittingSize: { label, _ in label.sizeThatFits(CGSize(width: width, height: 0)) },
                    )
                    .overlay { Rectangle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }.padding(1)
                }
                .accessibilityIdentifier("demo.sizing.label")
                Text("The dashed box is the size sizeThatFits returned for a width of \(Self.widthLabel(width)).").font(.caption).foregroundStyle(.secondary)
            }
        } controls: {
            CatalogSlider("Width", value: $width, in: 0 ... 600, step: 1, format: Self.widthLabel)
            CatalogSlider("preferredMaxLayoutWidth", value: $preferredWidth, in: 0 ... 600, step: 1) { $0 == 0 ? "0 (unset)" : "\(Int($0)) pt" }
            ReadoutList([
                ("label.sizeThatFits", Self.describe(fitting), "state.sizing.labelFits"),
                ("layout.sizeThatFits", Self.describe(probeLayout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))), "state.sizing.layoutFits"),
                ("intrinsicContentSize", Self.describe(intrinsic), "state.sizing.intrinsic"),
                ("Layout, NaN width", Self.describe(probeLayout.sizeThatFits(CGSize(width: CGFloat.nan, height: 100))), "state.sizing.invalid"),
                ("Label, width −20", Self.describe(probeLabel.sizeThatFits(CGSize(width: -20, height: 0))), "state.sizing.negative"),
            ])
            CatalogNote("The label rounds up to the pixel grid; the layout reports CoreText's fractional size. A zero width is unconstrained for both, and an invalid size is skipped rather than measured.")
        }
    }

    private static func widthLabel(_ w: Double) -> String {
        w == 0 ? "0 (unconstrained)" : "\(Int(w)) pt"
    }

    private static func describe(_ s: CGSize) -> String {
        let f = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0 ... 2))
        return "\(Double(s.width).formatted(f)) × \(Double(s.height).formatted(f))"
    }
}

struct ResizableContainerPage: View {
    private static let text = AttrBuilder.build {
        $0.add("Text reflows as its container changes width. Words wrap at spaces, 汉字和日本語のテキストは文字ごとに折り返し、 and a very long word such as Donaudampfschifffahrtsgesellschaft breaks inside itself only when a line has no other place to break.")
    }

    @State private var fraction = 0.6
    @State private var availableWidth = 0.0
    @State private var measuredHeight = 0.0
    @State private var dragStart: Double?
    @State private var layout = TextLabel.Layout(attributedString: ResizableContainerPage.text)

    private var span: Double {
        max(availableWidth - 56, 1)
    }

    private var width: Double {
        (40 + span * fraction).rounded()
    }

    var body: some View {
        let lines: Int = { layout.containerSize = CGSize(width: width, height: 0); return layout.layoutLines.count }()
        CatalogPageScaffold(.resizableContainer) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 0).frame(maxWidth: .infinity)
                    .onGeometryChange(for: Double.self) { $0.size.width } action: { availableWidth = $0 }
                HStack(alignment: .top, spacing: 0) {
                    TextLabel(attributedString: Self.text).frame(width: width, alignment: .leading)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { measuredHeight = $0 }
                        .background(Color.accentColor.opacity(0.08)).accessibilityIdentifier("demo.resizable.label")
                    handle
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } controls: {
            CatalogSlider("Width", value: $fraction, in: 0 ... 1) { _ in "\(Int(width)) pt" }
            ReadoutList([
                ("Container width", "\(Int(width)) pt", "state.resizable.width"),
                ("Measured height", measuredHeight.formatted(.number.precision(.fractionLength(0 ... 1))) + " pt", "state.resizable.height"),
                ("Lines", "\(lines)", "state.resizable.lines"),
            ])
            #if !os(tvOS)
                CatalogNote("Drag the handle at the right edge of the text, or use the slider.")
            #endif
        }
    }

    @ViewBuilder private var handle: some View {
        let grip = RoundedRectangle(cornerRadius: 3).fill(Color.accentColor)
            .frame(width: 6, height: 44).frame(width: 16).frame(maxHeight: .infinity).contentShape(Rectangle())
            .accessibilityLabel("Container width").accessibilityValue("\(Int(width)) points")
        #if os(tvOS)
            grip
        #else
            grip.gesture(DragGesture(minimumDistance: 1).onChanged { v in
                let start = dragStart ?? fraction; dragStart = start
                fraction = min(max(start + v.translation.width / span, 0), 1)
            }.onEnded { _ in dragStart = nil })
            #if os(macOS)
                .onHover {
                    if $0 {
                        NSCursor.resizeLeftRight.push()
                    } else {
                        NSCursor.pop()
                    }
                }
            #endif
        #endif
    }
}

struct GeometryPage: View {
    struct Counts: Equatable { var lines = 0, linkRuns = 0, tagRuns = 0, rangeRects = 0 }
    @Observable final class Stats { var counts = Counts() }

    private static let tagKey = NSAttributedString.Key("catalog.geometry.tag")
    private static let text = AttrBuilder.build { b in
        b.add("Every laid-out line has a box from its descent to its ascent and a ")
        b.add("baseline", font: .systemFont(ofSize: 26, weight: .bold), extra: [tagKey: true])
        b.add(" the glyphs sit on. A larger run raises the line it lives on. ")
        b.link("Links", url: "https://github.com/Lakr233/Litext"); b.add(" are runs too, and a link that ")
        b.link("wraps onto the next line comes back as one run per line", url: "https://developer.apple.com/documentation/coretext")
        b.add(". Runs can carry "); b.add("any key of your own", font: .catalogFont(ofSize: 17, italic: true), extra: [tagKey: true])
        b.add(", and "); b.add("small print", font: .systemFont(ofSize: 12), extra: [tagKey: true]); b.add(" keeps its own metrics inside the line.")
    }

    @State private var showsLines = true
    @State private var showsBaselines = true
    @State private var showsLinkRuns = true
    @State private var showsTagRuns = false
    @State private var showsRange = false
    @State private var rangeStart = 40.0
    @State private var rangeLength = 90.0
    @State private var stats = Stats()

    var body: some View {
        CatalogPageScaffold(.geometry) {
            VStack(alignment: .leading, spacing: 12) {
                PlatformViewHost<OverlayLabelView>.label { label in
                    label.setTextIfNeeded(Self.text); label.isSelectable = true
                    let (sL, sB, sK, sT, stats) = (showsLines, showsBaselines, showsLinkRuns, showsTagRuns, stats)
                    let range = showsRange ? NSRange(location: Int(rangeStart), length: Int(rangeLength)) : nil
                    label.overlay = { label, ctx in
                        var c = Counts()
                        let lines = label.layoutLines; c.lines = lines.count
                        if sL {
                            lines.forEach { OverlayPainter.stroke(label.viewRect(fromLayoutRect: $0.rect), color: .systemBlue, in: ctx, fillAlpha: 0.06) }
                        }
                        if sB {
                            lines.forEach { let s = label.baselineSegment(of: $0); OverlayPainter.line(from: s.start, to: s.end, color: .systemRed, in: ctx) }
                        }
                        let linkRuns = label.layoutRuns(matching: .link); c.linkRuns = linkRuns.count
                        if sK {
                            linkRuns.forEach { OverlayPainter.stroke(label.viewRect(fromLayoutRect: $0.rect), color: .systemOrange, in: ctx, fillAlpha: 0.15) }
                        }
                        let tagRuns = label.layoutRuns(matching: Self.tagKey); c.tagRuns = tagRuns.count
                        if sT {
                            tagRuns.forEach { OverlayPainter.stroke(label.viewRect(fromLayoutRect: $0.rect), color: .systemGreen, in: ctx, fillAlpha: 0.18) }
                        }
                        if let range {
                            label.textLayout.enumerateTextRects(in: range) { c.rangeRects += 1; OverlayPainter.stroke(label.viewRect(fromLayoutRect: $0), color: .systemPurple, in: ctx, fillAlpha: 0.2, dash: [3, 2]) }
                        }
                        Task {
                            @MainActor in if stats.counts != c {
                                stats.counts = c
                            }
                        }
                    }
                    label.setNeedsTextDisplay()
                }
                .accessibilityIdentifier("demo.geometry.label")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12, alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach([("Line box", Color.blue), ("Baseline", .red), ("Link run", .orange), ("Tagged run", .green), ("Range rect", .purple)], id: \.0) { title, color in
                        Label { Text(title) } icon: {
                            RoundedRectangle(cornerRadius: 2).stroke(color, lineWidth: 1.5).background(color.opacity(0.2), in: RoundedRectangle(cornerRadius: 2)).frame(width: 12, height: 12)
                        }
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        } controls: {
            Toggle("Line boxes (LayoutLine.rect)", isOn: $showsLines)
            Toggle("Baselines (baselineOrigin)", isOn: $showsBaselines)
            Toggle("Link runs (layoutRuns(matching: .link))", isOn: $showsLinkRuns)
            Toggle("Tagged runs (custom key)", isOn: $showsTagRuns)
            Toggle("rects(for:) of a range", isOn: $showsRange)
            if showsRange {
                CatalogSlider("Range start", value: $rangeStart, in: 0 ... Double(Self.text.length - 1), step: 1) { "\(Int($0))" }
                CatalogSlider("Range length", value: $rangeLength, in: 0 ... 200, step: 1) { "\(Int($0))" }
            }
            ReadoutList([
                ("Lines", "\(stats.counts.lines)", "state.geometry.lines"),
                ("Link runs", "\(stats.counts.linkRuns)", "state.geometry.linkRuns"),
                ("Tagged runs", "\(stats.counts.tagRuns)", "state.geometry.tagRuns"),
                ("Range rects", showsRange ? "\(stats.counts.rangeRects)" : "off", "state.geometry.rangeRects"),
            ])
            CatalogNote("A run ends wherever attributes or the font change, so one styled word can be several runs.")
        }
    }
}

final class StripedTextLayout: TextLabel.Layout {
    var showsStripes = true
    var highlightedLine: Int?
    var stripeColor = PlatformColor.systemBlue.withAlphaComponent(0.1).cgColor
    var highlightColor = PlatformColor.systemBlue.withAlphaComponent(0.3).cgColor

    override func draw(line: CTLine, at index: Int, in context: CGContext) {
        if let fill = index == highlightedLine ? highlightColor : (showsStripes && index % 2 == 1 ? stripeColor : nil) {
            let origin = context.textPosition
            var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
            CTLineGetTypographicBounds(line, &a, &d, &l)
            context.saveGState(); context.setFillColor(fill)
            context.fill(CGRect(x: 0, y: origin.y - d - l, width: containerSize.width, height: a + d + l))
            context.restoreGState(); context.textPosition = origin
        }
        super.draw(line: line, at: index, in: context)
    }
}

final class StripedLabelView: TextLabelView {
    var usesCustomLayout = true
    var onMakeTextLayout: (() -> Void)?

    override func makeTextLayout(_ attributedText: NSAttributedString) -> TextLabel.Layout {
        onMakeTextLayout?()
        return usesCustomLayout ? StripedTextLayout(attributedString: attributedText) : super.makeTextLayout(attributedText)
    }
}

struct CustomLayoutPage: View {
    @Observable final class Model {
        var calls = 0
        var hoveredLine: Int?
        @ObservationIgnored weak var label: StripedLabelView?

        func hover(at location: CGPoint?) {
            guard let label, let location else { hoveredLine = nil; return }
            let pt = label.layoutPoint(fromViewPoint: location), lines = label.layoutLines
            let line = pt.y > (lines.first?.rect.maxY ?? 0) ? nil : lines.first { $0.rect.minY <= pt.y }
            if hoveredLine != line?.index {
                hoveredLine = line?.index
            }
        }
    }

    @State private var model = Model()
    @State private var usesCustomLayout = true
    @State private var stripes = true
    @State private var swatch = CatalogSwatch.blue
    @State private var highlightedLine = 0.0
    @State private var lineSpacing = 4.0

    var body: some View {
        CatalogPageScaffold(.customLayout) {
            PlatformViewHost<StripedLabelView>.label(make: {
                let l = StripedLabelView(), m = model
                l.usesCustomLayout = usesCustomLayout; l.isSelectable = true
                l.onMakeTextLayout = { [weak m] in Task { @MainActor in m?.calls += 1 } }
                m.label = l; return l
            }, update: { label in
                label.setTextIfNeeded(NSAttributedString(
                    string: "A layout subclass sees every line as it is drawn. This one paints a stripe behind every other line and a stronger band behind the line you point at, then calls super to draw the glyphs on top. Measurement, hit testing and selection are untouched: select some text to see the selection drawn over the stripes. Hover over a line on a Mac or an iPad with a pointer, or pick one with the slider.",
                    attributes: [.font: PlatformFont.systemFont(ofSize: 17), .foregroundColor: PlatformColor.label, .paragraphStyle: makeParagraphStyle { $0.lineSpacing = lineSpacing }],
                ))
                if let layout = label.textLayout as? StripedTextLayout {
                    layout.stripeColor = swatch.color.withAlphaComponent(0.1).cgColor
                    layout.highlightColor = swatch.color.withAlphaComponent(0.3).cgColor
                    layout.showsStripes = stripes
                    layout.highlightedLine = model.hoveredLine ?? (highlightedLine > 0 ? Int(highlightedLine) - 1 : nil)
                }
                label.setNeedsTextDisplay()
            })
            .id(usesCustomLayout)
            #if !os(tvOS)
                .onContinuousHover {
                    if case let .active(loc) = $0 {
                        model.hover(at: loc)
                    } else {
                        model.hover(at: nil)
                    }
                }
            #endif
                .accessibilityIdentifier("demo.customLayout.label")
        } controls: {
            Toggle("Use StripedLayout (makeTextLayout)", isOn: $usesCustomLayout)
            Toggle("Alternate line stripes", isOn: $stripes).disabled(!usesCustomLayout)
            CatalogPicker("Color", selection: $swatch, options: [.blue, .green, .orange, .pink]) { $0.title }.disabled(!usesCustomLayout)
            CatalogSlider("Highlighted line", value: $highlightedLine, in: 0 ... 12, step: 1) { $0 == 0 ? "none" : "\(Int($0))" }.disabled(!usesCustomLayout)
            CatalogSlider("Line spacing", value: $lineSpacing, in: 0 ... 16, step: 1) { "\(Int($0)) pt" }
            ReadoutList([
                ("textLayout", usesCustomLayout ? "StripedTextLayout" : "TextLabel.Layout", "state.customLayout.class"),
                ("makeTextLayout calls", "\(model.calls)", "state.customLayout.calls"),
                ("Line under the pointer", model.hoveredLine.map { "\($0 + 1)" } ?? "none", "state.customLayout.hovered"),
            ])
            CatalogNote("Changing the line spacing builds a new string, so makeTextLayout runs again; the color and the highlight only redraw.")
        }
    }
}

struct LineDrawingActionPage: View {
    enum Style: String, CaseIterable { case marker = "Marker", wavy = "Wavy", box = "Box" }

    @State private var style = Style.marker
    @State private var swatch = CatalogSwatch.yellow
    @State private var showsQuoteBar = true

    var body: some View {
        CatalogPageScaffold(.lineDrawingAction) {
            TextLabel(attributedString: Self.makeText(style: style, color: swatch.color, showsQuoteBar: showsQuoteBar))
                .selectable(true).accessibilityIdentifier("demo.lineDrawing.label")
        } controls: {
            CatalogPicker("Style", selection: $style, options: Style.allCases) { $0.rawValue }
            CatalogPicker("Color", selection: $swatch, options: [.yellow, .pink, .green, .blue]) { $0.title }
            Toggle("Quote bar", isOn: $showsQuoteBar)
            CatalogNote("Actions draw after the glyphs, so a fill behind text should be translucent. Keep them cheap: they run for every visible line on every display pass.")
        }
    }

    private static func makeText(style: Style, color: PlatformColor, showsQuoteBar: Bool) -> NSAttributedString {
        var marked: [NSRange] = []
        let cgColor = color.cgColor
        let built = NSMutableAttributedString(attributedString: AttrBuilder.build { b in
            @MainActor func mark(_ s: String) {
                marked.append(NSRange(location: b.text.length, length: (s as NSString).length)); b.add(s)
            }
            b.add("A line drawing action decorates the lines its range touches. This sentence marks "); mark("a short phrase")
            b.add(" and then "); mark("a longer one that runs on long enough to wrap across a line break"); b.add(", so one action draws on two lines.\n")
            var extra: [NSAttributedString.Key: Any] = [.paragraphStyle: makeParagraphStyle { $0.firstLineHeadIndent = 16; $0.headIndent = 16; $0.paragraphSpacingBefore = 10 }]
            if showsQuoteBar {
                extra[.litextLineDrawingAction] = TextLabel.LineDrawingAction { ctx, line, origin in
                    var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
                    CTLineGetTypographicBounds(line, &a, &d, &l); ctx.setFillColor(cgColor)
                    ctx.fill(CGRect(x: 2, y: origin.y - d - l, width: 3, height: a + d + l))
                }
            }
            b.add("A quote carries one action across the whole paragraph: the bar is drawn line by line, so it follows the paragraph however it wraps.", font: .catalogFont(ofSize: 17, italic: true), color: .secondaryLabel, extra: extra)
        })
        for range in marked {
            built.addAttribute(.litextLineDrawingAction, value: TextLabel.LineDrawingAction { ctx, line, origin in
                guard let span = CatalogUtil.lineSpan(for: range, in: line, origin: origin) else { return }
                var a: CGFloat = 0, d: CGFloat = 0
                CTLineGetTypographicBounds(line, &a, &d, nil)
                switch style {
                case .marker:
                    ctx.setFillColor(cgColor.copy(alpha: 0.35) ?? cgColor)
                    ctx.fill(CGRect(x: span.start - 1, y: origin.y - d, width: span.width + 2, height: a * 0.8 + d))
                case .wavy:
                    let y = origin.y - d * 0.7; ctx.setStrokeColor(cgColor); ctx.setLineWidth(1.5); ctx.move(to: CGPoint(x: span.start, y: y))
                    var x = span.start, up = true
                    while x < span.start + span.width {
                        let next = min(x + 3, span.start + span.width)
                        ctx.addQuadCurve(to: CGPoint(x: next, y: y), control: CGPoint(x: (x + next) / 2, y: y + (up ? 3 : -3)))
                        x = next; up.toggle()
                    }
                    ctx.strokePath()
                case .box:
                    ctx.setStrokeColor(cgColor); ctx.setLineWidth(1.5)
                    ctx.addPath(CGPath(roundedRect: CGRect(x: span.start - 2, y: origin.y - d - 1, width: span.width + 4, height: a + d + 2), cornerWidth: 4, cornerHeight: 4, transform: nil))
                    ctx.strokePath()
                }
            }, range: range)
        }
        return built
    }
}

struct OffscreenRenderingPage: View {
    private static let scales: [CGFloat] = [1, 2, 3], margin: CGFloat = 12
    private static let text = AttrBuilder.build(size: 15, color: PlatformColor(red: 0.1, green: 0.1, blue: 0.12, alpha: 1)) { b in
        b.add("Offscreen\n", font: .systemFont(ofSize: 22, weight: .bold), color: PlatformColor(red: 0.75, green: 0.2, blue: 0.1, alpha: 1))
        b.add("A layout measures and draws on its own, for thumbnails, PDF pages, share images or snapshot tests. Give it a container size, then draw it into any CGContext. Pass a visible rect and only the lines that intersect it are drawn, found by binary search, so a long document costs about what its visible part costs. 小さな画像にも、長い文書にも。")
    }

    @State private var width = 280.0
    @State private var visibleFraction = 1.0
    @State private var scaleIndex = 1
    @State private var showsCulledArea = true

    var body: some View {
        let scale = Self.scales[scaleIndex], clock = ContinuousClock(), start = clock.now
        let layout = TextLabel.Layout(attributedString: Self.text)
        let size = CGSize(width: width, height: layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up))
        let visibleRect = CGRect(x: 0, y: 0, width: size.width, height: (size.height * visibleFraction).rounded(.up))
        let pxW = Int(((size.width + Self.margin * 2) * scale).rounded(.up)), pxH = Int(((size.height + Self.margin * 2) * scale).rounded(.up))
        let image: CGImage? = {
            layout.containerSize = size
            guard let ctx = CatalogUtil.makeBitmapContext(size: CGSize(width: pxW, height: pxH)) else { return nil }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 0.98, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxH))
            ctx.translateBy(x: 0, y: CGFloat(pxH)); ctx.scaleBy(x: scale, y: -scale); ctx.translateBy(x: Self.margin, y: Self.margin)
            layout.draw(in: ctx, visibleRect: visibleRect)
            return ctx.makeImage()
        }()
        let elapsed = clock.now - start
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15

        CatalogPageScaffold(.offscreenRendering) {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal) {
                    if let image {
                        Image(decorative: image, scale: scale)
                            .overlay(alignment: .top) {
                                if showsCulledArea, visibleRect.height < size.height {
                                    Rectangle().fill(Color.red.opacity(0.08))
                                        .overlay(alignment: .top) { Rectangle().fill(Color.red.opacity(0.6)).frame(height: 1) }
                                        .frame(height: size.height - visibleRect.height).offset(y: Self.margin + visibleRect.height)
                                }
                            }
                            .shadow(color: .black.opacity(0.15), radius: 3, y: 1).padding(4).accessibilityIdentifier("demo.offscreen.image")
                    }
                }
                Text("A CGImage drawn by TextLabel.Layout, shown with SwiftUI's Image. No TextLabelView is involved.").font(.caption).foregroundStyle(.secondary)
            }
        } controls: {
            CatalogSlider("Width", value: $width, in: 120 ... 520, step: 10) { "\(Int($0)) pt" }
            CatalogSlider("Visible rect height", value: $visibleFraction, in: 0.1 ... 1, step: 0.05) { $0.formatted(.percent.precision(.fractionLength(0))) }
            CatalogPicker("Scale", index: $scaleIndex, titles: ["1×", "2×", "3×"])
            Toggle("Shade the culled area", isOn: $showsCulledArea)
            let f = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0 ... 1))
            ReadoutList([
                ("Layout size", "\(Double(size.width).formatted(f)) × \(Double(size.height).formatted(f)) pt", "state.offscreen.size"),
                ("Bitmap", "\(pxW) × \(pxH) px", "state.offscreen.pixels"),
                ("Lines drawn", "\(layout.visibleLineCount(in: visibleRect)) of \(layout.visibleLineCount(in: nil))", "state.offscreen.lines"),
                ("Render time", CatalogUtil.duration(ms), "state.offscreen.time"),
            ])
        }
    }
}
