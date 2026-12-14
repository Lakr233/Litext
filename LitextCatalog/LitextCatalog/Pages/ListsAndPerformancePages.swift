import CoreText
import Litext
import Observation
import QuartzCore
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

// MARK: - Showcase Document

struct ShowcaseDocumentPage: View {
    struct Theme: Equatable {
        var fontSize = 16.0, lineSpacing = 5.0
        var isSelectable = true
        var textSwatch = CatalogSwatch.label
        var selectionColorIndex = 0
        static let selectionColors: [(String, PlatformColor?)] = [
            ("Default", nil), ("Blue", PlatformColor.systemBlue.withAlphaComponent(0.2)),
            ("Green", PlatformColor.systemGreen.withAlphaComponent(0.2)),
            ("Yellow", PlatformColor.systemYellow.withAlphaComponent(0.3)),
            ("Pink", PlatformColor.systemPink.withAlphaComponent(0.2)),
        ]
    }

    @State private var theme = Theme()
    @State private var document = Self.makeDocument(theme: Theme())
    @State private var lastTappedURL = ""
    @State private var lastSelectedText = ""
    @State private var showLinkAlert = false
    @State private var showSettings = false
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    var body: some View {
        CatalogFillScaffold(.showcaseDocument) {
            ScrollView {
                TextLabel(attributedString: document)
                    .selectable(theme.isSelectable)
                    .selectionBackgroundColor(Theme.selectionColors[theme.selectionColorIndex].1)
                    .onTapLink { lastTappedURL = $0.absoluteString; showLinkAlert = true }
                    .onSelectionChange { lastSelectedText = $0 ?? "" }
                    .accessibilityIdentifier("demo.document")
                    .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity)
                    .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 32)
            }
            #if !os(tvOS)
            .toolbar { ToolbarItem(placement: .primaryAction) { settingsButton } }
            #endif
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "link").foregroundStyle(.secondary)
                    Text(lastTappedURL.isEmpty ? "none" : lastTappedURL).lineLimit(1).truncationMode(.middle).accessibilityIdentifier("state.lastTappedURL")
                    Divider().frame(height: 12)
                    Image(systemName: "selection.pin.in.out").foregroundStyle(.secondary)
                    Text(lastSelectedText.isEmpty ? "none" : lastSelectedText).lineLimit(1).truncationMode(.tail).accessibilityIdentifier("state.selectedText")
                    Spacer(minLength: 0)
                }
                .font(.caption).padding(.horizontal, 20).padding(.vertical, 8).catalogBarBackground()
            }
            .onChange(of: theme) { _, t in document = Self.makeDocument(theme: t) }
            .alert("Link Tapped", isPresented: $showLinkAlert) { Button("OK", role: .cancel) {} } message: { Text(lastTappedURL) }
        }
    }

    #if !os(tvOS)
        private var settingsButton: some View {
            Button { showSettings.toggle() } label: { Image(systemName: "textformat.size") }.accessibilityIdentifier("demo.settings")
            #if os(iOS)
                .popover(isPresented: Binding(get: { showSettings && horizontalSizeClass != .compact }, set: { showSettings = $0 })) { settingsPanel }
                .sheet(isPresented: Binding(get: { showSettings && horizontalSizeClass == .compact }, set: { showSettings = $0 })) {
                    settingsPanel.presentationDetents([.medium]).presentationDragIndicator(.visible)
                }
            #else
                .popover(isPresented: $showSettings) { settingsPanel }
            #endif
        }

        private var settingsPanel: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text("Appearance").font(.headline)
                CatalogSlider("Font Size", value: $theme.fontSize, in: 12 ... 28, step: 1) { "\(Int($0)) pt" }
                CatalogSlider("Line Spacing", value: $theme.lineSpacing, in: 0 ... 16, step: 1) { "\(Int($0)) pt" }
                CatalogPicker("Text Color", selection: $theme.textSwatch, options: [.label, .blue, .green, .orange, .purple], menu: true) { $0 == .label ? "Default" : $0.title }
                CatalogPicker("Selection Color", index: $theme.selectionColorIndex, titles: Theme.selectionColors.map(\.0), menu: true)
                Toggle("Selectable", isOn: $theme.isSelectable)
                Button("Reset to Defaults") { theme = Theme() }.buttonStyle(.bordered).frame(maxWidth: .infinity)
            }
            .padding(20).frame(minWidth: 300, idealWidth: 320)
        }
    #endif

    private static func makeDocument(theme: Theme) -> NSAttributedString {
        let size = theme.fontSize, color = theme.textSwatch.color
        let para: (CGFloat, CGFloat) -> NSParagraphStyle = { before, after in makeParagraphStyle { $0.lineSpacing = theme.lineSpacing; $0.paragraphSpacingBefore = before; $0.paragraphSpacing = after } }
        let boldFont = PlatformFont.boldSystemFont(ofSize: size), italicFont = PlatformFont.catalogFont(ofSize: size, italic: true), headingFont = PlatformFont.boldSystemFont(ofSize: max(11, size - 3))
        let linkedURL = URL(string: "https://example.com/linked-attachment")!

        func nested(_ text: NSAttributedString, id: String, link: URL?) -> NSAttributedString {
            let label = TextLabelView(attributedText: text)
            label.isSelectable = true; label.delegate = NestedLabelForwarder.shared
            let s = label.intrinsicContentSize
            label.frame = CGRect(x: 8, y: 8, width: s.width, height: s.height)
            let boxSize = CGSize(width: s.width + 16, height: s.height + 16)
            #if canImport(UIKit)
                let box = UIView(frame: CGRect(origin: .zero, size: boxSize))
                box.backgroundColor = .systemBlue.withAlphaComponent(0.12); box.layer.cornerRadius = 8
                box.isAccessibilityElement = true; box.accessibilityIdentifier = id
            #else
                let box = NSView(frame: CGRect(origin: .zero, size: boxSize))
                box.wantsLayer = true; box.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.12).cgColor
                box.layer?.cornerRadius = 8; box.setAccessibilityIdentifier(id)
            #endif
            box.addSubview(label)
            return TextLabel.Attachment(size: boxSize, view: box).attributedString(attributes: link.map { [.link: $0, .foregroundColor: PlatformColor.link] } ?? [:])
        }

        let inlineText = AttrBuilder.build(size: 12, weight: .bold) { $0.add("Nested Litext\n"); $0.add("drag to select me", font: .systemFont(ofSize: 11), color: .secondaryLabel) }
        let linkedText = NSAttributedString(string: "nested link ↗", attributes: [.font: PlatformFont.boldSystemFont(ofSize: 12), .foregroundColor: PlatformColor.link, .link: linkedURL])

        return AttrBuilder.build(size: size, color: color, paragraph: para(0, 6)) { b in
            @MainActor func heading(_ s: String) {
                b.add(s + "\n", font: headingFont, color: .secondaryLabel, extra: [.paragraphStyle: para(18, 4)])
            }
            b.add("Litext\n", font: .boldSystemFont(ofSize: size * 2.2), extra: [.paragraphStyle: para(0, 2)])
            b.link("github.com/Lakr233/Litext ↗\n", url: "https://github.com/Lakr233/Litext", color: .link)
            b.add("High-performance rich text, drawn with CoreText on every Apple platform.\n", color: .secondaryLabel, extra: [.paragraphStyle: para(0, 10)])
            heading("RICH STYLES")
            b.add("Mix "); b.add("bold", font: boldFont); b.add(", "); b.add("italic", font: italicFont)
            b.add(", "); b.add("colored", color: .systemRed); b.add(", "); b.add("underlined", extra: [.underlineStyle: NSUnderlineStyle.single.rawValue])
            b.add(", and "); b.add("struck-through", extra: [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: color])
            b.add(" runs freely, or drop into "); b.add("monospaced code", font: .monospacedSystemFont(ofSize: size - 1, weight: .regular), color: .systemPink); b.add(" inline.\n")
            heading("LINKS")
            b.add("Tap "); b.link("GitHub", url: "https://github.com", color: .link); b.add(" or the ")
            b.link("Apple ", url: "https://developer.apple.com", font: boldFont, color: .systemBlue)
            b.link("Developer", url: "https://developer.apple.com", font: italicFont, color: .systemPurple, extra: [.underlineStyle: NSUnderlineStyle.single.rawValue])
            b.add(" link. On macOS, hovering shows a pointing hand and right-click offers Open / Copy.\n")
            heading("INLINE ATTACHMENTS")
            b.add("Even Litext nests inside Litext: "); b.text.append(nested(inlineText, id: "demo.attachment.inline.view", link: nil))
            b.add(" is a selectable nested label, while "); b.text.append(nested(linkedText, id: "demo.attachment.linked.view", link: linkedURL))
            b.add(" opens a link when activated.\n"); b.text.append(nested(linkedText, id: "demo.attachment.linked.view", link: linkedURL)); b.add("\n")
            heading("BIDIRECTIONAL TEXT")
            b.add("English שלום عربى 123 mixed-direction text lays out, hit-tests, and selects correctly.\n")
            heading("CUSTOM DRAWING")
            let underlineAction = TextLabel.LineDrawingAction { ctx, line, origin in
                var d: CGFloat = 0; let w = CGFloat(CTLineGetTypographicBounds(line, nil, &d, nil))
                ctx.setStrokeColor(PlatformColor.systemGreen.cgColor); ctx.setLineWidth(1)
                ctx.move(to: CGPoint(x: origin.x, y: origin.y - d - 2)); ctx.addLine(to: CGPoint(x: origin.x + w, y: origin.y - d - 2)); ctx.strokePath()
            }
            b.add("A line-drawing callback paints this green underline straight into the CoreText context.\n", extra: [.litextLineDrawingAction: underlineAction])
            heading("SELECTION")
            b.add("Try selecting this paragraph. On iOS, drag the selection handles; on macOS, click and drag, double-click for a word, triple-click for a line, then copy with ⌘C or select everything with ⌘A.\n")
            b.add("Litext is built for text-heavy interfaces — chat transcripts, articles, and documentation — where CoreText keeps scrolling smooth no matter how much rich content is on screen.\n")
            b.add("Rendered with CoreText — no TextKit involved. Even the inline boxes above are nested TextLabelViews.", font: .systemFont(ofSize: max(10, size - 4)), color: .secondaryLabel, extra: [.paragraphStyle: para(20, 6)])
        }
    }
}

