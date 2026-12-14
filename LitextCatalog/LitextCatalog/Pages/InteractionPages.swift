import Litext
import Observation
import QuartzCore
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

struct HitProbeResult: Equatable {
    var viewPoint, layoutPoint: CGPoint
    var characterIndex, textIndex, nearestTextIndex: Int?
    var clusterRange, regionRange: NSRange?
    var clusterText, regionKind, regionURL: String?

    static func describe(_ range: NSRange?) -> String {
        range.map { "{\($0.location), \($0.length)}" } ?? "nil"
    }

    static func describe(_ index: Int?) -> String {
        index.map(String.init) ?? "nil"
    }

    static func describe(_ point: CGPoint) -> String {
        "(\(Int(point.x.rounded())), \(Int(point.y.rounded())))"
    }

    static func scalars(of text: String?) -> String {
        text?.unicodeScalars.map { "U+" + String($0.value, radix: 16, uppercase: true) }.joined(separator: " ") ?? "nil"
    }
}

@Observable
final class HitProbeModel { var result: HitProbeResult? }

final class HitProbeLabel: TextLabelView {
    var onResult: ((HitProbeResult?) -> Void)?
    var initialProbeIndex: Int?
    var showsRegionRects = true {
        didSet { updateMarkers() }
    }

    private(set) var probePoint: CGPoint?
    var probeFraction: CGPoint? {
        didSet { applyProbeFraction() }
    }

    private let regionLayer = CAShapeLayer(), characterLayer = CAShapeLayer(), pointLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if canImport(UIKit)
            let host = layer
            #if os(iOS) || os(visionOS)
                addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover(_:))))
            #endif
        #else
            wantsLayer = true
            guard let host = layer else { return }
        #endif
        for (l, fill, stroke, w) in [
            (regionLayer, PlatformColor.systemOrange.withAlphaComponent(0.12), PlatformColor.systemOrange, CGFloat(1)),
            (characterLayer, PlatformColor.systemPink.withAlphaComponent(0.22), PlatformColor.systemPink, 1),
            (pointLayer, PlatformColor.systemPink, PlatformColor.white, 1.5),
        ] {
            l.fillColor = fill.cgColor; l.strokeColor = stroke.cgColor; l.lineWidth = w; l.zPosition = 10
            host.addSublayer(l)
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError()
    }

    #if canImport(UIKit)
        override func point(inside point: CGPoint, with _: UIEvent?) -> Bool {
            bounds.contains(point)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event); if let t = touches.first {
                probe(at: t.location(in: self))
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesMoved(touches, with: event); if let t = touches.first {
                probe(at: t.location(in: self))
            }
        }

        #if os(iOS) || os(visionOS)
            @objc private func hover(_ r: UIHoverGestureRecognizer) {
                if r.state == .began || r.state == .changed {
                    probe(at: r.location(in: self))
                }
            }
        #endif
        override func layoutSubviews() {
            super.layoutSubviews(); layoutDidChange()
        }
    #else
        override func mouseMoved(with e: NSEvent) {
            super.mouseMoved(with: e); probe(at: convert(e.locationInWindow, from: nil))
        }

        override func mouseDown(with e: NSEvent) {
            super.mouseDown(with: e); probe(at: convert(e.locationInWindow, from: nil))
        }

        override func mouseDragged(with e: NSEvent) {
            super.mouseDragged(with: e); probe(at: convert(e.locationInWindow, from: nil))
        }

        override func layout() {
            super.layout(); layoutDidChange()
        }
    #endif

    func probe(at point: CGPoint) {
        probePoint = point; updateMarkers(); onResult?(currentResult())
    }

    private func currentResult() -> HitProbeResult? {
        guard let point = probePoint else { return nil }
        let lp = layoutPoint(fromViewPoint: point), idx = characterIndex(at: point), str = attributedText.string as NSString
        var res = HitProbeResult(viewPoint: point, layoutPoint: lp, characterIndex: idx, textIndex: textLayout.textIndex(at: lp), nearestTextIndex: textLayout.nearestTextIndex(at: lp))
        if let idx, idx < str.length {
            let c = str.rangeOfComposedCharacterSequence(at: idx)
            res.clusterRange = c; res.clusterText = str.substring(with: c)
        }
        if let r = highlightRegion(at: point) {
            res.regionKind = r.kind == .link ? "link" : "attachment"; res.regionRange = r.stringRange; res.regionURL = r.linkURL?.absoluteString
        }
        return res
    }

    private func reportAsync() {
        updateMarkers()
        let result = currentResult(), onResult = onResult
        DispatchQueue.main.async { onResult?(result) }
    }

    private func layoutDidChange() {
        if probePoint == nil, let index = initialProbeIndex {
            let str = attributedText.string as NSString
            guard index < str.length, let rect = textLayout.rects(for: str.rangeOfComposedCharacterSequence(at: index)).first else { return }
            let vr = viewRect(fromLayoutRect: rect)
            probePoint = CGPoint(x: vr.midX, y: vr.midY)
            reportAsync()
        } else if probeFraction != nil {
            applyProbeFraction()
        } else {
            reportAsync()
        }
    }

    private func applyProbeFraction() {
        guard let f = probeFraction, bounds.width > 0, bounds.height > 0 else { return }
        let pt = CGPoint(x: bounds.width * f.x, y: bounds.height * f.y)
        guard pt != probePoint else { return }
        probePoint = pt; reportAsync()
    }

    private func updateMarkers() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        guard let point = probePoint else { [regionLayer, characterLayer, pointLayer].forEach { $0.path = nil }; return }
        pointLayer.path = CGPath(ellipseIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8), transform: nil)
        let charPath = CGMutablePath(), str = attributedText.string as NSString
        if let idx = characterIndex(at: point), idx < str.length {
            for r in textLayout.rects(for: str.rangeOfComposedCharacterSequence(at: idx)) {
                charPath.addRect(viewRect(fromLayoutRect: r))
            }
        }
        characterLayer.path = charPath
        let regPath = CGMutablePath()
        if showsRegionRects, let region = highlightRegion(at: point) {
            for r in region.rects {
                regPath.addRoundedRect(in: viewRect(fromLayoutRect: r).insetBy(dx: -2, dy: -2), cornerWidth: 3, cornerHeight: 3)
            }
        }
        regionLayer.path = regPath
    }
}

