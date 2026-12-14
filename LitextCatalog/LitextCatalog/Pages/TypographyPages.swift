import CoreText
import Litext
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

struct FontsPage: View {
    private static let weights: [(String, PlatformFont.Weight)] = [
        ("Ultralight", .ultraLight), ("Thin", .thin), ("Light", .light), ("Regular", .regular),
        ("Medium", .medium), ("Semibold", .semibold), ("Bold", .bold), ("Heavy", .heavy), ("Black", .black),
    ]
    private static let designs: [(String, CatalogFontDesign)] = [("Default", .default), ("Serif", .serif), ("Rounded", .rounded), ("Mono", .monospaced)]
    private static let customFontName = "AvenirNext-DemiBold"

    @State private var size = 28.0
    @State private var weightIndex = 3
    @State private var designIndex = 0
    @State private var isItalic = false
    @State private var isBold = false

    private var specimenFont: PlatformFont {
        .catalogFont(ofSize: size, weight: Self.weights[weightIndex].1, design: Self.designs[designIndex].1, italic: isItalic, bold: isBold)
    }

    var body: some View {
        CatalogPageScaffold(.fonts) {
            VStack(alignment: .leading, spacing: 16) {
                TextLabel(attributedString: AttrBuilder.build(font: specimenFont) { $0.add("The quick brown fox jumps over the lazy dog. 0123456789") })
                    .accessibilityIdentifier("demo.fonts.specimen")
                Divider()
                TextLabel(attributedString: Self.reference()).accessibilityIdentifier("demo.fonts.reference")
            }
        } controls: {
            CatalogSlider("Size", value: $size, in: 9 ... 64, step: 1) { "\(Int($0)) pt" }
            CatalogPicker("Weight", index: $weightIndex, titles: Self.weights.map(\.0), menu: true).accessibilityIdentifier("demo.fonts.weight")
            CatalogPicker("Design", index: $designIndex, titles: Self.designs.map(\.0))
            Toggle("Italic trait", isOn: $isItalic)
            Toggle("Bold trait", isOn: $isBold)
            ReadoutList([
                ("Resolved font", specimenFont.fontName, "state.fonts.fontName"),
                ("Line height", CatalogUtil.points(specimenFont.catalogLineHeight), "state.fonts.lineHeight"),
            ])
            CatalogNote("A trait or design the font has no face for falls back to the closest one: the resolved name shows what CoreText picked.")
        }
    }

    private static func reference() -> NSAttributedString {
        AttrBuilder.build { b in
            let capFont = PlatformFont.systemFont(ofSize: 12, weight: .semibold)
            @MainActor func section(_ title: String) {
                if b.text.length > 0 {
                    b.add("\n\n", font: .systemFont(ofSize: 10))
                }
                b.add(title.uppercased() + "\n", font: capFont, color: .secondaryLabel)
            }
            section("Weights")
            for (i, w) in weights.enumerated() {
                b.add(i == weights.count - 1 ? w.0 : w.0 + "  ", font: .systemFont(ofSize: 17, weight: w.1))
            }
            section("Symbolic traits")
            b.add("Italic  ", font: .catalogFont(ofSize: 17, italic: true))
            b.add("Bold  ", font: .catalogFont(ofSize: 17, bold: true))
            b.add("Bold italic", font: .catalogFont(ofSize: 17, italic: true, bold: true))
            section("Monospaced")
            b.add("let answer = 42\n", font: .monospacedSystemFont(ofSize: 15, weight: .regular))
            b.add("1,111.11  proportional digits\n8,888.88  proportional digits\n", font: .systemFont(ofSize: 17))
            b.add("1,111.11  monospaced digits\n8,888.88  monospaced digits", font: .monospacedDigitSystemFont(ofSize: 17, weight: .regular))
            section("Custom font by name")
            if let custom = PlatformFont(name: customFontName, size: 19) {
                b.add("\(customFontName) is installed", font: custom)
            } else {
                b.add("\(customFontName) is missing: the system font stands in", font: .systemFont(ofSize: 19, weight: .semibold))
            }
            section("Text styles")
            let styles: [(String, PlatformFont.TextStyle)] = [("Title 1", .title1), ("Headline", .headline), ("Body", .body), ("Callout", .callout), ("Footnote", .footnote), ("Caption 1", .caption1)]
            for (i, s) in styles.enumerated() {
                b.add(i == styles.count - 1 ? s.0 : s.0 + "\n", font: .preferredFont(forTextStyle: s.1))
            }
        }
    }
}

