import SwiftUI

struct CatalogRootView: View {
    @State private var selection: CatalogPageID? = CatalogLaunchOptions.current.page
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $selection) {
                ForEach(CatalogGroup.allCases) { group in
                    Section(group.title) {
                        ForEach(group.pages) { page in
                            NavigationLink(value: page) { Label(page.title, systemImage: page.systemImage) }
                                .accessibilityHint(page.summary)
                                .accessibilityIdentifier("catalog.page.\(page.rawValue)")
                        }
                    }
                }
            }
            .navigationTitle("Litext")
            #if os(macOS)
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
            #endif
        } detail: {
            NavigationStack {
                if let selection {
                    selection.content.id(selection)
                } else {
                    ContentUnavailableView { Label("Litext Catalog", systemImage: "textformat") } description: {
                        Text("Pick a page to see one part of Litext at work: its explanation, a live demo, and the controls that matter.")
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 720, minHeight: 480)
        #endif
    }
}

extension CatalogPageID {
    var content: AnyView {
        switch self {
        case .plainText: AnyView(PlainTextPage())
        case .swiftUILabel: AnyView(SwiftUILabelPage())
        case .labelView: AnyView(LabelViewPage())
        case .markdown: AnyView(MarkdownPage())
        case .fonts: AnyView(FontsPage())
        case .colors: AnyView(ColorsPage())
        case .kerning: AnyView(KerningPage())
        case .paragraphStyle: AnyView(ParagraphStylePage())
        case .decorations: AnyView(DecorationsPage())
        case .shadows: AnyView(ShadowsPage())
        case .baselineOffset: AnyView(BaselineOffsetPage())
        case .lineBreaking: AnyView(LineBreakingPage())
        case .cjk: AnyView(CJKPage())
        case .bidi: AnyView(BidiPage())
        case .emoji: AnyView(EmojiPage())
        case .combiningMarks: AnyView(CombiningMarksPage())
        case .verticalMetrics: AnyView(VerticalMetricsPage())
        case .links: AnyView(LinksPage())
        case .selection: AnyView(SelectionPage())
        case .hitTesting: AnyView(HitTestingPage())
        case .viewAttachments: AnyView(ViewAttachmentsPage())
        case .attachmentDescent: AnyView(AttachmentDescentPage())
        case .inlineControls: AnyView(InlineControlsPage())
        case .swiftUIAttachments: AnyView(SwiftUIAttachmentsPage())
        case .attachmentLifecycle: AnyView(AttachmentLifecyclePage())
        case .sizing: AnyView(SizingPage())
        case .resizableContainer: AnyView(ResizableContainerPage())
        case .geometry: AnyView(GeometryPage())
        case .customLayout: AnyView(CustomLayoutPage())
        case .lineDrawingAction: AnyView(LineDrawingActionPage())
        case .offscreenRendering: AnyView(OffscreenRenderingPage())
        case .selectionTable: AnyView(SelectionTablePage())
        case .showcaseDocument: AnyView(ShowcaseDocumentPage())
        case .layoutTiming: AnyView(LayoutTimingPage())
        case .contextMenu:
            #if os(tvOS)
                AnyView(CatalogUnavailableView(page: self, reason: "tvOS has no edit or context menu, so TextLabelViewDelegate has no menu hook there."))
            #else
                AnyView(ContextMenuPage())
            #endif
        case .streaming, .numericTransition, .cellReuse, .animationPolicy, .animationControl, .customAnimator:
            #if os(tvOS)
                AnyView(CatalogUnavailableView(page: self, reason: "The animation pages need sliders and toggles, which tvOS does not have."))
            #else
                switch self {
                case .streaming: AnyView(StreamingPage())
                case .numericTransition: AnyView(NumericTransitionPage())
                case .cellReuse: AnyView(CellReusePage())
                case .animationPolicy: AnyView(AnimationPolicyPage())
                case .animationControl: AnyView(AnimationControlPage())
                default: AnyView(CustomAnimatorPage())
                }
            #endif
        }
    }
}

struct CatalogPageScaffold<Demo: View, Controls: View>: View {
    let page: CatalogPageID
    var demoInsets: CGFloat = 16
    @ViewBuilder let demo: Demo
    @ViewBuilder let controls: Controls

    init(_ page: CatalogPageID, demoInsets: CGFloat = 16, @ViewBuilder demo: () -> Demo, @ViewBuilder controls: () -> Controls) {
        self.page = page; self.demoInsets = demoInsets; self.demo = demo(); self.controls = controls()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(page.summary).font(.callout).foregroundStyle(.secondary).accessibilityIdentifier("catalog.summary")
                demo
                    .padding(demoInsets).frame(maxWidth: .infinity, alignment: .leading)
                    .background(CatalogStyle.cardBackground, in: RoundedRectangle(cornerRadius: CatalogStyle.cornerRadius))
                    .accessibilityElement(children: .contain).accessibilityIdentifier("catalog.demo")
                if Controls.self != EmptyView.self {
                    VStack(alignment: .leading, spacing: 12) { Text("Controls").font(.headline); controls }
                        .accessibilityElement(children: .contain).accessibilityIdentifier("catalog.controls")
                }
            }
            .frame(maxWidth: CatalogStyle.readableWidth, alignment: .leading).frame(maxWidth: .infinity).padding(20)
        }
        .catalogNavigationTitle(page.title)
    }
}