struct LinksPage: View {
    private static let highlightColors: [(String, PlatformColor?)] = [
        ("Default", nil), ("Orange", PlatformColor.systemOrange.withAlphaComponent(0.3)),
        ("Green", PlatformColor.systemGreen.withAlphaComponent(0.3)), ("Purple", PlatformColor.systemPurple.withAlphaComponent(0.3)),
    ]

    @Environment(\.openURL) private var openURL
    @State private var events = CatalogLabelEvents()
    @State private var colorIndex = 1
    @State private var cornerRadius = 4.0
    @State private var opensLinks = false
    @State private var swiftUILink = "none"

    private let text = AttrBuilder.build { b in
        b.add("A link can hold a "); b.link("URL value", url: "https://github.com/Lakr233/Litext")
        b.add(" or a "); b.add("String value", color: .systemTeal, extra: [.link: "litext://catalog/links?from=string"])
        b.add("; HighlightRegion.linkURL resolves both. A link can carry any style, like ")
        b.link("this bold, italic, underlined one", url: "https://developer.apple.com/documentation/coretext", font: .catalogFont(ofSize: 17, weight: .semibold, italic: true), color: .systemPink, extra: [.underlineStyle: NSUnderlineStyle.single.rawValue])
        b.add(", and a "); b.link("long link that wraps from one line onto the next one", url: "https://www.unicode.org/reports/tr14/", color: .systemIndigo)
        b.add(" highlights every line it covers. A link without a foreground color ")
        b.link("keeps the text color", url: "https://example.com/plain", color: .label); b.add(".")
    }

    private let swiftUIText = AttrBuilder.build(size: 15, color: .secondaryLabel) { b in
        b.add("Without .onTapLink, TextLabel opens "); b.link("links like this", url: "https://www.apple.com"); b.add(" with the system; with it, your closure decides.")
    }