struct ColorsPage: View {
    private static let backgrounds = ["None", "Attribute", "Line action"]
    private static let appearances: [(String, ColorScheme?)] = [("System", nil), ("Light", .light), ("Dark", .dark)]

    @State private var swatch = CatalogSwatch.blue
    @State private var alpha = 1.0
    @State private var backgroundIndex = 1
    @State private var appearanceIndex = 0
    @Environment(\.colorScheme) private var systemColorScheme

    var body: some View {
        CatalogPageScaffold(.colors, demoInsets: 0) {
            TextLabel(attributedString: Self.makeText(color: swatch.color.withAlphaComponent(alpha), backgroundIndex: backgroundIndex))
                .accessibilityIdentifier("demo.colors.label")
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(.background, in: RoundedRectangle(cornerRadius: CatalogStyle.cornerRadius))
                .overlay { RoundedRectangle(cornerRadius: CatalogStyle.cornerRadius).strokeBorder(.quaternary) }
                .environment(\.colorScheme, Self.appearances[appearanceIndex].1 ?? systemColorScheme)
        } controls: {
            CatalogPicker("Text color", selection: $swatch, options: CatalogSwatch.standard, menu: true) { $0.title }.accessibilityIdentifier("demo.colors.swatch")
            CatalogSlider("Alpha", value: $alpha, in: 0.1 ... 1, step: 0.05) { "\(Int(($0 * 100).rounded())) %" }
            CatalogPicker("Background", index: $backgroundIndex, titles: Self.backgrounds)
            CatalogPicker("Appearance", index: $appearanceIndex, titles: Self.appearances.map(\.0))
            CatalogReadout("Foreground", value: "\(swatch == .label ? ".label" : ".system\(swatch.title)") × \(alpha.formatted(.number.precision(.fractionLength(2))))")
            CatalogNote("CoreText draws .backgroundColor itself: a band exactly as tall as the run's font, behind the glyphs. A LineDrawingAction can draw any other shape, after the glyphs.", systemImage: "info.circle")
        }
    }

    private static func makeText(color: PlatformColor, backgroundIndex: Int) -> NSAttributedString {
        var highlight = NSRange(location: 0, length: 0)
        let built = NSMutableAttributedString(attributedString: AttrBuilder.build { b in
            b.add("This sentence uses the color and alpha you pick.\n\n", font: .systemFont(ofSize: 22, weight: .semibold), color: color)
            b.add("Semantic colors: "); b.add("label", color: .label); b.add(", "); b.add("secondaryLabel", color: .secondaryLabel)
            b.add(", "); b.add("tertiaryLabel", color: .tertiaryLabel); b.add(" and "); b.add("link", color: .link)
            b.add(". Switch the appearance to see them resolve again.\n\nSystem colors: ")
            for (i, s) in CatalogSwatch.accents.enumerated() {
                b.add((i > 0 ? " " : "") + s.rawValue, color: s.color)
            }
            b.add("\n\nOne color per character: ")
            for (i, ch) in "SPECTRUM".enumerated() {
                b.add(String(ch), font: .systemFont(ofSize: 17, weight: .bold), color: PlatformColor(hue: CGFloat(i) / 8, saturation: 0.8, brightness: 0.85, alpha: 1))
            }
            b.add("\n\nA background ")
            let start = b.text.length
            b.add("behind a run of text that may wrap onto the next line")
            highlight = NSRange(location: start, length: b.text.length - start)
            b.add(", next to text without one.")
        })
        if backgroundIndex == 1 {
            built.addAttribute(.backgroundColor, value: PlatformColor.systemYellow.withAlphaComponent(0.45), range: highlight)
        } else if backgroundIndex == 2 {
            let fill = CGColor(red: 1, green: 0.8, blue: 0, alpha: 0.4)
            let action = TextLabel.LineDrawingAction { ctx, line, origin in
                guard let span = CatalogUtil.lineSpan(for: highlight, in: line, origin: origin) else { return }
                var a: CGFloat = 0, d: CGFloat = 0
                CTLineGetTypographicBounds(line, &a, &d, nil)
                ctx.addPath(CGPath(roundedRect: CGRect(x: span.start - 2, y: origin.y - d, width: span.width + 4, height: a + d), cornerWidth: 4, cornerHeight: 4, transform: nil))
                ctx.setFillColor(fill); ctx.fillPath()
            }
            built.addAttribute(.litextLineDrawingAction, value: action, range: highlight)
        }
        return built
    }
}

