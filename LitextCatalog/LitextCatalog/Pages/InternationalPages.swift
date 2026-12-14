import CoreText
import Litext
import Observation
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

struct CJKPage: View {
    private static let samples: [(String, String, String)] = [
        ("简体中文", "zh-Hans", "春眠不觉晓，处处闻啼鸟。夜来风雨声，花落知多少。这一段还夹着 Litext 与 CoreText 两个英文词和数字 2025。"),
        ("繁體中文", "zh-Hant", "床前明月光，疑是地上霜。舉頭望明月，低頭思故鄉。標點符號「」與『』不會出現在行首或行尾的錯誤位置。"),
        ("日本語", "ja", "「吾輩は猫である。名前はまだ無い。」どこで生れたかとんと見当がつかぬ。ちょっとキャッシュをクリアしてください。"),
        ("한국어", "ko", "모든 사람은 태어날 때부터 자유로우며 그 존엄과 권리에 있어 동등하다. 한국어는 낱말 사이를 띄어 쓰므로 공백에서 줄이 바뀝니다."),
    ]

    @State private var width = 720.0
    @State private var fontSize = 17.0
    @State private var tagsLanguages = true
    @State private var selected = ""

    var body: some View {
        CatalogPageScaffold(.cjk) {
            VStack(alignment: .leading, spacing: 10) {
                TextLabel(attributedString: Self.makeText(fontSize: fontSize, tags: tagsLanguages))
                    .selectable().onSelectionChange { selected = $0 ?? "" }
                    .frame(maxWidth: width, alignment: .leading)
                    .overlay(alignment: .trailing) { Rectangle().fill(Color.accentColor.opacity(0.35)).frame(width: 1) }
                    .accessibilityIdentifier("demo.cjk.label")
                CatalogNote("Closing marks such as 。、」 never start a line and opening marks such as 「 never end one: CoreText follows the Unicode line breaking rules (UAX #14). Narrow the width to watch.")
            }
        } controls: {
            CatalogSlider("Maximum width", value: $width, in: 120 ... 720, step: 4) { "\(Int($0)) pt" }
            CatalogSlider("Font size", value: $fontSize, in: 12 ... 30, step: 1) { "\(Int($0)) pt" }
            Toggle("Tag each paragraph with its language", isOn: $tagsLanguages)
            ReadoutList([
                ("Selected text", selected.isEmpty ? "none" : selected, "state.cjk.selectedText"),
                ("Characters / UTF-16", selected.isEmpty ? "none" : "\(selected.count) / \(selected.utf16.count)", "state.cjk.counts"),
            ])
        }
    }

    private static func makeText(fontSize: CGFloat, tags: Bool) -> NSAttributedString {
        let langKey = NSAttributedString.Key(kCTLanguageAttributeName as String)
        let bodyPara = makeParagraphStyle { $0.paragraphSpacing = fontSize * 0.6; $0.lineSpacing = fontSize * 0.2 }
        let capPara = makeParagraphStyle { $0.paragraphSpacing = 2 }
        let capFont = PlatformFont.systemFont(ofSize: max(fontSize - 5, 10), weight: .semibold)
        return AttrBuilder.build(size: fontSize, paragraph: bodyPara) { b in
            for (cap, lang, text) in samples {
                b.add(cap + "\n", font: capFont, color: .secondaryLabel, extra: [.paragraphStyle: capPara])
                b.add(text + "\n", extra: tags ? [langKey: lang] : [:])
            }
            b.add("Han unification: the same five code points, shaped per language\n", font: capFont, color: .secondaryLabel, extra: [.paragraphStyle: capPara])
            for (i, lang) in ["zh-Hans", "zh-Hant", "ja", "ko"].enumerated() {
                b.add("直骨角次返", font: .systemFont(ofSize: fontSize * 1.4), extra: tags ? [langKey: lang] : [:])
                b.add(" \(lang)\(i == 3 ? "" : "   ")", font: capFont, color: .secondaryLabel)
            }
        }
    }
}

struct BidiPage: View {
    @State private var events = CatalogLabelEvents()
    @State private var directionIndex = 0
    @State private var alignmentIndex = 4