    var body: some View {
        let selectedColor = Self.highlightColors[colorIndex].1
        CatalogPageScaffold(.links) {
            VStack(alignment: .leading, spacing: 16) {
                PlatformViewHost.label { label in
                    let (openURL, opens) = (openURL, opensLinks)
                    events.onTap = { r, _ in
                        if opens, r.kind == .link, let url = r.linkURL {
                            openURL(url)
                        }
                    }
                    label.delegate = events; label.linkHighlightColor = selectedColor; label.linkHighlightCornerRadius = cornerRadius; label.attributedText = text
                }
                .accessibilityIdentifier("demo.links.label")
                Divider()
                Text("SwiftUI TextLabel with .onTapLink").font(.caption).foregroundStyle(.secondary)
                TextLabel(attributedString: swiftUIText)
                    .onTapLink {
                        swiftUILink = $0.absoluteString; if opensLinks {
                            openURL($0)
                        }
                    }
                    .accessibilityIdentifier("demo.links.swiftUI")
            }
        } controls: {
            CatalogPicker("linkHighlightColor", index: $colorIndex, titles: Self.highlightColors.map(\.0))
            CatalogSlider("linkHighlightCornerRadius", value: $cornerRadius, in: 0 ... 12, step: 1) { "\(Int($0)) pt" }
            HStack {
                Text("Pressed highlight").foregroundStyle(.secondary); Spacer()
                Text("pressed link").foregroundStyle(.blue).padding(4).background(previewFill(selectedColor), in: RoundedRectangle(cornerRadius: cornerRadius))
            }
            .font(.callout).accessibilityElement(children: .combine)
            #if !os(tvOS)
                Toggle("Open tapped links in the browser", isOn: $opensLinks)
            #endif
            ReadoutList([
                ("Last link", events.lastURL, "state.links.lastURL"),
                ("Value type", events.lastValueType, "state.links.valueType"),
                ("stringRange", events.lastRegionRange, "state.links.range"),
                ("Tap location", events.lastPoint, "state.links.location"),
                ("Taps", "\(events.tapCount)", "state.links.taps"),
                ("SwiftUI .onTapLink", swiftUILink, "state.links.swiftUI"),
            ])
            #if os(macOS)
                CatalogNote("Press and hold the mouse on a link to see the highlight; the tap is reported when you release over it.")
            #elseif os(tvOS)
                CatalogNote("tvOS has no pointer over the label, so links cannot be tapped there; the highlight settings still apply.")
            #else
                CatalogNote("Touch and hold a link to see the highlight; the tap is reported when you lift your finger over it.")
            #endif
        }
    }

    private func previewFill(_ color: PlatformColor?) -> Color {
        guard let color else { return Color.blue.opacity(0.1) }
        #if canImport(UIKit)
            return Color(uiColor: color)
        #else
            return Color(nsColor: color)
        #endif
    }
}

struct SelectionPage: View {
    @State private var events = CatalogLabelEvents()
    @State private var isSelectable = true
    @State private var colorIndex = 0
    @State private var index = 6.0
    @State private var swiftUISelection = "none"

    private let text = AttrBuilder.build { b in
        b.add("Select words, lines or everything. The selection follows ")
        b.add("styled runs", font: .systemFont(ofSize: 17, weight: .bold))
        b.add(" and "); b.link("links", url: "https://github.com/Lakr233/Litext")
        b.add(" alike.\nA second paragraph shows what selectLine(at:) means: the whole paragraph, without its line break, however many lines it wraps to.")
    }

    private let swiftUIText = NSAttributedString(
        string: "This TextLabel reports the selected plain text through its closure.",
        attributes: [.font: PlatformFont.systemFont(ofSize: 15), .foregroundColor: PlatformColor.secondaryLabel],
    )