struct KerningPage: View {
    private static let attributes: [(String, NSAttributedString.Key)] = [(".kern", .kern), (".tracking", .tracking)]

    @State private var spacing = 1.5
    @State private var attrIndex = 0

    private func headline(_ value: Double, _ key: NSAttributedString.Key) -> NSAttributedString {
        NSAttributedString(string: "Litext Typography", attributes: [.font: PlatformFont.systemFont(ofSize: 34, weight: .bold), .foregroundColor: PlatformColor.label, key: value])
    }

    var body: some View {
        let current = headline(spacing, Self.attributes[attrIndex].1)
        CatalogPageScaffold(.kerning) {
            VStack(alignment: .leading, spacing: 16) {
                TextLabel(attributedString: current).accessibilityIdentifier("demo.kerning.headline")
                Divider()
                TextLabel(attributedString: AttrBuilder.build { b in
                    b.add("NEW ARRIVALS\n", font: .systemFont(ofSize: 13, weight: .semibold), color: .secondaryLabel, extra: [.kern: 3])
                    b.add("Display headline at −1 pt\n", font: .systemFont(ofSize: 28, weight: .heavy), extra: [.kern: -1])
                    b.add("Body text with one "); b.add("spaced-out", color: .systemBlue, extra: [.kern: 4]); b.add(" run in the middle of the sentence.")
                })
                .accessibilityIdentifier("demo.kerning.samples")
            }
        } controls: {
            CatalogSlider("Spacing", value: $spacing, in: -2 ... 10, step: 0.1, format: CatalogUtil.points)
            CatalogPicker("Attribute", index: $attrIndex, titles: Self.attributes.map(\.0))
            ReadoutList([
                ("Measured width", CatalogUtil.points(CatalogUtil.measure(current).width), "state.kerning.width"),
                ("Width without spacing", CatalogUtil.points(CatalogUtil.measure(headline(0, .kern)).width), "state.kerning.baseWidth"),
            ])
            CatalogNote("The measured width comes from TextLabel.Layout.sizeThatFits, the same measurement the label sizes itself with.")
        }
    }
}

struct ParagraphStylePage: View {
    struct Config {
        var alignmentIndex = 4, directionIndex = 0
        var lineSpacing = 0.0, lineHeightMultiple = 0.0, minLH = 0.0, maxLH = 0.0
        var firstHead = 0.0, head = 0.0, tail = 0.0, after = 8.0, before = 0.0
    }

    static let alignments: [(String, NSTextAlignment)] = [("Left", .left), ("Center", .center), ("Right", .right), ("Justify", .justified), ("Natural", .natural)]
    static let directions: [(String, NSWritingDirection)] = [("Natural", .natural), ("Left to right", .leftToRight), ("Right to left", .rightToLeft)]

    @State private var c = Config()