private final class NestedLabelForwarder: NSObject, TextLabelViewDelegate {
    static let shared = NestedLabelForwarder()
    func textLabelView(_ l: TextLabelView, didTapHighlightRegion r: TextLabel.HighlightRegion, at pt: CGPoint) {
        enclosing(l)?.delegate?.textLabelView(l, didTapHighlightRegion: r, at: pt)
    }

    func textLabelView(_ l: TextLabelView, didChangeSelection s: NSRange?) {
        enclosing(l)?.delegate?.textLabelView(l, didChangeSelection: s)
    }

    private func enclosing(_ l: TextLabelView) -> TextLabelView? {
        var v = l.superview; while let c = v {
            if let o = c as? TextLabelView {
                return o
            }; v = c.superview
        }; return nil
    }
}

// MARK: - Selection Across Cells

struct SelectionTablePage: View {
    private static let rows: [[String]] = [
        ["Feature", "Status", "Comment"], ["Bold", "✅", "N/A"], ["Italic", "✅", "---"], ["Code", "✅", "1145141919810"],
        ["Cross-cell selection", "✅", "Drag from one cell into another, or move a handle across cells."],
        ["Covered menu", "✅", "Open the sheet: the table's menu never shows over it."],
    ]

    @State private var selectedText = ""
    @State private var showSheet = false