    var body: some View {
        let color = CatalogSwatch.highlightOptions[colorIndex].1
        CatalogPageScaffold(.selection) {
            VStack(alignment: .leading, spacing: 16) {
                PlatformViewHost.label { label in
                    events.label = label; label.delegate = events; label.isSelectable = isSelectable
                    label.selectionBackgroundColor = color; label.attributedText = text
                }
                .accessibilityIdentifier("demo.selection.label")
                Divider()
                Text("SwiftUI TextLabel with .selectable() and .onSelectionChange").font(.caption).foregroundStyle(.secondary)
                TextLabel(attributedString: swiftUIText).selectable(isSelectable).selectionBackgroundColor(color)
                    .onSelectionChange { swiftUISelection = $0 ?? "none" }.accessibilityIdentifier("demo.selection.swiftUI")
                CatalogNote(Self.hint, systemImage: "cursorarrow.and.square.on.square.dashed")
            }
        } controls: {
            Toggle("isSelectable", isOn: $isSelectable)
            CatalogPicker("selectionBackgroundColor", index: $colorIndex, titles: CatalogSwatch.highlightOptions.map(\.0))
            CatalogSlider("Character index", value: $index, in: 0 ... Double(text.length - 1), step: 1) {
                let s = text.string as NSString, i = Int($0)
                guard i < s.length else { return "\(i)" }
                let ch = s.substring(with: s.rangeOfComposedCharacterSequence(at: i))
                return "\(i) “\(ch == "\n" ? "⏎" : ch == " " ? "␣" : ch)”"
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading) {
                Button("selectWord(at:)") { events.label?.selectWord(at: Int(index)) }.accessibilityIdentifier("demo.selection.selectWord")
                Button("selectLine(at:)") { events.label?.selectLine(at: Int(index)) }.accessibilityIdentifier("demo.selection.selectLine")
                Button("selectAll()") { events.label?.selectAll() }.accessibilityIdentifier("demo.selection.selectAll")
                Button("Range of 10") { events.label?.selectionRange = NSRange(location: Int(index), length: 10) }.accessibilityIdentifier("demo.selection.setRange")
                Button("clearSelection()") { events.label?.clearSelection() }.accessibilityIdentifier("demo.selection.clear")
                Button("copySelection()") { events.copy() }.accessibilityIdentifier("demo.selection.copy")
            }
            .buttonStyle(.bordered)
            ReadoutList([
                ("selectionRange", events.selectionRange, "state.selection.range"),
                ("selectedPlainText()", events.quotedSelection, "state.selection.text"),
                ("selectedAttributedText()", events.attributedSummary, "state.selection.attributed"),
                ("Selection changes", "\(events.selectionChanges)", "state.selection.changes"),
                ("didDragSelectionAt", events.dragLocation, "state.selection.drag"),
                ("isInteractionInProgress", events.isInteractionInProgress, "state.selection.inProgress"),
                ("Copied", events.copied, "state.selection.copied"),
                ("SwiftUI selection", swiftUISelection, "state.selection.swiftUI"),
            ])
        }
    }

    private static var hint: String {
        #if os(macOS)
            "Drag to select, double-click a word, triple-click a paragraph. Click into the text, then ⌘A selects all and ⌘C copies; Edit ▸ Copy works too. The two labels keep separate selections."
        #elseif os(tvOS)
            "tvOS has no touch selection; the buttons below select from code, and the label still draws it."
        #elseif os(visionOS)
            "Pinch and hold a word to select it, then drag the handles. A tap on the selection shows the menu."
        #else
            "Touch and hold a word to select it, then drag the handles. Double-tap selects a word, triple-tap a paragraph; a tap on the selection shows the menu. With a hardware keyboard, ⌘A and ⌘C work."
        #endif
    }
}

struct HitTestingPage: View {
    private static let linkText = "a link long enough to wrap from one line onto the next"

    @State private var model = HitProbeModel()
    @State private var showsRegions = true
    @State private var fontSize = 19.0
    @State private var text = Self.makeText(fontSize: 19)
    #if os(tvOS)
        @State private var probeX = 0.3
        @State private var probeY = 0.2
    #endif