    var body: some View {
        CatalogPageScaffold(.bidi) {
            VStack(alignment: .leading, spacing: 10) {
                PlatformViewHost.label { label in
                    events.label = label; label.delegate = events; label.isSelectable = true
                    let style = makeParagraphStyle {
                        $0.baseWritingDirection = ParagraphStylePage.directions[directionIndex].1
                        $0.alignment = ParagraphStylePage.alignments[alignmentIndex].1
                        $0.paragraphSpacing = 10
                    }
                    label.attributedText = NSAttributedString(
                        string: "LTR שלום عربى 123\nעברית נכתבת מימין לשמאל, אבל מספרים כמו 2025 ו־3.14 נשארים משמאל לימין.\nالعربية تُكتب من اليمين إلى اليسار، والحروف تتصل ببعضها: مرحبا بالعالم ١٢٣.\nEnglish with an embedded quote: he said “שלום עולם” and left at 10:30.\nArabic price السعر: 45.99 USD (ضريبة 5٪) in an English sentence.",
                        attributes: [.font: PlatformFont.systemFont(ofSize: 18), .foregroundColor: PlatformColor.label, .paragraphStyle: style],
                    )
                }
                .accessibilityIdentifier("demo.bidi.label")
                CatalogNote("Selection ranges are logical: a range that crosses from Hebrew into English and the digits is one storage range, drawn as several visual pieces.")
            }
        } controls: {
            CatalogPicker("baseWritingDirection", index: $directionIndex, titles: ["Natural", "LTR", "RTL"])
            CatalogPicker("alignment", index: $alignmentIndex, titles: ParagraphStylePage.alignments.map(\.0))
            HStack {
                Button("Select the mixed line") { events.select(containing: "LTR", line: true) }.accessibilityIdentifier("demo.bidi.selectMixed")
                Button("Clear") { events.label?.clearSelection() }
            }
            .buttonStyle(.bordered)
            ReadoutList([
                ("selectionRange", events.selectionRange, "state.bidi.range"),
                ("Selected text", events.quotedSelection, "state.bidi.text"),
                ("Visual pieces", events.pieces, "state.bidi.pieces"),
            ])
        }
    }
}

struct EmojiPage: View {
    private static let lines: [(String, String)] = [
        ("ZWJ sequences", "👨‍👩‍👧‍👦 👩‍👩‍👦 🧑‍🧑‍🧒 👩🏽‍🔬 🧑🏿‍🚀 🐻‍❄️ ❤️‍🔥"),
        ("Flags", "🇯🇵 🇨🇭 🇧🇷 🇰🇷 🏳️‍🌈 🏴‍☠️ 🏴󠁧󠁢󠁳󠁣󠁴󠁿"),
        ("Skin tones", "👋 👋🏻 👋🏼 👋🏽 👋🏾 👋🏿 🤝🏻 🫱🏼‍🫲🏿"),
        ("Keycaps", "1️⃣ 2️⃣ #️⃣ *️⃣ 🔟"),
        ("Presentation selectors", "☺︎ ☺️ ❤︎ ❤️ ✈︎ ✈️ ↔︎ ↔️"),
    ]

    @State private var model = HitProbeModel()
    @State private var fontSize = 22.0
    @State private var text = Self.makeText(fontSize: 22)
    @State private var selection = CatalogLabelEvents()

    var body: some View {
        CatalogPageScaffold(.emoji) {
            VStack(alignment: .leading, spacing: 10) {
                PlatformViewHost<HitProbeLabel>.label(make: {
                    let l = HitProbeLabel()
                    l.showsRegionRects = false
                    l.initialProbeIndex = (Self.makeText(fontSize: 22).string as NSString).range(of: "👨‍👩‍👧‍👦").location
                    return l
                }, update: { label in
                    let model = model
                    label.onResult = {
                        if model.result != $0 {
                            model.result = $0
                        }
                    }
                    selection.label = label; label.delegate = selection; label.isSelectable = true
                    label.attributedText = text
                })
                .onChange(of: fontSize) { _, size in text = Self.makeText(fontSize: size) }
                .accessibilityIdentifier("demo.emoji.label")
                #if os(macOS)
                    CatalogNote("Move the pointer over an emoji to see the character the label finds; drag to select.", systemImage: "hand.point.up.left")
                #elseif os(tvOS)
                    CatalogNote("tvOS has no pointer over the text; the readouts show the family emoji the probe starts on.", systemImage: "hand.point.up.left")
                #else
                    CatalogNote("Touch an emoji (or hover with a trackpad) to see the character the label finds; touch and hold to select.", systemImage: "hand.point.up.left")
                #endif
                CatalogNote("Emoji bitmaps can draw a little outside the typographic bounds the label sizes its lines from, so their edges may clip at the top or bottom of the label. This is a known limitation.", systemImage: "exclamationmark.triangle")
            }
        } controls: {
            CatalogSlider("Font size", value: $fontSize, in: 13 ... 48, step: 1) { "\(Int($0)) pt" }
            let r = model.result
            ReadoutList([
                ("Character", r?.clusterText ?? "none", "state.emoji.character"),
                ("characterIndex(at:)", HitProbeResult.describe(r?.characterIndex), "state.emoji.index"),
                ("UTF-16 range", HitProbeResult.describe(r?.clusterRange), "state.emoji.range"),
                ("Scalars", HitProbeResult.scalars(of: r?.clusterText), "state.emoji.scalars"),
                ("Selected", selection.quotedSelection, "state.emoji.selected"),
                ("Selected: Characters / UTF-16", selection.charUTF16, "state.emoji.selectedCounts"),
            ])
        }
    }

