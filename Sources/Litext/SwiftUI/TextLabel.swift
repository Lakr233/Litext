import SwiftUI

#if !os(watchOS)
    /// Rich text label for SwiftUI backed by `TextLabelView`.
    @preconcurrency @MainActor
    public struct TextLabel {
        private let content: Content
        private var isSelectable = false
        private var selectionBackgroundColor: PlatformColor?
        private var onTapLink: ((URL) -> Void)?
        private var onTapAttachment: ((TextLabel.Attachment) -> Void)?
        private var onSelectionChange: ((String?) -> Void)?

        public func makeCoordinator() -> Coordinator {
            Coordinator(onTapLink: onTapLink, onSelectionChange: onSelectionChange)
        }

        private func updating(_ mutate: (inout Self) -> Void) -> Self {
            var copy = self
            mutate(&copy)
            return copy
        }

        private func makeLabel(coordinator: Coordinator) -> TextLabelView {
            let label = TextLabelView()
            label.delegate = coordinator
            label.setContentHuggingPriority(.required, for: .vertical)
            label.setContentCompressionResistancePriority(.required, for: .vertical)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return label
        }

        private func apply(to label: TextLabelView, environment: EnvironmentValues, coordinator: Coordinator) {
            coordinator.onTapLink = onTapLink
            coordinator.onTapAttachment = onTapAttachment
            coordinator.onSelectionChange = onSelectionChange
            // Hold selection callbacks until the update finishes so they never mutate SwiftUI state mid-update.
            coordinator.isApplyingUpdate = true
            defer { coordinator.isApplyingUpdate = false }
            let resolved = content.resolve(bundle: environment.litextBundle)
            if !label.attributedText.isEqual(to: resolved) {
                label.attributedText = resolved
            }
            label.isSelectable = isSelectable
            label.selectionBackgroundColor = selectionBackgroundColor
        }

        @available(iOS 16.0, macCatalyst 16.0, tvOS 16.0, visionOS 1.0, macOS 13.0, *)
        private func fittingSize(for proposal: ProposedViewSize, label: TextLabelView) -> CGSize? {
            guard let width = proposal.width, width.isValidLayoutDimension, width > 0 else { return nil }
            let suggested = label.textLayout.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            return CGSize(width: width, height: label.pixelCeil(suggested.height))
        }
    }

    #if canImport(UIKit)
        extension TextLabel: UIViewRepresentable {
            public func makeUIView(context: Context) -> TextLabelView {
                makeLabel(coordinator: context.coordinator)
            }

            public func updateUIView(_ uiView: TextLabelView, context: Context) {
                apply(to: uiView, environment: context.environment, coordinator: context.coordinator)
            }

            @available(iOS 16.0, macCatalyst 16.0, tvOS 16.0, visionOS 1.0, *)
            public func sizeThatFits(_ proposal: ProposedViewSize, uiView: TextLabelView, context _: Context) -> CGSize? {
                fittingSize(for: proposal, label: uiView)
            }
        }
    #elseif canImport(AppKit)
        extension TextLabel: NSViewRepresentable {
            public func makeNSView(context: Context) -> TextLabelView {
                makeLabel(coordinator: context.coordinator)
            }

            public func updateNSView(_ nsView: TextLabelView, context: Context) {
                apply(to: nsView, environment: context.environment, coordinator: context.coordinator)
            }

            @available(macOS 13.0, *)
            public func sizeThatFits(_ proposal: ProposedViewSize, nsView: TextLabelView, context _: Context) -> CGSize? {
                fittingSize(for: proposal, label: nsView)
            }
        }
    #endif

    public extension TextLabel {
        /// Enables or disables text selection.
        func selectable(_ enabled: Bool = true) -> TextLabel {
            updating { $0.isSelectable = enabled }
        }

        /// Sets a handler for link taps.
        func onTapLink(_ action: @escaping (URL) -> Void) -> TextLabel {
            updating { $0.onTapLink = action }
        }

        /// Sets a handler for taps on attachments; without one, linked attachments still open their link.
        func onTapAttachment(_ action: @escaping (TextLabel.Attachment) -> Void) -> TextLabel {
            updating { $0.onTapAttachment = action }
        }

        /// Sets a handler for selection changes.
        func onSelectionChange(_ action: @escaping (String?) -> Void) -> TextLabel {
            updating { $0.onSelectionChange = action }
        }

        /// Sets the selection background color, or `nil` for the default.
        func selectionBackgroundColor(_ color: PlatformColor?) -> TextLabel {
            updating { $0.selectionBackgroundColor = color }
        }

        /// Relays `TextLabelViewDelegate` callbacks to the modifiers' handlers.
        final class Coordinator: NSObject, TextLabelViewDelegate {
            var onTapLink: ((URL) -> Void)?
            var onTapAttachment: ((TextLabel.Attachment) -> Void)?
            var onSelectionChange: ((String?) -> Void)?
            var isApplyingUpdate = false
            private var pendingSelection: String??

            init(onTapLink: ((URL) -> Void)?, onSelectionChange: ((String?) -> Void)?) {
                self.onTapLink = onTapLink
                self.onSelectionChange = onSelectionChange
            }

            public func textLabelView(_: TextLabelView, didTapHighlightRegion region: TextLabel.HighlightRegion, at _: CGPoint) {
                if region.kind == .attachment, let onTapAttachment, let attachment = region.attributes[.litextAttachment] as? TextLabel.Attachment {
                    onTapAttachment(attachment)
                    return
                }
                guard let url = region.linkURL else { return }
                if let onTapLink {
                    onTapLink(url)
                } else {
                    #if os(macOS)
                        NSWorkspace.shared.open(url)
                    #elseif os(tvOS)
                        UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    #else
                        UIApplication.shared.open(url)
                    #endif
                }
            }

            public func textLabelView(_ label: TextLabelView, didChangeSelection _: NSRange?) {
                let selectedText = label.selectedPlainText()
                guard isApplyingUpdate else {
                    pendingSelection = nil
                    onSelectionChange?(selectedText)
                    return
                }
                let needsSchedule = pendingSelection == nil
                pendingSelection = .some(selectedText)
                guard needsSchedule else { return }
                Task { @MainActor [weak self] in
                    guard let self, let pending = pendingSelection else { return }
                    pendingSelection = nil
                    onSelectionChange?(pending)
                }
            }
        }
    }