    var body: some View {
        CatalogPageScaffold(.hitTesting) {
            VStack(alignment: .leading, spacing: 12) {
                PlatformViewHost<HitProbeLabel>.label(make: {
                    let l = HitProbeLabel()
                    #if !os(tvOS)
                        l.initialProbeIndex = (Self.makeText(fontSize: 17).string as NSString).range(of: Self.linkText).location + 2
                    #endif
                    return l
                }, update: { label in
                    let model = model
                    label.onResult = {
                        if model.result != $0 {
                            model.result = $0
                        }
                    }
                    label.showsRegionRects = showsRegions
                    #if os(tvOS)
                        label.probeFraction = CGPoint(x: probeX, y: probeY)
                    #endif
                    label.attributedText = text
                })
                .accessibilityIdentifier("demo.hitTesting.label")
                CatalogNote(Self.hint, systemImage: "hand.point.up.left")
            }
            .onChange(of: fontSize) { _, size in text = Self.makeText(fontSize: size) }
        } controls: {
            #if os(tvOS)
                CatalogSlider("Probe x", value: $probeX, in: 0 ... 1, step: 0.02) { "\(Int($0 * 100))%" }
                CatalogSlider("Probe y", value: $probeY, in: 0 ... 1, step: 0.02) { "\(Int($0 * 100))%" }
            #endif
            Toggle("Outline the region under the probe", isOn: $showsRegions)
            CatalogSlider("Font size", value: $fontSize, in: 13 ... 34, step: 1) { "\(Int($0)) pt" }
            let r = model.result
            ReadoutList([
                ("View point", r.map { HitProbeResult.describe($0.viewPoint) } ?? "none", "state.hitTesting.viewPoint"),
                ("layoutPoint(fromViewPoint:)", r.map { HitProbeResult.describe($0.layoutPoint) } ?? "none", "state.hitTesting.layoutPoint"),
                ("characterIndex(at:)", HitProbeResult.describe(r?.characterIndex), "state.hitTesting.characterIndex"),
                ("Character", r?.clusterText.map { "“\($0)” \(HitProbeResult.describe(r?.clusterRange))" } ?? "none", "state.hitTesting.character"),
                ("textIndex(at:)", HitProbeResult.describe(r?.textIndex), "state.hitTesting.textIndex"),
                ("nearestTextIndex(at:)", HitProbeResult.describe(r?.nearestTextIndex), "state.hitTesting.nearestTextIndex"),
                ("highlightRegion(at:)", r?.regionKind.map { "\($0) \(HitProbeResult.describe(r?.regionRange))" } ?? "nil", "state.hitTesting.region"),
                ("linkURL", r?.regionURL ?? "nil", "state.hitTesting.linkURL"),
            ])
            CatalogNote("textIndex(at:) and nearestTextIndex(at:) return caret positions, so the right half of a letter gives the next index; characterIndex(at:) returns the character itself. Region rects are slightly enlarged, as they are for taps.", systemImage: "info.circle")
        }
    }

    private static var hint: String {
        #if os(macOS)
            "Move the pointer over the text. The pink box is the character under it, the orange outline the link or attachment."
        #elseif os(tvOS)
            "tvOS has no pointer over the text: move the probe with the sliders below."
        #elseif os(visionOS)
            "Look at the text with a pinch, or touch it. The pink box is the character, the orange outline the link or attachment."
        #else
            "Touch and drag over the text, or hover with a trackpad on iPad. The pink box is the character, the orange outline the link or attachment."
        #endif
    }

    private static func makeText(fontSize: CGFloat) -> NSAttributedString {
        AttrBuilder.build(size: fontSize) { b in
            b.add("Probe anywhere: plain words, "); b.link(linkText, url: "https://github.com/Lakr233/Litext"); b.add(", an attachment ")
            let side = (fontSize * 1.2).rounded(), size = CGSize(width: side, height: side)
            b.attachment(TextLabel.Attachment(size: size, view: CatalogAttachmentViews.symbol("scope", color: .systemPurple, size: size)))
            b.add(", emoji 👩‍💻🇨🇭, and a gap between lines below.\n\nThe last line starts after an empty paragraph.")
        }
    }
}