    var body: some View {
        let style = makeParagraphStyle {
            $0.alignment = Self.alignments[c.alignmentIndex].1; $0.baseWritingDirection = Self.directions[c.directionIndex].1
            $0.lineSpacing = c.lineSpacing; $0.lineHeightMultiple = c.lineHeightMultiple
            $0.minimumLineHeight = c.minLH; $0.maximumLineHeight = c.maxLH
            $0.firstLineHeadIndent = c.firstHead; $0.headIndent = c.head; $0.tailIndent = -c.tail
            $0.paragraphSpacing = c.after; $0.paragraphSpacingBefore = c.before
        }
        CatalogPageScaffold(.paragraphStyle) {
            TextLabel(attributedString: NSAttributedString(
                string: "Paragraph styles apply to whole paragraphs. Each one here is long enough to wrap, so the line spacing, line height and indents all have lines to act on.\nThe first line head indent moves only the opening line; the head indent moves the rest. A tail indent pulls the trailing edge in.\nParagraph spacing adds room after each paragraph, and spacing before adds room above it, except above the first.",
                attributes: [.font: PlatformFont.systemFont(ofSize: 17), .foregroundColor: PlatformColor.label, .paragraphStyle: style],
            ))
            .accessibilityIdentifier("demo.paragraphStyle.label")
        } controls: {
            CatalogPicker("Alignment", index: $c.alignmentIndex, titles: Self.alignments.map(\.0))
            CatalogPicker("Writing direction", index: $c.directionIndex, titles: Self.directions.map(\.0))
            Text("Line height").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
            CatalogSlider("Line spacing", value: $c.lineSpacing, in: 0 ... 24, step: 1) { "\(Int($0)) pt" }
            CatalogSlider("Line height multiple", value: $c.lineHeightMultiple, in: 0 ... 2.5, step: 0.05) { $0 == 0 ? "off" : "× " + $0.formatted(.number.precision(.fractionLength(2))) }
            CatalogSlider("Minimum line height", value: $c.minLH, in: 0 ... 48, step: 1) { $0 == 0 ? "off" : "\(Int($0)) pt" }
            CatalogSlider("Maximum line height", value: $c.maxLH, in: 0 ... 48, step: 1) { $0 == 0 ? "off" : "\(Int($0)) pt" }
            Text("Indents").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
            CatalogSlider("First line head indent", value: $c.firstHead, in: 0 ... 64, step: 1) { "\(Int($0)) pt" }
            CatalogSlider("Head indent", value: $c.head, in: 0 ... 64, step: 1) { "\(Int($0)) pt" }
            CatalogSlider("Tail indent (from the trailing edge)", value: $c.tail, in: 0 ... 64, step: 1) { "\(Int($0)) pt" }
            Text("Paragraph spacing").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
            CatalogSlider("After", value: $c.after, in: 0 ... 40, step: 1) { "\(Int($0)) pt" }
            CatalogSlider("Before", value: $c.before, in: 0 ... 40, step: 1) { "\(Int($0)) pt" }
            Button("Reset") { c = Config() }.accessibilityIdentifier("demo.paragraphStyle.reset")
            CatalogNote("Sizes come from typographic bounds, as with UILabel. A maximum line height below the font's own height packs lines closer than their glyphs, so ascenders and descenders can reach outside a line's box and be clipped at the top and bottom of the label.", systemImage: "exclamationmark.triangle")
        }
    }
}

struct DecorationsPage: View {
    private static let lines = ["Underline", "Strikethrough", "Both"]
    private static let styles: [(String, NSUnderlineStyle)] = [("Single", .single), ("Thick", .thick), ("Double", .double)]
    private static let patterns: [(String, NSUnderlineStyle)] = [("Solid", []), ("Dot", .patternDot), ("Dash", .patternDash), ("Dash dot", .patternDashDot), ("Dash dot dot", .patternDashDotDot)]

    @State private var lineIndex = 0
    @State private var styleIndex = 0
    @State private var patternIndex = 0
    @State private var isByWord = false
    @State private var color = CatalogSwatch.label

    var body: some View {
        let dec = Self.styles[styleIndex].1.union(Self.patterns[patternIndex].1).union(isByWord ? .byWord : [])
        var attrs: [NSAttributedString.Key: Any] = [.font: PlatformFont.systemFont(ofSize: 24), .foregroundColor: PlatformColor.label]
        if lineIndex != 1 {
            attrs[.underlineStyle] = dec.rawValue; if color != .label {
                attrs[.underlineColor] = color.color
            }
        }
        if lineIndex != 0 {
            attrs[.strikethroughStyle] = dec.rawValue; if color != .label {
                attrs[.strikethroughColor] = color.color
            }
        }

        return CatalogPageScaffold(.decorations) {
            VStack(alignment: .leading, spacing: 16) {
                TextLabel(attributedString: NSAttributedString(string: "Decorations follow the text across line breaks: this sentence is long enough to wrap onto a second line.", attributes: attrs))
                    .accessibilityIdentifier("demo.decorations.sample")
                Divider()
                TextLabel(attributedString: Self.reference()).accessibilityIdentifier("demo.decorations.reference")
            }
        } controls: {
            CatalogPicker("Line", index: $lineIndex, titles: Self.lines)
            CatalogPicker("Style", index: $styleIndex, titles: Self.styles.map(\.0))
            CatalogPicker("Pattern", index: $patternIndex, titles: Self.patterns.map(\.0), menu: true).accessibilityIdentifier("demo.decorations.pattern")
            CatalogPicker("Color", selection: $color, options: CatalogSwatch.standard, menu: true) { $0 == .label ? "Text color" : $0.title }.accessibilityIdentifier("demo.decorations.color")
            Toggle("By word", isOn: $isByWord)
            CatalogReadout("Style raw value", value: "0x" + String(dec.rawValue, radix: 16), identifier: "state.decorations.rawValue")
            CatalogNote("CoreText ignores the byWord flag: the line still runs under the spaces between words. To skip spaces, put the attribute on each word instead.", systemImage: "info.circle")
        }
    }