extension CatalogPageScaffold where Controls == EmptyView {
    init(_ page: CatalogPageID, demoInsets: CGFloat = 16, @ViewBuilder demo: () -> Demo) {
        self.init(page, demoInsets: demoInsets, demo: demo) { EmptyView() }
    }
}

struct CatalogFillScaffold<Content: View>: View {
    let page: CatalogPageID
    @ViewBuilder let content: Content
    @State private var isHeaderExpanded = true

    init(_ page: CatalogPageID, @ViewBuilder content: () -> Content) {
        self.page = page; self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            if isHeaderExpanded {
                Text(page.summary).font(.callout).foregroundStyle(.secondary).accessibilityIdentifier("catalog.summary")
                    .frame(maxWidth: CatalogStyle.readableWidth, alignment: .leading).frame(maxWidth: .infinity)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                Divider()
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .catalogNavigationTitle(page.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { withAnimation { isHeaderExpanded.toggle() } } label: {
                    Label(isHeaderExpanded ? "Hide Explanation" : "Show Explanation", systemImage: isHeaderExpanded ? "info.circle.fill" : "info.circle")
                }
                .accessibilityIdentifier("catalog.toggleHeader")
            }
        }
    }
}

enum CatalogStyle {
    static let readableWidth: CGFloat = 760, cornerRadius: CGFloat = 14
    #if os(tvOS)
        static let cardBackground = Color.gray.opacity(0.15)
    #else
        static let cardBackground = Color.secondary.opacity(0.08)
    #endif
}

extension View {
    func catalogNavigationTitle(_ title: String) -> some View {
        navigationTitle(title)
        #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    func catalogBarBackground() -> some View {
        #if os(tvOS)
            background(.regularMaterial)
        #else
            background(.bar)
        #endif
    }
}

struct CatalogSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    var format: (Double) -> String

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil, format: @escaping (Double) -> String = { $0.formatted(.number.precision(.fractionLength(0 ... 2))) }) {
        self.title = title; _value = value; self.range = range; self.step = step; self.format = format
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title); Spacer(); Text(format(value)).font(.callout.monospacedDigit()).foregroundStyle(.secondary) }
            #if os(tvOS)
                HStack {
                    Button("−") { nudge(-1) }; Button("+") { nudge(1) }
                }
            #else
                if let step {
                    Slider(value: $value, in: range, step: step).accessibilityLabel(title)
                } else {
                    Slider(value: $value, in: range).accessibilityLabel(title)
                }
            #endif
        }
    }

    #if os(tvOS)
        private func nudge(_ dir: Double) {
            value = min(max(value + dir * (step ?? (range.upperBound - range.lowerBound) / 20), range.lowerBound), range.upperBound)
        }
    #endif
}

struct CatalogPicker<Option: Hashable>: View {
    let title: String
    @Binding var selection: Option
    let options: [Option]
    var menu = false
    let label: (Option) -> String

    init(_ title: String, selection: Binding<Option>, options: [Option], menu: Bool = false, label: @escaping (Option) -> String) {
        self.title = title; _selection = selection; self.options = options; self.menu = menu; self.label = label
    }

    var body: some View {
        let picker = Picker(title, selection: $selection) { ForEach(options, id: \.self) { Text(label($0)).tag($0) } }.labelsHidden()
        if menu {
            HStack { Text(title); Spacer(minLength: 12); picker.fixedSize() }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                #if os(tvOS) || os(watchOS)
                    picker.pickerStyle(.automatic)
                #else
                    picker.pickerStyle(.segmented)
                #endif
            }
        }
    }
}

extension CatalogPicker where Option == Int {
    init(_ title: String, index: Binding<Int>, titles: [String], menu: Bool = false) {
        self.init(title, selection: index, options: Array(titles.indices), menu: menu) { titles[$0] }
    }
}

struct CatalogReadout: View {
    let title: String, value: String
    var identifier: String?
    init(_ title: String, value: String, identifier: String? = nil) {
        self.title = title; self.value = value; self.identifier = identifier
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).font(.callout.monospaced()).multilineTextAlignment(.trailing).lineLimit(3).truncationMode(.middle)
                .accessibilityIdentifier(identifier ?? "readout.\(title)")
        }
        .font(.callout)
    }
}

struct ReadoutList: View {
    let items: [(String, String, String?)]
    init(_ items: [(String, String, String?)]) {
        self.items = items
    }

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in CatalogReadout(item.0, value: item.1, identifier: item.2) }
    }
}

struct CatalogNote: View {
    let text: String, systemImage: String
    init(_ text: String, systemImage: String = "lightbulb") {
        self.text = text; self.systemImage = systemImage
    }

    var body: some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: systemImage) }
            .font(.footnote).foregroundStyle(.secondary)
    }
}

struct CatalogUnavailableView: View {
    let page: CatalogPageID, reason: String
    var body: some View {
        ContentUnavailableView { Label(page.title, systemImage: page.systemImage) } description: { Text(reason) }
            .catalogNavigationTitle(page.title)
    }
}