    private static func makeText(fontSize: CGFloat) -> NSAttributedString {
        let capFont = PlatformFont.systemFont(ofSize: max(fontSize * 0.6, 11), weight: .semibold)
        return AttrBuilder.build(size: fontSize, paragraph: makeParagraphStyle { $0.paragraphSpacing = fontSize * 0.35 }) { b in
            for (cap, emoji) in lines {
                b.add(cap + "  ", font: capFont, color: .secondaryLabel); b.add(emoji + "\n")
            }
            b.add("Mixed sizes  ", font: capFont, color: .secondaryLabel)
            for (scale, frag) in [(0.6, "small 🌱 "), (1.0, "body 🌿 "), (1.6, "large 🌳")] {
                b.add(frag, font: .systemFont(ofSize: (fontSize * scale).rounded()))
            }
        }
    }
}

struct CombiningMarksPage: View {
    private static let normalizations: [(String, (String) -> String)] = [
        ("As typed", { $0 }), ("NFC", \.precomposedStringWithCanonicalMapping), ("NFD", \.decomposedStringWithCanonicalMapping),
    ]
    private static let rawSample = "Café, cafe\u{301}, naïve, Ångström, A\u{30A}ngstro\u{308}m\nStacked: e\u{301}\u{302}\u{304} o\u{308}\u{303} Z\u{351}\u{354}a\u{306}\u{317}l\u{35B}\u{30C}g\u{30C}\u{316}o\u{350}\u{325}\nTiếng Việt: Người ở đâu? Phở bò, bánh mì, cà phê sữa đá.\nไทย: น้ำที่นี่ใสมาก กุ้งก้ามกราม\nहिन्दी: नमस्ते, क्षत्रिय, द्वारा, श्रृंखला\nHebrew points: בְּרֵאשִׁית בָּרָא"

    @State private var events = CatalogLabelEvents()
    @State private var normIndex = 0
    @State private var fontSize = 22.0

    var body: some View {
        let text = NSAttributedString(
            string: Self.normalizations[normIndex].1(Self.rawSample),
            attributes: [.font: PlatformFont.systemFont(ofSize: fontSize), .foregroundColor: PlatformColor.label, .paragraphStyle: makeParagraphStyle { $0.paragraphSpacing = fontSize * 0.4 }],
        )
        CatalogPageScaffold(.combiningMarks) {
            VStack(alignment: .leading, spacing: 10) {
                PlatformViewHost.label { label in
                    events.label = label; label.delegate = events; label.isSelectable = true; label.attributedText = text
                }
                .accessibilityIdentifier("demo.combiningMarks.label")
                CatalogNote("Marks that stack far above or below their letter can reach outside the line box and be clipped at the label's edges: sizes come from typographic bounds, as with UILabel.")
            }
        } controls: {
            CatalogPicker("Normalization", index: $normIndex, titles: Self.normalizations.map(\.0))
            CatalogSlider("Font size", value: $fontSize, in: 14 ... 40, step: 1) { "\(Int($0)) pt" }
            CatalogReadout("Whole text: Characters / scalars / UTF-16", value: "\(text.string.count) / \(text.string.unicodeScalars.count) / \(text.length)", identifier: "state.combiningMarks.totals")
            HStack {
                Button("Select “Ångström”") { events.select(containing: "ngstr", line: false) }.accessibilityIdentifier("demo.combiningMarks.selectWord")
                Button("Clear") { events.label?.clearSelection() }
            }
            .buttonStyle(.bordered)
            ReadoutList([
                ("selectionRange", events.selectionRange, "state.combiningMarks.range"),
                ("Selected text", events.quotedSelection, "state.combiningMarks.text"),
                ("Characters / scalars / UTF-16", events.counts, "state.combiningMarks.counts"),
            ])
        }
    }
}

