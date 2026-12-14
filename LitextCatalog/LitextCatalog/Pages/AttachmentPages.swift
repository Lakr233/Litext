import CoreText
import Litext
import Observation
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

private final class NamedAttachment: TextLabel.Attachment {
    let name: String
    init(name: String, size: CGSize, view: PlatformView?) {
        self.name = name; super.init(); self.size = size; self.view = view
    }

    override func attributedStringRepresentation() -> NSAttributedString {
        NSAttributedString(string: "[\(name)]")
    }
}

struct ViewAttachmentsPage: View {
    @Observable
    final class Model {
        private(set) var photoSize = "64 × 84 pt"
        @ObservationIgnored let text: NSAttributedString
        @ObservationIgnored private let attachments: [(TextLabel.Attachment, CGSize)]
        @ObservationIgnored private var appliedScale = 1.0

        init() {
            let icon = CGSize(width: 20, height: 20), photo = CGSize(width: 64, height: 84), banner = CGSize(width: 220, height: 36)
            let photoView = RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [.teal, .indigo], startPoint: .top, endPoint: .bottom))
                .overlay { Image(systemName: "mountain.2.fill").resizable().scaledToFit().foregroundStyle(.white.opacity(0.85)).padding(10) }
            let bannerView = RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.gradient)
                .overlay { Label("A wide banner attachment", systemImage: "rectangle.wide").font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 8) }
            let items: [(TextLabel.Attachment, CGSize)] = [
                (TextLabel.Attachment(size: icon, view: CatalogAttachmentViews.symbol("sparkles", color: .systemYellow, size: icon)), icon),
                (TextLabel.Attachment(size: photo, view: CatalogAttachmentViews.hosting(photoView, size: photo)), photo),
                (TextLabel.Attachment(size: banner, view: CatalogAttachmentViews.hosting(bannerView, size: banner)), banner),
            ]
            attachments = items
            text = AttrBuilder.build { b in
                b.add("A small icon "); b.attachment(items[0].0)
                b.add(" sits in the line like a glyph. A taller view "); b.attachment(items[1].0)
                b.add(" makes its line taller, and the lines after it move down. A wide banner "); b.attachment(items[2].0)
                b.add(" wraps onto a line of its own when the rest of the line has no room for it. Drag the sliders to watch every attachment reflow with the words around it.")
            }
        }

        func applyScale(_ scale: Double) -> Bool {
            guard scale != appliedScale else { return false }
            appliedScale = scale
            for (att, base) in attachments {
                att.size = CGSize(width: (base.width * scale).rounded(), height: (base.height * scale).rounded())
            }
            let s = attachments[1].0.size
            Task { @MainActor in self.photoSize = "\(Int(s.width)) × \(Int(s.height)) pt" }
            return true
        }
    }

    @State private var model = Model()
    @State private var scale = 1.0
    @State private var containerWidth = 760.0

    var body: some View {
        CatalogPageScaffold(.viewAttachments) {
            PlatformViewHost.label { label in
                label.isSelectable = true
                label.setTextIfNeeded(model.text)
                if model.applyScale(scale) {
                    label.reloadTextLayout()
                }
            }
            .frame(maxWidth: containerWidth, alignment: .leading)
            .overlay(alignment: .trailing) {
                if containerWidth < CatalogStyle.readableWidth {
                    Rectangle().fill(Color.accentColor.opacity(0.5)).frame(width: 1).offset(x: 8)
                }
            }
            .accessibilityIdentifier("demo.viewAttachments.label")
        } controls: {
            CatalogSlider("Attachment scale", value: $scale, in: 0.5 ... 2, step: 0.1) { $0.formatted(.number.precision(.fractionLength(1))) + "×" }
            CatalogSlider("Container width", value: $containerWidth, in: 160 ... CatalogStyle.readableWidth, step: 10) { $0 >= CatalogStyle.readableWidth ? "Full" : "\(Int($0)) pt" }
            CatalogReadout("Photo size", value: model.photoSize, identifier: "state.viewAttachments.photoSize")
            CatalogNote("Touches on an attachment's view go to the view: the label neither selects text nor reports a tap there.")
        }
    }
}

struct AttachmentDescentPage: View {
    @Observable
    final class Model {
        @ObservationIgnored let text: NSAttributedString
        @ObservationIgnored let fontDescent: CGFloat
        @ObservationIgnored private let boxes: [TextLabel.Attachment]
        @ObservationIgnored private var applied: (Double, Double)?