    var body: some View {
        CatalogFillScaffold(.selectionTable) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Every cell is its own TextLabelView. The cells share one TextSelectionGroup, listed row by row, so a selection runs across cells in reading order. Copied text puts a tab between cells and a line break between rows.")
                        .font(.callout).foregroundStyle(.secondary)
                    tableHost { selectedText = $0 ?? "" }.accessibilityIdentifier("demo.table")
                    #if !os(tvOS)
                        Button("Open a Sheet over the Table") { showSheet = true }.buttonStyle(.bordered)
                    #endif
                }
                .frame(maxWidth: 720, alignment: .leading).frame(maxWidth: .infinity).padding(20)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "selection.pin.in.out").foregroundStyle(.secondary)
                    Text(selectedText.isEmpty ? "none" : selectedText.replacingOccurrences(of: "\t", with: " → "))
                        .lineLimit(2).truncationMode(.tail).accessibilityIdentifier("state.tableSelection")
                    Spacer(minLength: 0)
                }
                .font(.caption).padding(.horizontal, 20).padding(.vertical, 8).catalogBarBackground()
            }
            #if !os(tvOS)
            .sheet(isPresented: $showSheet) {
                NavigationStack {
                    ScrollView { tableHost { _ in }.padding(20) }
                        .navigationTitle("Sheet").toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSheet = false } } }
                }
                #if os(macOS)
                .frame(minWidth: 480, minHeight: 360)
                #endif
            }
            #endif
        }
    }

    private func tableHost(onChange: @escaping (String?) -> Void) -> some View {
        PlatformViewHost(
            make: { TableGridView(rows: Self.rows) },
            update: { $0.onSelectionChange = onChange },
            fittingSize: { view, p in
                guard let w = p.width, w.isFinite, w > 0 else { return nil }
                return CGSize(width: w, height: view.height(forWidth: w))
            },
        )
    }
}