#endif

#if os(watchOS)
    /// A read-only rich text label for watchOS rendered via CoreText into an off-screen bitmap.
    public struct TextLabel: View {
        private let content: Content

        public var body: some View {
            _TextLabelWatchBody(content: content)
        }
    }

    @MainActor
    private struct _TextLabelWatchBody: View {
        let content: Content

        @Environment(\.litextBundle) private var litextBundle
        @Environment(\.displayScale) private var displayScale
        @State private var layout = TextLabel.Layout(attributedString: .init())
        @State private var layoutSize = CGSize(width: 1, height: 1)
        @State private var renderedImage: CGImage?
        @State private var renderedScale: CGFloat = 1

        private struct LayoutKey: Equatable {
            let width: CGFloat
            let text: NSAttributedString
            let scale: CGFloat

            static func == (lhs: LayoutKey, rhs: LayoutKey) -> Bool {
                lhs.width == rhs.width && lhs.scale == rhs.scale && lhs.text.isEqual(to: rhs.text)
            }
        }

        private struct AttachmentItem: Identifiable {
            let id: Int
            let view: AnyView
            let viewRect: CGRect
        }

        private func makeAttachmentItems() -> [AttachmentItem] {
            layout.highlightRegions.compactMap { region in
                guard region.kind == .attachment, let attachment = region.attributes[.litextAttachment] as? TextLabel.Attachment, let swiftUIView = attachment.swiftUIView, let ctRect = region.rects.first else { return nil }
                return AttachmentItem(id: region.stringRange.location, view: swiftUIView, viewRect: layout.viewRect(fromLayoutRect: ctRect))
            }
        }

        var body: some View {
            let resolved = content.resolve(bundle: litextBundle)
            ZStack(alignment: .topLeading) {
                if let img = renderedImage {
                    Image(decorative: img, scale: renderedScale)
                }
                ForEach(makeAttachmentItems()) { item in
                    item.view
                        .frame(width: item.viewRect.width, height: item.viewRect.height)
                        .offset(x: item.viewRect.minX, y: item.viewRect.minY)
                }
            }
            .frame(height: max(1, layoutSize.height))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                GeometryReader { geo in
                    let key = LayoutKey(width: geo.size.width, text: resolved.copy() as! NSAttributedString, scale: displayScale)
                    Color.clear
                        .onAppear { updateLayout(for: key) }
                        .onChange(of: key) { updateLayout(for: $0) }
                }
            }
        }

        private func updateLayout(for key: LayoutKey) {
            guard key.width.isValidLayoutDimension, key.width > 0 else { return }
            let newLayout = TextLabel.Layout(attributedString: key.text)
            let suggested = newLayout.sizeThatFits(CGSize(width: key.width, height: .greatestFiniteMagnitude))
            let size = CGSize(width: key.width, height: max(1, suggested.height))
            newLayout.containerSize = size
            newLayout.updateHighlightRegions()
            layout = newLayout
            layoutSize = size
            renderedImage = renderToImage(layout: newLayout, size: size, scale: key.scale)
            renderedScale = key.scale
        }

        private func renderToImage(layout: TextLabel.Layout, size: CGSize, scale: CGFloat) -> CGImage? {
            guard size.isValidLayoutSize, scale.isFinite, scale > 0 else { return nil }
            let pw = Int((size.width * scale).rounded(.up))
            let ph = Int((size.height * scale).rounded(.up))
            let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard pw > 0, ph > 0, let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else { return nil }
            ctx.scaleBy(x: scale, y: scale)
            // Pre-flip raw bottom-left CGContext to match the top-left origin `draw(in:)` expects.
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            layout.draw(in: ctx)
            return ctx.makeImage()
        }
    }