        init() {
            let font = PlatformFont.systemFont(ofSize: 26), size = CGSize(width: 36, height: 36)
            fontDescent = -font.descender
            let items: [(TextLabel.Attachment, String)] = [(Color.blue, "nil"), (.orange, "0"), (.purple, "font"), (.green, "yours")].map { color, title in
                let view = RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.35)).overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(color, lineWidth: 1.5) }
                return (TextLabel.Attachment(size: size, view: CatalogAttachmentViews.hosting(view, size: size)), title)
            }
            items[1].0.descent = 0; items[2].0.descent = fontDescent
            boxes = items.map(\.0)
            text = AttrBuilder.build(font: font) { b in
                for (att, title) in items {
                    b.add("Hxgy "); b.attachment(att); b.add(" \(title)   ", font: .systemFont(ofSize: 13), color: .secondaryLabel)
                }
            }
        }

        func apply(height: Double, descent: Double) -> Bool {
            guard applied?.0 != height || applied?.1 != descent else { return false }
            applied = (height, descent)
            boxes.forEach { $0.size = CGSize(width: height, height: height) }; boxes[3].descent = descent
            return true
        }
    }

    @State private var model = Model()
    @State private var height = 36.0
    @State private var customDescent = 18.0
    @State private var showsGuides = true

    var body: some View {
        CatalogPageScaffold(.attachmentDescent) {
            VStack(alignment: .leading, spacing: 12) {
                PlatformViewHost<OverlayLabelView>.label { label in
                    label.setTextIfNeeded(model.text)
                    if model.apply(height: height, descent: customDescent) {
                        label.reloadTextLayout()
                    }
                    let (show, fd) = (showsGuides, model.fontDescent)
                    label.overlay = { label, ctx in
                        guard show else { return }
                        for line in label.layoutLines {
                            let base = label.baselineSegment(of: line)
                            OverlayPainter.line(from: base.start, to: base.end, color: .systemRed, in: ctx)
                            OverlayPainter.line(from: CGPoint(x: base.start.x, y: base.start.y + fd), to: CGPoint(x: base.end.x, y: base.end.y + fd), color: .systemGray, in: ctx, dash: [4, 3])
                        }
                        for run in label.layoutRuns(matching: .litextAttachment) {
                            OverlayPainter.stroke(label.viewRect(fromLayoutRect: run.rect).insetBy(dx: -2, dy: -2), color: .systemGreen, in: ctx, fillAlpha: 0)
                        }
                    }
                    label.setNeedsTextDisplay()
                }
                .accessibilityIdentifier("demo.attachmentDescent.label")
                HStack(spacing: 14) {
                    ForEach([("Baseline", Color.red, false), ("Font descent", .gray, true), ("Attachment box", .green, false)], id: \.0) { title, color, dashed in
                        Label { Text(title) } icon: { Rectangle().stroke(color, style: StrokeStyle(lineWidth: 2, dash: dashed ? [3, 2] : [])).frame(width: 14, height: 0.5) }
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        } controls: {
            CatalogSlider("Attachment height", value: $height, in: 12 ... 64, step: 1) { "\(Int($0)) pt" }
            CatalogSlider("Your descent", value: $customDescent, in: 0 ... height, step: 1) { "\(Int($0)) pt" }
            Toggle("Show baselines and boxes", isOn: $showsGuides)
            let clamped = min(customDescent, height)
            ReadoutList([
                ("Default (nil)", "\(Self.pt(height * 0.1)) below", "state.attachmentDescent.default"),
                ("Font descent", "\(Self.pt(model.fontDescent)) below", "state.attachmentDescent.font"),
                ("Yours", "\(Self.pt(clamped)) below, \(Self.pt(height - clamped)) above", "state.attachmentDescent.custom"),
            ])
        }
        .onChange(of: height) { _, h in customDescent = min(customDescent, h) }
    }

    private static func pt(_ v: Double) -> String {
        "\(v.formatted(.number.precision(.fractionLength(0 ... 1)))) pt"
    }
}

struct InlineControlsPage: View {
    @Observable
    final class Model: NSObject {
        var taps = 0
        var isOn = true
        var level = 0.4
        @ObservationIgnored private(set) var text = NSAttributedString()
        #if canImport(UIKit)
            @ObservationIgnored private let progress = UIProgressView(progressViewStyle: .default)
        #else
            @ObservationIgnored private let progress = NSProgressIndicator()
        #endif

        override init() {
            super.init()
            #if canImport(UIKit)
                progress.frame = CGRect(x: 0, y: 0, width: 80, height: 4); progress.progress = Float(level)
            #else
                progress.style = .bar; progress.isIndeterminate = false; progress.minValue = 0; progress.maxValue = 1
                progress.controlSize = .small; progress.frame = CGRect(x: 0, y: 0, width: 80, height: 12); progress.doubleValue = level
            #endif
            let font = PlatformFont.systemFont(ofSize: 17)
            text = AttrBuilder.build(font: font) { b in
                @MainActor func add(_ view: PlatformView, _ name: String) {
                    let att = NamedAttachment(name: name, size: view.bounds.size, view: view)
                    att.descent = max((view.bounds.height - font.xHeight) / 2, 0)
                    b.attachment(att)
                }
                b.add("Press "); add(makeButton(), "button"); b.add(" to count taps")
                #if os(tvOS)
                    b.add(". Switches and sliders are not available on tvOS, but a progress bar "); add(progress, "progress"); b.add(" still sits in the line.")
                #else
                    b.add(", flip "); add(makeSwitch(), "switch"); b.add(" to turn something on, and drag ")
                    add(makeSlider(), "slider"); b.add(" to fill the bar "); add(progress, "progress")
                    b.add(". The words between the controls are ordinary text: drag across them to select, and the selection skips over nothing.")
                #endif
            }
        }

        #if canImport(UIKit)
            private func makeButton() -> PlatformView {
                var cfg = UIButton.Configuration.tinted(); cfg.title = "Tap me"; cfg.buttonSize = .small; cfg.cornerStyle = .capsule
                let b = UIButton(configuration: cfg, primaryAction: UIAction { [weak self] _ in self?.taps += 1 }); b.sizeToFit(); return b
            }

            #if !os(tvOS)
                private func makeSwitch() -> PlatformView {
                    let s = UISwitch(); s.isOn = isOn; s.addAction(UIAction { [weak self, weak s] _ in self?.isOn = s?.isOn ?? false }, for: .valueChanged); s.sizeToFit(); return s
                }

                private func makeSlider() -> PlatformView {
                    let s = UISlider(); s.value = Float(level)
                    s.addAction(UIAction { [weak self, weak s] _ in guard let self, let s else { return }; level = Double(s.value); progress.progress = s.value }, for: .valueChanged)
                    s.sizeToFit(); s.frame.size.width = 120; return s
                }
            #endif
        #else
            private func makeButton() -> PlatformView {
                let b = NSButton(title: "Tap me", target: self, action: #selector(btn)); b.bezelStyle = .push; b.controlSize = .small; b.sizeToFit(); return b
            }

            private func makeSwitch() -> PlatformView {
                let s = NSSwitch(); s.controlSize = .small; s.state = isOn ? .on : .off; s.target = self; s.action = #selector(sw); s.sizeToFit(); return s
            }

            private func makeSlider() -> PlatformView {
                let s = NSSlider(value: level, minValue: 0, maxValue: 1, target: self, action: #selector(sl)); s.controlSize = .small; s.isContinuous = true; s.sizeToFit(); s.frame.size.width = 120; return s
            }

            @objc private func btn() {
                taps += 1
            }

            @objc private func sw(_ s: NSSwitch) {
                isOn = s.state == .on
            }

            @objc private func sl(_ s: NSSlider) {
                level = s.doubleValue; progress.doubleValue = level
            }
        #endif
    }

    @State private var model = Model()
    @State private var events = CatalogLabelEvents()

    var body: some View {
        CatalogPageScaffold(.inlineControls) {
            PlatformViewHost.label { label in
                label.isSelectable = true; label.delegate = events; label.setTextIfNeeded(model.text)
            }
            .accessibilityIdentifier("demo.inlineControls.label")
        } controls: {
            CatalogReadout("Button taps", value: "\(model.taps)", identifier: "state.inlineControls.taps")
            #if !os(tvOS)
                CatalogReadout("Switch", value: model.isOn ? "on" : "off", identifier: "state.inlineControls.switch")
                CatalogReadout("Slider", value: model.level.formatted(.percent.precision(.fractionLength(0))), identifier: "state.inlineControls.slider")
            #endif
            CatalogReadout("Selected text", value: events.selectedText, identifier: "state.inlineControls.selection")
            CatalogNote("Touches on an attachment's view go to the view, not to the label's selection. Select across a control and the copied text uses its AttachmentRepresentable text, such as [switch].")
        }
    }
}

struct SwiftUIAttachmentsPage: View {
    @Observable
    final class Model {
        var values: [Double] = [0.3, 0.8, 0.5, 1, 0.6]
        var likes = 12
        var lastTap = "none"
        var selectedText = "none"
        @ObservationIgnored private(set) var text = NSAttributedString()
        @ObservationIgnored private var blankTaps = 0

        init() {
            let font = PlatformFont.systemFont(ofSize: 17)
            text = AttrBuilder.build(font: font) { b in
                @MainActor func host(_ name: String, _ size: CGSize, _ view: some View) {
                    let att = NamedAttachment(name: name, size: size, view: CatalogAttachmentViews.hosting(view, size: size))
                    att.descent = max((size.height - font.xHeight) / 2, 0); b.attachment(att)
                }
                b.add("A capsule tag ")
                host("tag: Swift 6", CGSize(width: 64, height: 22), Text("Swift 6").font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity).background(Capsule().fill(Color.orange.gradient)))
                b.add(", an avatar ")
                host("avatar: LT", CGSize(width: 24, height: 24), Circle().fill(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)).overlay { Text("LT").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) })
                b.add(", a live chart "); host("chart", CGSize(width: 64, height: 22), MiniChart(model: self))
                b.add(" that redraws when you shuffle it, and a heart "); host("like button", CGSize(width: 56, height: 24), LikeChip(model: self))
                b.add(" that counts its own taps. Fill in the ")

                let blank = NamedAttachment(name: "blank", size: CGSize(width: 72, height: 22), view: nil)
                blank.descent = max((22 - font.xHeight) / 2, 0)
                let idx = b.text.length, size = blank.size, descent = blank.descent ?? 0, color = PlatformColor.systemTeal.cgColor
                let painter = TextLabel.LineDrawingAction { ctx, line, origin in
                    let rect = CGRect(x: origin.x + CTLineGetOffsetForStringIndex(line, idx, nil), y: origin.y - descent, width: size.width, height: size.height).insetBy(dx: 1, dy: 1)
                    let path = CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)
                    ctx.setStrokeColor(color); ctx.setFillColor(color.copy(alpha: 0.12) ?? color); ctx.setLineWidth(1.5); ctx.setLineDash(phase: 0, lengths: [4, 3])
                    ctx.addPath(path); ctx.fillPath(); ctx.addPath(path); ctx.strokePath()
                }
                b.attachment(blank, extra: [.litextLineDrawingAction: painter])
                b.add(" to see onTapAttachment fire.")
            }
        }

        func shuffle() {
            values = values.map { _ in Double.random(in: 0.15 ... 1) }
        }

        func recordTap(on attachment: TextLabel.Attachment) {
            let name = (attachment as? NamedAttachment)?.name ?? "unnamed"
            if name == "blank" {
                blankTaps += 1
            }
            lastTap = name == "blank" ? "blank (\(blankTaps)×)" : name
        }
    }

    private struct MiniChart: View {
        let model: Model
        var body: some View {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(model.values.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.gradient).frame(maxHeight: .infinity, alignment: .bottom).scaleEffect(x: 1, y: model.values[i], anchor: .bottom)
                }
            }
            .padding(2).background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.12)))
        }
    }

    private struct LikeChip: View {
        let model: Model
        var body: some View {
            Button { model.likes += 1 } label: {
                Label("\(model.likes)", systemImage: "heart.fill").font(.caption.weight(.semibold).monospacedDigit()).lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Capsule().fill(Color.pink.opacity(0.18))).foregroundStyle(.pink).contentShape(Capsule())
            }
            .buttonStyle(.plain).accessibilityIdentifier("demo.swiftUIAttachments.like")
        }
    }

    @State private var model = Model()
    @State private var isSelectable = true

    var body: some View {
        CatalogPageScaffold(.swiftUIAttachments) {
            TextLabel(attributedString: model.text).selectable(isSelectable)
                .onTapAttachment { model.recordTap(on: $0) }.onSelectionChange { model.selectedText = $0 ?? "none" }
                .accessibilityIdentifier("demo.swiftUIAttachments.label")
        } controls: {
            Toggle("Selectable", isOn: $isSelectable)
            Button("Shuffle the chart") { withAnimation(.snappy) { model.shuffle() } }.accessibilityIdentifier("demo.swiftUIAttachments.shuffle")
            ReadoutList([
                ("Likes (SwiftUI button)", "\(model.likes)", "state.swiftUIAttachments.likes"),
                ("onTapAttachment", model.lastTap, "state.swiftUIAttachments.tap"),
                ("Selected text", model.selectedText, "state.swiftUIAttachments.selection"),
            ])
            CatalogNote("The dashed blank is an attachment with no view, painted by a LineDrawingAction: the label receives its taps, so onTapAttachment fires. Taps on a hosted view go to that view, which is why the heart is a SwiftUI Button.")
        }
    }
}