final class TableGridView: PlatformView, TextSelectionGroupDelegate {
    private let rows: [[String]], cells: [[TextLabelView]], group = TextSelectionGroup(), gridLayer = CAShapeLayer(), headerLayer = CAShapeLayer()
    private var positions: [ObjectIdentifier: (row: Int, col: Int)] = [:]
    private let pad: CGFloat = 12
    var onSelectionChange: ((String?) -> Void)?

    init(rows: [[String]]) {
        self.rows = rows
        cells = rows.enumerated().map { r, row in
            row.map {
                let l = TextLabelView(attributedText: NSAttributedString(string: $0, attributes: [.font: r == 0 ? PlatformFont.boldSystemFont(ofSize: 16) : PlatformFont.systemFont(ofSize: 16), .foregroundColor: PlatformColor.label]))
                l.isSelectable = true; return l
            }
        }
        super.init(frame: .zero)
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            wantsLayer = true; let host = layer!
        #else
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.updateColors() }
            let host = layer
        #endif
        host.addSublayer(headerLayer); host.addSublayer(gridLayer)
        for (r, row) in cells.enumerated() {
            for (c, l) in row.enumerated() {
                positions[ObjectIdentifier(l)] = (r, c); addSubview(l)
            }
        }
        group.labels = cells.flatMap(\.self)
        group.separator = { [weak self] a, b in
            guard let self, let lhs = positions[ObjectIdentifier(a)], let rhs = positions[ObjectIdentifier(b)] else { return "\n" }
            return lhs.row == rhs.row ? "\t" : "\n"
        }
        group.delegate = self; updateColors()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    private var colCount: Int {
        rows.map(\.count).max() ?? 0
    }

    private func colWidth(_ w: CGFloat) -> CGFloat {
        colCount > 0 ? (w / CGFloat(colCount)).rounded(.down) : 0
    }

    private func rowHeights(_ w: CGFloat) -> [CGFloat] {
        let tw = max(colWidth(w) - pad * 2, 1)
        return cells.map { row in ((row.map { $0.preferredMaxLayoutWidth = tw; return $0.intrinsicContentSize.height }.max() ?? 0) + pad * 2).rounded(.up) }
    }

    func height(forWidth w: CGFloat) -> CGFloat {
        rowHeights(w).reduce(0, +)
    }

    #if canImport(UIKit)
        override func layoutSubviews() {
            super.layoutSubviews(); layoutGrid()
        }
    #else
        override var isFlipped: Bool {
            true
        }

        override func layout() {
            super.layout(); layoutGrid()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance(); updateColors()
        }
    #endif