#if !os(tvOS)
    struct ContextMenuPage: View {
        @State private var events = ContextMenuEvents()
        @State private var modeIndex = 1
        private static let modes: [(String, String)] = [
            ("System", "The delegate returns nil: the label's own menu shows."),
            ("Extended", "The delegate appends Copy as Quote and Show Length to the label's menu."),
            ("Replaced", "The delegate returns a menu of its own with only the custom items."),
        ]
        private let text = AttrBuilder.build { b in
            b.add("The menu belongs to the selection. Ask for it over any words here, or over ")
            b.link("this link", url: "https://github.com/Lakr233/Litext")
            b.add(" to compare. The delegate sees the range and can add, reorder or replace items.")
        }

        var body: some View {
            CatalogPageScaffold(.contextMenu) {
                VStack(alignment: .leading, spacing: 12) {
                    PlatformViewHost.label { label in
                        events.label = label; events.modeIndex = modeIndex; label.delegate = events; label.isSelectable = true; label.attributedText = text
                    }
                    .accessibilityIdentifier("demo.contextMenu.label")
                    #if os(macOS)
                        CatalogNote("Right-click (or Control-click) a word: the label selects it and opens its menu. A right click on the link shows Open Link and Copy Link instead, without asking the delegate.", systemImage: "contextualmenu.and.cursorarrow")
                    #elseif targetEnvironment(macCatalyst)
                        CatalogNote("Select some text, then right-click it to open the menu.", systemImage: "contextualmenu.and.cursorarrow")
                    #else
                        CatalogNote("Select some text, then tap the selection (or right-click it with a pointer) to show the edit menu.", systemImage: "contextualmenu.and.cursorarrow")
                    #endif
                }
            } controls: {
                CatalogPicker("Menu", index: $modeIndex, titles: Self.modes.map(\.0))
                Text(Self.modes[modeIndex].1).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                #if os(macOS)
                    HStack {
                        Button("startSpeaking(nil)") { events.label?.startSpeaking(nil) }
                        Button("stopSpeaking(nil)") { events.label?.stopSpeaking(nil) }
                        Button("copy(nil)") { events.label?.copy(nil) }
                    }
                    .buttonStyle(.bordered)
                #endif
                Button("Select a word to start") { events.label?.selectWord(at: 4) }.buttonStyle(.bordered).accessibilityIdentifier("demo.contextMenu.selectWord")
                ReadoutList([
                    ("Menu requests", "\(events.requestCount)", "state.contextMenu.requests"),
                    ("Last selection", events.lastSelection, "state.contextMenu.selection"),
                    ("Items offered", events.offeredItems, "state.contextMenu.items"),
                    ("Last custom action", events.lastAction, "state.contextMenu.action"),
                ])
            }
        }
    }

    @Observable
    final class ContextMenuEvents: NSObject, TextLabelViewDelegate {
        @ObservationIgnored weak var label: TextLabelView?
        @ObservationIgnored var modeIndex = 1
        var requestCount = 0
        var lastSelection = "none"
        var offeredItems = "none"
        var lastAction = "none"

        private func copyAsQuote() {
            let q = "> " + (label?.selectedPlainText() ?? "")
            CatalogUtil.copyToPasteboard(q); lastAction = "Copied \(q.count) characters as a quote"
        }

        private func showLength() {
            let t = label?.selectedPlainText() ?? ""
            lastAction = "\(t.count) characters, \(t.utf16.count) UTF-16 units"
        }

        private func record(_ selection: NSRange, titles: [String]) {
            requestCount += 1; lastSelection = "{\(selection.location), \(selection.length)}"
            offeredItems = titles.isEmpty ? "none" : titles.joined(separator: ", ")
        }

        #if canImport(UIKit)
            func textLabelView(_: TextLabelView, editMenuForSelection selection: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
                record(selection, titles: suggestedActions.map(Self.title(of:)))
                let custom: [UIMenuElement] = [
                    UIAction(title: "Copy as Quote", image: UIImage(systemName: "quote.opening")) { [weak self] _ in self?.copyAsQuote() },
                    UIAction(title: "Show Length", image: UIImage(systemName: "ruler")) { [weak self] _ in self?.showLength() },
                ]
                return modeIndex == 0 ? nil : modeIndex == 1 ? UIMenu(children: suggestedActions + [UIMenu(options: .displayInline, children: custom)]) : UIMenu(children: custom)
            }

            private static func title(of el: UIMenuElement) -> String {
                if let m = el as? UIMenu {
                    return m.title.isEmpty ? "[\(m.children.map(title(of:)).joined(separator: ", "))]" : m.title
                }
                return (el as? UICommand)?.title ?? (el as? UIAction)?.title ?? "item"
            }
        #else
            func textLabelView(_: TextLabelView, menu: NSMenu, forSelection selection: NSRange, event _: NSEvent) -> NSMenu? {
                record(selection, titles: menu.items.filter { !$0.isSeparatorItem }.map(\.title))
                let custom = [
                    NSMenuItem(title: "Copy as Quote", action: #selector(copyQuoteItem), keyEquivalent: ""),
                    NSMenuItem(title: "Show Length", action: #selector(showLengthItem), keyEquivalent: ""),
                ]
                custom.forEach { $0.target = self }
                guard modeIndex != 0 else { return nil }
                if modeIndex == 1 {
                    menu.addItem(.separator()); custom.forEach(menu.addItem); return menu
                }
                let m = NSMenu(); custom.forEach(m.addItem); return m
            }

            @objc private func copyQuoteItem(_: Any?) {
                copyAsQuote()
            }

            @objc private func showLengthItem(_: Any?) {
                showLength()
            }
        #endif
    }
#endif