struct AttachmentLifecyclePage: View {
    final class WeakView { weak var view: PlatformView?; init(_ v: PlatformView) {
        view = v
    } }

    @Observable
    final class Model {
        private(set) var text = NSAttributedString()
        private(set) var created = 0
        private(set) var alive = 0
        private(set) var attachmentCount = 0
        private(set) var lastEvent = "none"
        @ObservationIgnored private var attachments: [TextLabel.Attachment] = []
        @ObservationIgnored private var createdViews: [WeakView] = []
        @ObservationIgnored private var wordingIndex = 0
        private static let size = CGSize(width: 24, height: 24)
        private static let colors: [PlatformColor] = [.systemBlue, .systemGreen, .systemOrange, .systemPink, .systemPurple, .systemTeal]
        private static let wordings = [
            ["One", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"],
            ["Alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta", "iota", "kappa", "lambda", "mu"],
            ["Red", "orange", "yellow", "green", "teal", "blue", "indigo", "violet", "pink", "brown", "gray", "black"],
        ]

        init() {
            replace(count: 4)
        }

        func replace(count: Int) {
            attachments = (0 ..< count).map { i in
                created += 1
                let v = CatalogAttachmentViews.symbol("\(created % 50).circle.fill", color: Self.colors[i % Self.colors.count], size: Self.size)
                createdViews.append(WeakView(v))
                let att = TextLabel.Attachment(size: Self.size, view: v); att.descent = 6; return att
            }
            rebuild("\(count) new views")
        }

        func reword() {
            wordingIndex = (wordingIndex + 1) % Self.wordings.count; rebuild(attachments.isEmpty ? "reworded" : "reworded, \(attachments.count) views kept")
        }

        func removeAll() {
            attachments = []; rebuild("removed all")
        }

        func refreshAlive() {
            createdViews.removeAll { $0.view == nil }; if alive != createdViews.count {
                alive = createdViews.count
            }
        }

        private func rebuild(_ event: String) {
            let words = Self.wordings[wordingIndex]
            text = AttrBuilder.build { b in
                if attachments.isEmpty {
                    b.add("No attachments in this text, so the label shows no views.")
                } else {
                    for (i, att) in attachments.enumerated() {
                        b.add("\(words[i % words.count]) "); b.attachment(att); b.add(i == attachments.count - 1 ? "." : ", ")
                    }
                }
            }
            attachmentCount = attachments.count; lastEvent = event
            Task { @MainActor [weak self] in try? await Task.sleep(for: .milliseconds(50)); self?.refreshAlive() }
        }
    }