    private func layoutGrid() {
        let w = bounds.width, cw = colWidth(w), heights = rowHeights(w), tw = max(cw - pad * 2, 1)
        var y: CGFloat = 0; let lines = CGMutablePath()
        for (r, row) in cells.enumerated() {
            for (c, l) in row.enumerated() {
                l.frame = CGRect(x: CGFloat(c) * cw + pad, y: y + pad, width: tw, height: heights[r] - pad * 2)
            }
            y += heights[r]
            if r < cells.count - 1 {
                lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: w, y: y))
            }
        }
        for c in 1 ..< max(colCount, 1) {
            let x = CGFloat(c) * cw; lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x, y: y))
        }
        let outline = CGPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: max(w - 1, 0), height: max(y - 1, 0)), cornerWidth: 10, cornerHeight: 10, transform: nil)
        lines.addPath(outline)

        CATransaction.begin(); CATransaction.setDisableActions(true)
        gridLayer.frame = bounds; gridLayer.path = lines; gridLayer.fillColor = nil; gridLayer.lineWidth = 1
        headerLayer.frame = bounds; headerLayer.path = CGPath(rect: CGRect(x: 0, y: 0, width: w, height: heights.first ?? 0), transform: nil)
        let mask = CAShapeLayer(); mask.path = outline; headerLayer.mask = mask
        CATransaction.commit()
    }

    private func updateColors() {
        #if canImport(UIKit)
            let sep = PlatformColor.separator.resolvedColor(with: traitCollection)
            #if os(tvOS)
                let hdr = PlatformColor.systemGray.withAlphaComponent(0.2)
            #else
                let hdr = PlatformColor.secondarySystemFill.resolvedColor(with: traitCollection)
            #endif
        #else
            var sep = NSColor.separatorColor, hdr = NSColor.quaternaryLabelColor
            effectiveAppearance.performAsCurrentDrawingAppearance {
                sep = NSColor(cgColor: NSColor.separatorColor.cgColor) ?? sep
                hdr = NSColor(cgColor: NSColor.quaternaryLabelColor.cgColor) ?? hdr
            }
        #endif
        gridLayer.strokeColor = sep.cgColor; headerLayer.fillColor = hdr.cgColor
    }

    func textSelectionGroupDidChangeSelection(_ g: TextSelectionGroup) {
        onSelectionChange?(g.selectedPlainText())
    }

    private func selectionAsMarkdown() -> String {
        var byRow: [Int: [Int: String]] = [:]
        for seg in group.selectedSegments {
            guard let pos = positions[ObjectIdentifier(seg.label)] else { continue }
            byRow[pos.row, default: [:]][pos.col] = (seg.label.attributedText.string as NSString).substring(with: seg.range).replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
        }
        let cols = byRow.values.flatMap(\.keys)
        guard let first = cols.min(), let last = cols.max() else { return "" }
        var lines = byRow.keys.sorted().map { r in "| " + (first ... last).map { byRow[r]?[$0] ?? "" }.joined(separator: " | ") + " |" }
        lines.insert("|" + String(repeating: " --- |", count: last - first + 1), at: min(1, lines.count))
        return lines.joined(separator: "\n")
    }

    #if os(iOS) || os(visionOS)
        func textSelectionGroup(_: TextSelectionGroup, editMenuForSuggestedActions suggested: [UIMenuElement]) -> UIMenu? {
            UIMenu(children: suggested + [UIAction(title: "Copy as Markdown", image: UIImage(systemName: "tablecells")) { [weak self] _ in
                if let self {
                    CatalogUtil.copyToPasteboard(selectionAsMarkdown())
                }
            }])
        }
    #elseif os(macOS)
        func textSelectionGroup(_: TextSelectionGroup, menu: NSMenu, event _: NSEvent) -> NSMenu? {
            let item = NSMenuItem(title: "Copy as Markdown", action: #selector(copyMarkdown), keyEquivalent: ""); item.target = self
            menu.insertItem(item, at: 0); menu.insertItem(.separator(), at: 1); return menu
        }

        @objc private func copyMarkdown(_: Any?) {
            CatalogUtil.copyToPasteboard(selectionAsMarkdown())
        }
    #endif
}