#endif

public extension TextLabel {
    /// Creates a label with a localized string key.
    init(_ key: LocalizedStringKey, attributes: [NSAttributedString.Key: Any] = [:]) {
        content = .localizedKey(key, attributes: attributes)
    }

    /// Creates a label with a plain string.
    @_disfavoredOverload
    init(_ string: String, attributes: [NSAttributedString.Key: Any] = [:]) {
        content = .string(string, attributes: attributes)
    }

    /// Creates a label with an `NSAttributedString`.
    init(attributedString: NSAttributedString) {
        content = .attributedString(attributedString)
    }

    /// Creates a label with an `AttributedString`.
    init(attributedString: AttributedString) {
        content = .attributedString(NSAttributedString(attributedString))
    }
}

private enum Content {
    case attributedString(NSAttributedString)
    case localizedKey(LocalizedStringKey, attributes: [NSAttributedString.Key: Any])
    case string(String, attributes: [NSAttributedString.Key: Any])

    func resolve(bundle: Bundle?) -> NSAttributedString {
        switch self {
        case let .attributedString(attrString): attrString
        case let .localizedKey(key, attrs): NSAttributedString(string: key.resolve(bundle: bundle), attributes: Self.withDefaults(attrs))
        case let .string(text, attrs): NSAttributedString(string: text, attributes: Self.withDefaults(attrs))
        }
    }

    private static func withDefaults(_ attributes: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        #if os(watchOS)
            return attributes
        #else
            #if os(tvOS)
                let defaultFont = PlatformFont.preferredFont(forTextStyle: .body)
            #else
                let defaultFont = PlatformFont.systemFont(ofSize: PlatformFont.systemFontSize)
            #endif
            return [.font: defaultFont, .foregroundColor: PlatformColor.label].merging(attributes) { _, new in new }
        #endif
    }
}

extension LocalizedStringKey {
    /// Resolves plain localized keys only (interpolations are not preserved).
    func resolve(bundle: Bundle?) -> String {
        guard let key = Mirror(reflecting: self).children.first(where: { $0.label == "key" })?.value as? String else { return String(describing: self) }
        return NSLocalizedString(key, bundle: bundle ?? .main, comment: "")
    }
}

public extension EnvironmentValues {
    @Entry var litextBundle: Bundle?
}

public extension View {
    /// Sets the bundle used for localizing strings in `TextLabel`.
    func litextBundle(_ bundle: Bundle) -> some View {
        environment(\.litextBundle, bundle)
    }
}
