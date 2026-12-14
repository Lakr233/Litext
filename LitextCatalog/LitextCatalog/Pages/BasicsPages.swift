import Litext
import SwiftUI

struct PlainTextPage: View {
    @State private var text = "Litext lays out and draws this text with CoreText alone, the same way on every platform it supports."
    @State private var fontSize = 17.0
    @State private var usesDefaults = false

    var body: some View {
        CatalogPageScaffold(.plainText) {
            Group {
                if usesDefaults {
                    TextLabel(text)
                } else {
                    TextLabel(text, attributes: [.font: PlatformFont.systemFont(ofSize: fontSize), .foregroundColor: PlatformColor.label])
                }
            }
            .accessibilityIdentifier("demo.plainText.label")
        } controls: {
            TextField("Text", text: $text).accessibilityIdentifier("demo.plainText.text")
            Toggle("Default attributes only", isOn: $usesDefaults)
            CatalogSlider("Font size", value: $fontSize, in: 9 ... 48, step: 1) { "\(Int($0)) pt" }.disabled(usesDefaults)
            CatalogNote("With no attributes, TextLabel uses the system font at its default size and the label color.")
        }
    }
}

struct SwiftUILabelPage: View {
    @State private var isSelectable = true
    @State private var selectionColorIndex = 0
    @State private var lastLink = ""
    @State private var selectedText = ""
    @State private var attachmentTaps = 0
    @State private var text = AttrBuilder.build { b in
        b.add("TextLabel takes an attributed string and shows it with ")
        b.link("links you can tap", url: "https://github.com/Lakr233/Litext")
        b.add(", attachments like this one ")
        let size = CGSize(width: 22, height: 22)
        b.attachment(TextLabel.Attachment(size: size, view: CatalogAttachmentViews.symbol("star.fill", color: .systemOrange, size: size)))
        b.add(" that host their own views, and a selection that reports what it covers. Drag across the text to select it.")
    }

    var body: some View {
        CatalogPageScaffold(.swiftUILabel) {
            TextLabel(attributedString: text)
                .selectable(isSelectable)
                .selectionBackgroundColor(CatalogSwatch.highlightOptions[selectionColorIndex].1)
                .onTapLink { lastLink = $0.absoluteString }
                .onTapAttachment { _ in attachmentTaps += 1 }
                .onSelectionChange { selectedText = $0 ?? "" }
                .accessibilityIdentifier("demo.swiftUI.label")
        } controls: {
            Toggle("Selectable", isOn: $isSelectable)
            CatalogPicker("Selection color", index: $selectionColorIndex, titles: CatalogSwatch.highlightOptions.map(\.0))
            ReadoutList([
                ("Last link", lastLink.isEmpty ? "none" : lastLink, "state.lastTappedURL"),
                ("Attachment taps", "\(attachmentTaps)", "state.attachmentTaps"),
                ("Selected text", selectedText.isEmpty ? "none" : selectedText, "state.selectedText"),
            ])
            CatalogNote("Touches over an attachment's view go to that view, so onTapAttachment reports taps on attachments without a view and on the few points around one.", systemImage: "info.circle")
        }
    }
}

struct LabelViewPage: View {
    @State private var events = CatalogLabelEvents()
    @State private var isSelectable = true
    @State private var fontSize = 17.0

    var body: some View {
        CatalogPageScaffold(.labelView) {
            PlatformViewHost.label { label in
                label.delegate = events
                label.isSelectable = isSelectable
                label.linkHighlightColor = PlatformColor.systemOrange.withAlphaComponent(0.25)
                label.setTextIfNeeded(AttrBuilder.build(size: fontSize) { b in
                    b.add("TextLabelView is a UIView on iOS, tvOS and visionOS and an NSView on macOS. Its delegate hears about ")
                    b.link("taps on links", url: "https://developer.apple.com/documentation/coretext")
                    b.add(" and every change of the selection, as the readouts below show.")
                })
            }
            .accessibilityIdentifier("demo.labelView.label")
        } controls: {
            Toggle("isSelectable", isOn: $isSelectable)
            CatalogSlider("Font size", value: $fontSize, in: 11 ... 32, step: 1) { "\(Int($0)) pt" }
            ReadoutList([
                ("Last region", events.lastRegion, "state.labelView.region"),
                ("Selection range", events.selectionRange, "state.labelView.range"),
                ("Selected text", events.selectedText, "state.labelView.text"),
            ])
        }
    }
}

struct MarkdownPage: View {
    @State private var source = "**Litext** renders *attributed strings*, so anything that produces one works, including Markdown parsed by Foundation.\n\nInline `code`, ~~strikethrough~~, ***bold italic*** and [links](https://github.com/Lakr233/Litext) all come through as attributes."
    @State private var appliesFonts = true
    @State private var fontSize = 17.0

    var body: some View {
        CatalogPageScaffold(.markdown) {
            TextLabel(attributedString: Self.render(source, appliesFonts: appliesFonts, fontSize: fontSize))
                .selectable().accessibilityIdentifier("demo.markdown.label")
        } controls: {
            Toggle("Map intents to fonts", isOn: $appliesFonts)
            CatalogSlider("Font size", value: $fontSize, in: 11 ... 28, step: 1) { "\(Int($0)) pt" }
            #if os(tvOS)
                TextField("Markdown", text: $source)
            #else
                TextEditor(text: $source)
                    .font(.system(.callout, design: .monospaced)).frame(minHeight: 120)
                    .scrollContentBackground(.hidden)
                    .background(CatalogStyle.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityIdentifier("demo.markdown.source")
            #endif
            CatalogNote("Without the mapping every run shows in the system font: Markdown gives intents, and Litext draws only the attributes it is given.")
        }
    }

    static func render(_ source: String, appliesFonts: Bool, fontSize: CGFloat) -> NSAttributedString {
        guard let parsed = try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return NSAttributedString(string: source) }
        let result = NSMutableAttributedString(attributedString: NSAttributedString(parsed))
        guard appliesFonts else { return result }
        result.addAttribute(.foregroundColor, value: PlatformColor.label, range: NSRange(location: 0, length: result.length))
        for run in parsed.runs {
            let intent = run.inlinePresentationIntent ?? [], range = NSRange(run.range, in: parsed)
            result.addAttribute(.font, value: PlatformFont.catalogFont(ofSize: fontSize, weight: intent.contains(.stronglyEmphasized) ? .bold : .regular, italic: intent.contains(.emphasized), monospaced: intent.contains(.code)), range: range)
            if intent.contains(.strikethrough) {
                result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
            if run.link != nil {
                result.addAttribute(.foregroundColor, value: PlatformColor.systemBlue, range: range)
            }
        }
        return result
    }
}