    @State private var model = Model()
    @State private var count = 4.0
    @State private var autoReplaces = false

    var body: some View {
        CatalogPageScaffold(.attachmentLifecycle) {
            PlatformViewHost.label { $0.setTextIfNeeded(model.text) }.accessibilityIdentifier("demo.attachmentLifecycle.label")
        } controls: {
            CatalogSlider("Attachments", value: $count, in: 1 ... 12, step: 1) { "\(Int($0))" }
            ViewThatFits(in: .horizontal) { HStack { buttons }; VStack(alignment: .leading) { buttons } }
            Toggle("Replace automatically", isOn: $autoReplaces)
            ReadoutList([
                ("Views alive", "\(model.alive)", "state.attachmentLifecycle.alive"),
                ("Views created", "\(model.created)", "state.attachmentLifecycle.created"),
                ("In the text", "\(model.attachmentCount)", "state.attachmentLifecycle.inText"),
                ("Last change", model.lastEvent, "state.attachmentLifecycle.event"),
            ])
            CatalogNote("CoreText keeps the attributes of the last string it typeset on each thread, so on iOS the views of the previous text can stay alive until the next string is typeset. The count settles one change later.", systemImage: "info.circle")
        }
        .onChange(of: count) { _, n in model.replace(count: Int(n)) }
        .task(id: autoReplaces) {
            var tick = 0
            while !Task.isCancelled {
                model.refreshAlive()
                if autoReplaces, tick % 3 == 2 {
                    if tick % 6 == 2 {
                        model.replace(count: Int(count))
                    } else {
                        model.reword()
                    }
                }
                tick += 1; try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button("New attachments") { model.replace(count: Int(count)) }.accessibilityIdentifier("demo.attachmentLifecycle.new")
        Button("Reword, keep attachments") { model.reword() }.accessibilityIdentifier("demo.attachmentLifecycle.reword")
        Button("Remove all") { model.removeAll() }.accessibilityIdentifier("demo.attachmentLifecycle.remove")
    }
}