struct VerticalMetricsPage: View {
    struct Summary: Equatable { var count = 0; var tallest = "none", shortest = "none"; var totalHeight: CGFloat = 0 }
    @Observable final class MetricsModel { var summary = Summary() }

    @State private var fontSize = 20.0
    @State private var showsBoxes = true
    @State private var showsBaselines = true
    @State private var metrics = MetricsModel()

    var body: some View {
        let text = AttrBuilder.build(size: fontSize) { b in
            b.add("Latin: Ag Éÿ Ŝ ĝ jpqy\nThai: ปฏิ ฎฐ ญู ฤๅ ผู้ใหญ่\nTibetan: བོད་ཡིག་ སྐྱེས་ བསྒྲུབས་\nBurmese: မြန်မာဘာသာ ကြွေ\nArabic: بِسْمِ ٱللَّٰهِ ٱلرَّحْمَٰنِ\nVietnamese: Ỗ Ặ Ừ ỹ ặ\n")
            for (scale, frag) in [(0.6, "small "), (1.7, "BIG "), (1.0, "body "), (0.8, "x²")] {
                b.add(frag, font: .systemFont(ofSize: (fontSize * scale).rounded()))
            }
        }
        CatalogPageScaffold(.verticalMetrics) {
            VStack(alignment: .leading, spacing: 10) {
                PlatformViewHost<OverlayLabelView>.label { label in
                    let (boxes, baselines, model) = (showsBoxes, showsBaselines, metrics)
                    label.overlay = { label, ctx in
                        let lines = label.layoutLines
                        for line in lines {
                            if boxes {
                                OverlayPainter.stroke(label.viewRect(fromLayoutRect: line.rect), color: .systemBlue, in: ctx, fillAlpha: 0.06)
                            }
                            if baselines {
                                let seg = label.baselineSegment(of: line)
                                OverlayPainter.line(from: seg.start, to: CGPoint(x: max(seg.end.x, label.bounds.width), y: seg.end.y), color: .systemRed, in: ctx, width: 0.5, dash: [3, 2])
                            }
                        }
                        let desc: (TextLabel.LayoutLine) -> String = { line in
                            let s = (label.attributedText.string as NSString).substring(with: line.stringRange)
                            let name = (s.split(separator: ":").first.map(String.init) ?? s).trimmingCharacters(in: .whitespacesAndNewlines)
                            return "\(name.prefix(14)) \(String(format: "%.1f", line.rect.height)) pt"
                        }
                        let summary = Summary(
                            count: lines.count,
                            tallest: lines.max { $0.rect.height < $1.rect.height }.map(desc) ?? "none",
                            shortest: lines.min { $0.rect.height < $1.rect.height }.map(desc) ?? "none",
                            totalHeight: lines.map { label.viewRect(fromLayoutRect: $0.rect).maxY }.max() ?? 0,
                        )
                        DispatchQueue.main.async {
                            if model.summary != summary {
                                model.summary = summary
                            }
                        }
                    }
                    label.attributedText = text; label.setNeedsTextDisplay()
                }
                .accessibilityIdentifier("demo.verticalMetrics.label")
                CatalogNote("Line sizes come from typographic bounds, the way UILabel computes them. Glyph ink that reaches outside them, such as Tibetan stacks or Arabic marks, can be clipped at the label's top and bottom. This is a known, accepted limitation.", systemImage: "exclamationmark.triangle")
            }
        } controls: {
            Toggle("Line boxes (layoutLines[i].rect)", isOn: $showsBoxes)
            Toggle("Baselines (baselineOrigin)", isOn: $showsBaselines)
            CatalogSlider("Font size", value: $fontSize, in: 12 ... 36, step: 1) { "\(Int($0)) pt" }
            ReadoutList([
                ("Lines", "\(metrics.summary.count)", "state.verticalMetrics.lines"),
                ("Tallest line", metrics.summary.tallest, "state.verticalMetrics.tallest"),
                ("Shortest line", metrics.summary.shortest, "state.verticalMetrics.shortest"),
                ("Label height", "\(Int(metrics.summary.totalHeight.rounded(.up))) pt", "state.verticalMetrics.height"),
            ])
        }
    }
}
