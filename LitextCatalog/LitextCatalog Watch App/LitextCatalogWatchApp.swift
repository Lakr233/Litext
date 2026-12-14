import CoreText
import Litext
import SwiftUI

@main
struct LitextCatalogWatchApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    private let body14 = UIFont.systemFont(ofSize: 14), bold14 = UIFont.boldSystemFont(ofSize: 14), mono12 = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                section("Basic Styled Text", join([
                    run("Litext ", font: bold14), run("renders CoreText on Apple Watch.\n"),
                    run("Bold • ", font: bold14), run("Colored • ", color: UIColor(red: 0.2, green: 0.6, blue: 1, alpha: 1)),
                    run("Underlined", color: UIColor(red: 0.2, green: 0.8, blue: 0.4, alpha: 1), underline: true),
                ]))
                section("Code Block", codeBlockText())
                section("Mixed Rich Text", join([
                    run("Litext supports "), run("rich text", font: bold14, color: UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1)),
                    run(" rendering with full CoreText pipeline — "), run("bold", font: bold14), run(", "),
                    run("colors", color: UIColor(red: 1, green: 0.4, blue: 0.7, alpha: 1)), run(", attachments, and more."),
                ]))
                section("Linked Attachment", linkedAttachmentText(), id: "fixture.attachment.linked")
                section("RTL / Bidi", run("RTL / bidi: English שלום عربى 123 mixed."), id: "fixture.rtl")
                section("Line Drawing", lineDrawingText(), id: "fixture.line-drawing")
                section("Empty", NSAttributedString(string: ""), id: "fixture.empty")
            }
            .padding(.horizontal, 8).padding(.vertical, 12)
        }
        .navigationTitle("Litext")
    }

    @ViewBuilder
    private func section(_ title: String, _ text: NSAttributedString, id: String? = nil) -> some View {
        Text(title).font(.caption).foregroundStyle(.secondary)
        if let id {
            TextLabel(attributedString: text).accessibilityIdentifier(id)
        } else {
            TextLabel(attributedString: text)
        }
    }

    private func run(_ s: String, font: UIFont? = nil, color: UIColor = .white, underline: Bool = false) -> NSAttributedString {
        var attrs: [NSAttributedString.Key: Any] = [.font: font ?? body14, .foregroundColor: color]
        if underline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return NSAttributedString(string: s, attributes: attrs)
    }

    private func join(_ parts: [NSAttributedString]) -> NSAttributedString {
        parts.reduce(into: NSMutableAttributedString()) { $0.append($1) }
    }

    private func codeBlockText() -> NSAttributedString {
        let orange = UIColor(red: 1, green: 0.6, blue: 0.2, alpha: 1)
        let width = WKInterfaceDevice.current().screenBounds.width - 20
        let height = ceil(UIFont.monospacedSystemFont(ofSize: 10, weight: .regular).lineHeight + 18)
        let att = TextLabel.Attachment()
        att.size = CGSize(width: width, height: height)
        att.swiftUIView = AnyView(
            Text("TextLabel(attributedString: str)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.green)
                .padding(6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color(white: 0.12)).clipShape(RoundedRectangle(cornerRadius: 6)).padding(.top, 6)
                .frame(width: width, height: height),
        )
        return join([run("Call "), run("TextLabel(", font: mono12, color: orange), run("attributedString:", font: mono12), run(")\n", font: mono12, color: orange), att.attributedString()])
    }

    private func linkedAttachmentText() -> NSAttributedString {
        let att = TextLabel.Attachment()
        att.size = CGSize(width: 120, height: 28)
        att.swiftUIView = AnyView(
            Text("LINKED VIEW").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 120, height: 28).background(.blue).clipShape(RoundedRectangle(cornerRadius: 6)),
        )
        return join([run("Tap-style linked view: "), att.attributedString(attributes: [.link: URL(string: "https://example.com/watch-linked-attachment")!])])
    }

    private func lineDrawingText() -> NSAttributedString {
        let action = TextLabel.LineDrawingAction { ctx, line, origin in
            var d: CGFloat = 0
            let w = CGFloat(CTLineGetTypographicBounds(line, nil, &d, nil))
            ctx.setStrokeColor(UIColor.green.cgColor); ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: origin.x, y: origin.y - d - 2)); ctx.addLine(to: CGPoint(x: origin.x + w, y: origin.y - d - 2)); ctx.strokePath()
        }
        let text = NSMutableAttributedString(attributedString: run("Line callback underline."))
        text.addAttribute(.litextLineDrawingAction, value: action, range: NSRange(location: 0, length: text.length))
        return text
    }
}