    private static func reference() -> NSAttributedString {
        AttrBuilder.build(paragraph: makeParagraphStyle { $0.lineSpacing = 6 }) { b in
            @MainActor func row(_ name: String, _ extra: [NSAttributedString.Key: Any]) {
                if b.text.length > 0 {
                    b.add("\n")
                }
                b.add(name, extra: extra)
            }
            for s in styles {
                row("\(s.0) underline", [.underlineStyle: s.1.rawValue])
            }
            for p in patterns.dropFirst() {
                row("\(p.0) underline", [.underlineStyle: NSUnderlineStyle.single.union(p.1).rawValue])
            }
            row("Colored underline", [.underlineStyle: NSUnderlineStyle.thick.rawValue, .underlineColor: PlatformColor.systemPink])
            for s in styles {
                row("\(s.0) strikethrough", [.strikethroughStyle: s.1.rawValue])
            }
            row("Colored strikethrough", [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: PlatformColor.systemRed])
        }
    }
}

struct ShadowsPage: View {
    private static let swatches: [(String, PlatformColor)] = [("Black", .black), ("Blue", .systemBlue), ("Pink", .systemPink), ("Orange", .systemOrange)]

    @State private var offsetX = 3.0
    @State private var offsetY = 4.0
    @State private var blur = 2.0
    @State private var opacity = 0.7
    @State private var swatchIndex = 2

    var body: some View {
        let shadow = NSShadow()
        shadow.shadowOffset = CGSize(width: offsetX, height: offsetY)
        shadow.shadowBlurRadius = blur
        shadow.shadowColor = Self.swatches[swatchIndex].1.withAlphaComponent(opacity)

        return CatalogPageScaffold(.shadows) {
            TextLabel(attributedString: AttrBuilder.build { b in
                b.add("Long Shadows\n", font: .systemFont(ofSize: 40, weight: .black), extra: [.shadow: shadow])
                b.add("A shadow can also sit on ")
                b.add("a single run", font: .systemFont(ofSize: 17, weight: .semibold), color: .systemBlue, extra: [.shadow: shadow])
                b.add(" inside body text, while the words around it stay flat.")
            })
            .accessibilityIdentifier("demo.shadows.label")
        } controls: {
            CatalogSlider("Offset x", value: $offsetX, in: -10 ... 10, step: 0.5, format: CatalogUtil.points)
            CatalogSlider("Offset y", value: $offsetY, in: -10 ... 10, step: 0.5, format: CatalogUtil.points)
            CatalogSlider("Blur radius", value: $blur, in: 0 ... 12, step: 0.5, format: CatalogUtil.points)
            CatalogPicker("Color", index: $swatchIndex, titles: Self.swatches.map(\.0))
            CatalogSlider("Opacity", value: $opacity, in: 0.1 ... 1, step: 0.05) { "\(Int(($0 * 100).rounded())) %" }
            #if canImport(UIKit)
                CatalogNote("A positive y offset moves the shadow down, as NSShadow does in UIKit.", systemImage: "info.circle")
            #else
                CatalogNote("A positive y offset moves the shadow up, as NSShadow does in AppKit.", systemImage: "info.circle")
            #endif
            CatalogNote("The shadow does not change the measured size, so a large offset or blur near the edge of the label can be clipped.", systemImage: "exclamationmark.triangle")
        }
    }
}