// MARK: - Layout Timing

struct LayoutTimingPage: View {
    enum Content: String, CaseIterable, Hashable {
        case latin = "Latin", cjk = "CJK", bidi = "Bidi"
        func sentence(_ i: Int) -> String {
            switch (self, i.isMultiple(of: 2)) {
            case (.latin, true): "CoreText typesets every line of this paragraph, then Litext keeps the lines, their boxes and their runs so that drawing, hit testing and selection never typeset again."
            case (.latin, false): "A longer document costs more to measure, but drawing only the visible window keeps scrolling cheap however long the text grows."
            case (.cjk, true): "排版引擎逐行计算字形位置，结果被缓存下来，供绘制、命中测试和选择使用。日本語の文章も同じように組版され、行ごとに保存されます。"
            case (.cjk, false): "文档越长，测量越慢；但只绘制可见区域，滚动时的绘制开销与文档长度无关。"
            case (.bidi, true): "Mixed direction text needs the bidi algorithm: مرحبا بالعالم and שלום עולם sit inside an English sentence, and every line is reordered visually."
            case (.bidi, false): "النص العربي يتدفق من اليمين إلى اليسار، with English words and numbers like 2026 kept left to right inside it."
            }
        }
    }

    struct Step: Identifiable { let id, title, detail: String; var median: Duration? }
    struct Config: Hashable { var paragraphs: Int; var content: Content; var width: CGFloat; var runID: Int }

    @Observable
    final class Runner {
        private(set) var steps: [Step] = []
        private(set) var isRunning = false
        private(set) var characters = 0
        private(set) var lineCount = 0
        private(set) var height: CGFloat = 0
        private(set) var preview = NSAttributedString()

        func measure(_ cfg: Config) async {
            isRunning = true; defer { isRunning = false }
            let doc = AttrBuilder.build(size: 15, paragraph: makeParagraphStyle { $0.paragraphSpacing = 8; $0.lineSpacing = 2 }) { b in
                for i in 0 ..< cfg.paragraphs {
                    b.add("\(i + 1). ", font: .boldSystemFont(ofSize: 15)); b.add(cfg.content.sentence(i))
                    if i % 3 == 2 {
                        b.link(" Read more", url: "https://github.com/Lakr233/Litext", color: .link)
                    }
                    if i < cfg.paragraphs - 1 {
                        b.add("\n")
                    }
                }
            }
            let w = cfg.width, unbounded = CGSize(width: w, height: .greatestFiniteMagnitude), winH: CGFloat = 900
            characters = doc.length
            let brk = (doc.string as NSString).range(of: "\n")
            preview = doc.attributedSubstring(from: NSRange(location: 0, length: brk.location == NSNotFound ? doc.length : brk.location))

            let laidOut = TextLabel.Layout(attributedString: doc)
            let size = laidOut.sizeThatFits(unbounded), laidSize = CGSize(width: w, height: size.height)
            laidOut.containerSize = laidSize; height = size.height; lineCount = laidOut.visibleLineCount(in: nil)
            guard let ctx = CatalogUtil.makeBitmapContext(size: CGSize(width: w, height: winH)) else { return }
            ctx.translateBy(x: 0, y: winH); ctx.scaleBy(x: 1, y: -1)
            let window = CGRect(x: 0, y: max(size.height / 2 - winH / 2, 0), width: w, height: winH)

            let specs: [(String, String, String, () -> () -> Void)] = [
                ("create", "Create layout", "Layout(attributedString:)", { { _ = TextLabel.Layout(attributedString: doc) } }),
                ("measureCold", "Measure", "sizeThatFits at \(Int(w)) pt, first call", { let l = TextLabel.Layout(attributedString: doc); return { _ = l.sizeThatFits(unbounded) } }),
                ("measureCached", "Measure again", "the same proposal, from the cache", { { _ = laidOut.sizeThatFits(unbounded) } }),
                ("layoutAfterMeasure", "Lay out after measuring", "containerSize at the measured size", { let l = TextLabel.Layout(attributedString: doc); _ = l.sizeThatFits(unbounded); return { l.containerSize = laidSize } }),
                ("layoutCold", "Lay out, not measured", "containerSize on a new layout", { let l = TextLabel.Layout(attributedString: doc); return { l.containerSize = laidSize } }),
                ("drawAll", "Draw every line", "draw(in:)", { { laidOut.draw(in: ctx) } }),
                ("drawWindow", "Draw a 900 pt window", "draw(in:visibleRect:), mid-document", { { ctx.saveGState(); ctx.translateBy(x: 0, y: -window.minY); laidOut.draw(in: ctx, visibleRect: window); ctx.restoreGState() } }),
            ]
            steps = specs.map { Step(id: $0.0, title: $0.1, detail: $0.2) }
            let clock = ContinuousClock()
            for (idx, spec) in specs.enumerated() {
                var samples: [Duration] = [], total = Duration.zero
                while samples.count < 3 || (total < .milliseconds(150) && samples.count < 25) {
                    await Task.yield(); guard !Task.isCancelled else { return }
                    let d = clock.measure(spec.3()); samples.append(d); total += d
                }
                samples.sort(); steps[idx].median = samples[samples.count / 2]
            }
        }
    }

    @State private var paragraphs = 100
    @State private var runID = 0
    @State private var content = Content.latin
    @State private var width = 360.0
    @State private var run = Runner()

    var body: some View {
        let cfg = Config(paragraphs: paragraphs, content: content, width: CGFloat(width.rounded()), runID: runID)
        CatalogPageScaffold(.layoutTiming) {
            VStack(alignment: .leading, spacing: 16) {
                TextLabel(attributedString: run.preview).accessibilityIdentifier("demo.timing.preview")
                HStack(spacing: 16) {
                    ForEach([("Characters", run.characters.formatted()), ("Lines", run.lineCount.formatted()), ("Height", "\(Int(run.height).formatted()) pt")], id: \.0) { t, v in
                        VStack(alignment: .leading, spacing: 2) { Text(t).font(.caption).foregroundStyle(.secondary); Text(v).font(.callout.monospacedDigit()) }
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    ForEach(run.steps) { step in
                        GridRow {
                            VStack(alignment: .leading, spacing: 2) { Text(step.title); Text(step.detail).font(.caption.monospaced()).foregroundStyle(.secondary) }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(step.median.map(Self.format) ?? "…").font(.body.monospacedDigit()).gridColumnAlignment(.trailing)
                                .accessibilityIdentifier("state.timing.\(step.id)")
                        }
                    }
                }
            }
        } controls: {
            CatalogPicker("Paragraphs", selection: $paragraphs, options: [10, 100, 1000, 5000]) { $0.formatted() }.accessibilityIdentifier("demo.timing.paragraphs")
            CatalogPicker("Content", selection: $content, options: Content.allCases) { $0.rawValue }.accessibilityIdentifier("demo.timing.content")
            CatalogSlider("Width", value: $width, in: 200 ... 800, step: 20) { "\(Int($0)) pt" }
            HStack {
                Button { runID += 1 } label: { Label("Run Again", systemImage: "arrow.clockwise") }.buttonStyle(.bordered).disabled(run.isRunning).accessibilityIdentifier("demo.timing.run")
                Spacer()
                if run.isRunning {
                    ProgressView().controlSize(.small)
                }
            }
            #if DEBUG
                CatalogNote("This is a debug build, so Litext runs unoptimized. A release build is several times faster; compare numbers within one build, not across builds.", systemImage: "exclamationmark.triangle")
            #endif
            CatalogNote("Each number is the median of several runs, measured on the main thread with ContinuousClock. Run Script/perf_probe.sh for release-build benchmark timings.")
        }
        .task(id: cfg) { await run.measure(cfg) }
    }

    private static func format(_ d: Duration) -> String {
        let us = (Double(d.components.seconds) + Double(d.components.attoseconds) * 1e-18) * 1e6
        return us < 1000 ? us.formatted(.number.precision(.fractionLength(us < 10 ? 2 : 0))) + " µs" : (us / 1000).formatted(.number.precision(.fractionLength(us < 100_000 ? 2 : 0))) + " ms"
    }
}