struct BaselineOffsetPage: View {
    @State private var offset = 6.0
    @State private var scale = 0.6
    @State private var showsBaselines = true

    var body: some View {
        let specimen = Self.specimen(offset: offset, scale: scale, baselines: showsBaselines)
        CatalogPageScaffold(.baselineOffset) {
            VStack(alignment: .leading, spacing: 16) {
                TextLabel(attributedString: specimen).accessibilityIdentifier("demo.baselineOffset.specimen")
                Divider()
                TextLabel(attributedString: Self.examples(baselines: showsBaselines)).accessibilityIdentifier("demo.baselineOffset.examples")
            }
        } controls: {
            CatalogSlider("Offset", value: $offset, in: -10 ... 10, step: 0.5, format: CatalogUtil.points)
            CatalogSlider("Font scale of the shifted run", value: $scale, in: 0.4 ... 1, step: 0.05) { "× " + $0.formatted(.number.precision(.fractionLength(2))) }
            Toggle("Show baselines", isOn: $showsBaselines)
            ReadoutList([
                ("Specimen height", CatalogUtil.points(CatalogUtil.measure(specimen).height), "state.baselineOffset.height"),
                ("Height without offset", CatalogUtil.points(CatalogUtil.measure(Self.specimen(offset: 0, scale: scale, baselines: false)).height), "state.baselineOffset.baseHeight"),
            ])
            CatalogNote("A raised run that reaches above the line's ascent, or a lowered one that reaches below its descent, makes that line taller by the overshoot and pushes its neighbours apart. A small run that stays inside changes nothing: compare the two heights.")
        }
    }

    private static func specimen(offset: Double, scale: Double, baselines: Bool) -> NSAttributedString {
        addBaselines(if: baselines, to: AttrBuilder.build(size: 28) { b in
            b.add("Baseline ")
            b.add("shifted", font: .systemFont(ofSize: 28 * scale, weight: .semibold), color: .systemBlue, extra: [.baselineOffset: offset])
            b.add(" baseline\nand the line below it.")
        })
    }

    private static func examples(baselines: Bool) -> NSAttributedString {
        let small = PlatformFont.systemFont(ofSize: 19 * 0.6)
        return addBaselines(if: baselines, to: AttrBuilder.build(size: 19) { b in
            b.add("E = mc"); b.add("2", font: small, extra: [.baselineOffset: 7.6])
            b.add("   H"); b.add("2", font: small, extra: [.baselineOffset: -2.85])
            b.add("O   x"); b.add("n+1", font: small, extra: [.baselineOffset: 7.6])
            b.add("\nAs the footnote says"); b.add("1", font: small, color: .systemBlue, extra: [.baselineOffset: 7.6])
            b.add(", every claim needs a source"); b.add("2", font: small, color: .systemBlue, extra: [.baselineOffset: 7.6])
            b.add(".\nLitext ")
            b.add(" NEW ", font: .systemFont(ofSize: 10.45, weight: .bold), color: .white, extra: [.backgroundColor: PlatformColor.systemPink, .baselineOffset: 6.65, .kern: 0.5])
            b.add(" with a raised badge.")
        })
    }

    private static func addBaselines(if enabled: Bool, to text: NSAttributedString) -> NSAttributedString {
        guard enabled else { return text }
        let out = NSMutableAttributedString(attributedString: text)
        let rule = CGColor(red: 1, green: 0.23, blue: 0.19, alpha: 0.6)
        let action = TextLabel.LineDrawingAction { ctx, line, origin in
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.setStrokeColor(rule); ctx.setLineWidth(0.5); ctx.setLineDash(phase: 0, lengths: [3, 2])
            ctx.move(to: origin); ctx.addLine(to: CGPoint(x: origin.x + w, y: origin.y)); ctx.strokePath()
        }
        out.addAttribute(.litextLineDrawingAction, value: action, range: NSRange(location: 0, length: out.length))
        return out
    }
}

struct LineBreakingPage: View {
    private static let modes: [(String, NSLineBreakMode, String)] = [
        ("Word wrap", .byWordWrapping, "Lines break between words and after punctuation such as the slashes in the URL. A word longer than the whole line is split wherever it reaches the edge."),
        ("Char wrap", .byCharWrapping, "Lines break after whichever character reaches the edge, in the middle of words."),
        ("Clip", .byClipping, "Clipping does not wrap: each paragraph is set on one line that runs past the edge. The demo clips the label to its frame."),
        ("Truncate head", .byTruncatingHead, "Truncating modes do not wrap: CoreText sets each paragraph on one line and replaces what does not fit with an ellipsis at the head, the middle or the tail."),
        ("Truncate tail", .byTruncatingTail, "Truncating modes do not wrap: CoreText sets each paragraph on one line and replaces what does not fit with an ellipsis at the head, the middle or the tail."),
        ("Truncate middle", .byTruncatingMiddle, "Truncating modes do not wrap: CoreText sets each paragraph on one line and replaces what does not fit with an ellipsis at the head, the middle or the tail."),
    ]

    @State private var width = 220.0
    @State private var hyphenation = 0.0
    @State private var lineCap = 3.0
    @State private var modeIndex = 0
    @State private var usesDefaultHyphenation = false
    @State private var capsLines = false

    var body: some View {
        let style = makeParagraphStyle {
            $0.lineBreakMode = Self.modes[modeIndex].1; $0.hyphenationFactor = Float(hyphenation)
            $0.usesDefaultHyphenation = usesDefaultHyphenation; $0.paragraphSpacing = 8
        }
        let sample = NSAttributedString(
            string: "Hyphenation helps narrow columns with internationalization, incomprehensibilities and characteristically long words.\nA long URL has nowhere to break but its punctuation: https://example.com/a/very/long/path/that/cannot/wrap/at/a/space\nSupercalifragilisticexpialidocious is one unbreakable word.",
            attributes: [.font: PlatformFont.systemFont(ofSize: 17), .foregroundColor: PlatformColor.label, .paragraphStyle: style],
        )
        let cappedHeight: CGFloat? = capsLines ? {
            let layout = TextLabel.Layout(attributedString: sample)
            layout.containerSize = layout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            return layout.layoutLines.prefix(Int(lineCap)).last.map { layout.viewRect(fromLayoutRect: $0.rect).maxY.rounded(.up) } ?? 0
        }() : nil

        CatalogPageScaffold(.lineBreaking) {
            TextLabel(attributedString: sample)
                .frame(maxWidth: width, alignment: .leading).frame(height: cappedHeight, alignment: .top).clipped()
                .overlay(alignment: .trailing) { Rectangle().fill(Color.accentColor.opacity(0.6)).frame(width: 1) }
                .accessibilityIdentifier("demo.lineBreaking.label")
        } controls: {
            CatalogSlider("Width", value: $width, in: 60 ... 700, step: 1) { "\(Int($0)) pt" }
            CatalogPicker("Line break mode", index: $modeIndex, titles: Self.modes.map(\.0), menu: true).accessibilityIdentifier("demo.lineBreaking.mode")
            CatalogSlider("Hyphenation factor", value: $hyphenation, in: 0 ... 1, step: 0.05) { $0.formatted(.number.precision(.fractionLength(2))) }
            Toggle("Uses default hyphenation", isOn: $usesDefaultHyphenation)
            Toggle("Cap the height", isOn: $capsLines)
            if capsLines {
                CatalogSlider("Lines to show", value: $lineCap, in: 1 ... 8, step: 1) { "\(Int($0))" }
            }
            ReadoutList([
                ("Label width", "\(Int(width)) pt", "state.lineBreaking.width"),
                ("Lines laid out", "\(CatalogUtil.lineCount(sample, width: width))", "state.lineBreaking.lines"),
            ])
            CatalogNote(Self.modes[modeIndex].2, systemImage: "info.circle")
            CatalogNote("CoreText, which Litext lays out with, does not hyphenate: the hyphenation factor and the default hyphenation switch leave the lines as they are. Soft hyphens (U+00AD) in the string do allow a break, but no hyphen is drawn there.", systemImage: "exclamationmark.triangle")
            CatalogNote("Litext has no numberOfLines. Cap the height with a frame instead: only the lines that fit whole are laid out and drawn, with no ellipsis on the last one. For an ellipsis there, shorten the string yourself or draw that line in a TextLabel.Layout subclass.", systemImage: "exclamationmark.triangle")
        }
    }
}
