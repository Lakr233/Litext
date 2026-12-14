import Foundation

nonisolated enum CatalogGroup: String, CaseIterable, Identifiable, Sendable {
    case basics, typography, international, interaction, attachments, layout, listsAndPerformance, animation

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .basics: "Basics"
        case .typography: "Typography"
        case .international: "International"
        case .interaction: "Interaction"
        case .attachments: "Attachments"
        case .layout: "Layout"
        case .listsAndPerformance: "Lists & Performance"
        case .animation: "Animation"
        }
    }

    var pages: [CatalogPageID] {
        CatalogPageID.allCases.filter { $0.group == self }
    }
}

nonisolated enum CatalogPageID: String, CaseIterable, Identifiable, Hashable, Sendable {
    case plainText = "basics.plainText", swiftUILabel = "basics.swiftUI", labelView = "basics.labelView", markdown = "basics.markdown"
    case fonts = "typography.fonts", colors = "typography.colors", kerning = "typography.kerning", paragraphStyle = "typography.paragraph", decorations = "typography.decorations", shadows = "typography.shadows", baselineOffset = "typography.baseline", lineBreaking = "typography.lineBreaking"
    case cjk = "international.cjk", bidi = "international.bidi", emoji = "international.emoji", combiningMarks = "international.combiningMarks", verticalMetrics = "international.verticalMetrics"
    case links = "interaction.links", selection = "interaction.selection", hitTesting = "interaction.hitTesting", contextMenu = "interaction.contextMenu"
    case viewAttachments = "attachments.views", attachmentDescent = "attachments.descent", inlineControls = "attachments.controls", swiftUIAttachments = "attachments.swiftUI", attachmentLifecycle = "attachments.lifecycle"
    case sizing = "layout.sizing", resizableContainer = "layout.resizable", geometry = "layout.geometry", customLayout = "layout.customLayout", lineDrawingAction = "layout.lineDrawing", offscreenRendering = "layout.offscreen"
    case selectionTable = "lists.table", showcaseDocument = "lists.document", layoutTiming = "lists.timing"
    case streaming = "animation.streaming", numericTransition = "animation.numeric", cellReuse = "animation.reuse", animationPolicy = "animation.policy", animationControl = "animation.control", customAnimator = "animation.customAnimator"

    var id: Self {
        self
    }

    var group: CatalogGroup {
        spec.group
    }

    var title: String {
        spec.title
    }

    var summary: String {
        spec.summary
    }

    var systemImage: String {
        spec.image
    }

    private var spec: (group: CatalogGroup, title: String, summary: String, image: String) {
        switch self {
        case .plainText:
            (.basics, "Plain Text", "A string with a font and a color, measured and drawn by CoreText alone.", "textformat")
        case .swiftUILabel:
            (.basics, "SwiftUI TextLabel", "TextLabel, the SwiftUI view, with its modifiers for selection, links, attachments and the selection color.", "swift")
        case .labelView:
            (.basics, "TextLabelView", "TextLabelView, the UIKit and AppKit view, set up in code and hosted here through a representable.", "rectangle.and.text.magnifyingglass")
        case .markdown:
            (.basics, "Markdown", "Foundation parses Markdown into an AttributedString; TextLabel shows the result once its runs carry fonts.", "number")
        case .fonts:
            (.typography, "Fonts & Traits", "System and custom fonts, weights, italic and bold traits, monospaced digits and text styles.", "textformat.size")
        case .colors:
            (.typography, "Colors", "Foreground colors, dynamic system colors that follow dark mode, and colors per run.", "paintpalette")
        case .kerning:
            (.typography, "Kerning & Tracking", "The kern attribute tightens or loosens the spacing between characters.", "arrow.left.and.right.text.vertical")
        case .paragraphStyle:
            (.typography, "Paragraph Style", "Alignment, line spacing, line height multiple, minimum and maximum line height, indents and paragraph spacing.", "text.alignleft")
        case .decorations:
            (.typography, "Underline & Strikethrough", "Underline and strikethrough styles, patterns and colors, drawn by CoreText.", "underline")
        case .shadows:
            (.typography, "Shadows", "Text shadows with an offset, a blur radius and a color.", "shadow")
        case .baselineOffset:
            (.typography, "Baseline Offset", "Raising and lowering runs off the baseline, for superscripts, subscripts and footnote marks.", "textformat.superscript")
        case .lineBreaking:
            (.typography, "Line Breaking", "How lines break: by word or by character, hyphenation, and long unbreakable words.", "text.word.spacing")
        case .cjk:
            (.international, "Chinese, Japanese & Korean", "Chinese, Japanese and Korean text, mixed with Latin, with line breaking that follows each script's rules.", "character.textbox")
        case .bidi:
            (.international, "Right-to-Left & Bidi", "Arabic and Hebrew laid out right to left, and mixed with left-to-right text and numbers in one line.", "character.bubble")
        case .emoji:
            (.international, "Emoji", "ZWJ sequences, flags, skin tones and keycaps, each selected and hit-tested as one character.", "face.smiling")
        case .combiningMarks:
            (.international, "Combining Marks", "Combining accents, stacked diacritics, Thai and Devanagari marks, kept with their base characters.", "textformat.characters")
        case .verticalMetrics:
            (.international, "Vertical Metrics", "Scripts and fonts with tall ascenders and deep descenders, and how the label sizes lines around them.", "arrow.up.and.down.text.horizontal")
        case .links:
            (.interaction, "Links", "Links in an attributed string: tap or click handlers, the highlight color and its corner radius.", "link")
        case .selection:
            (.interaction, "Selection", "Selecting text with touch, mouse and keyboard; selecting a word, a line or everything in code; copying.", "selection.pin.in.out")
        case .hitTesting:
            (.interaction, "Hit Testing", "Finding the character and the link or attachment under a point, as the pointer moves or a finger taps.", "hand.point.up.left")
        case .contextMenu:
            (.interaction, "Context Menu", "The menu a selection shows, and the delegate hooks that replace or extend it.", "contextualmenu.and.cursorarrow")
        case .viewAttachments:
            (.attachments, "View Attachments", "Views of any size placed inline, flowing with the text and wrapping with it.", "photo")
        case .attachmentDescent:
            (.attachments, "Attachment Descent", "An attachment's descent decides how far it hangs below the baseline.", "arrow.down.to.line")
        case .inlineControls:
            (.attachments, "Inline Controls", "Buttons, switches and other live controls inside a line of text.", "switch.2")
        case .swiftUIAttachments:
            (.attachments, "SwiftUI Attachments", "SwiftUI views hosted inline as attachments.", "square.on.square")
        case .attachmentLifecycle:
            (.attachments, "Attachment Lifecycle", "When attachment views are added, reused and released as the text changes.", "arrow.triangle.2.circlepath")
        case .sizing:
            (.layout, "Sizing", "sizeThatFits, intrinsicContentSize and preferredMaxLayoutWidth, and how they agree.", "arrow.up.left.and.arrow.down.right")
        case .resizableContainer:
            (.layout, "Resizable Container", "Text reflowing as its container narrows and widens.", "rectangle.expand.vertical")
        case .geometry:
            (.layout, "Line & Run Geometry", "Line rects, baselines and run rects from the layout, drawn over the text.", "ruler")
        case .customLayout:
            (.layout, "Custom Layout", "A TextLabel.Layout subclass returned from makeTextLayout, overriding draw(line:at:in:).", "square.3.layers.3d")
        case .lineDrawingAction:
            (.layout, "Line Drawing Action", "A LineDrawingAction attribute draws extra content along every line its range touches.", "scribble")
        case .offscreenRendering:
            (.layout, "Offscreen Rendering", "TextLabel.Layout used without a view: measured and drawn into a bitmap context.", "photo.on.rectangle")
        case .selectionTable:
            (.listsAndPerformance, "Selection Across Cells", "Cells that share one TextSelectionGroup, so a selection runs from one cell into the next.", "tablecells")
        case .showcaseDocument:
            (.listsAndPerformance, "Showcase Document", "One rich document in one label: styles, links, attachments, bidi text and custom drawing together.", "doc.richtext")
        case .layoutTiming:
            (.listsAndPerformance, "Layout Timing", "How long measuring, laying out and drawing take as the text grows.", "stopwatch")
        case .streaming:
            (.animation, "Streaming Text", "Simulated model output that fades in as it arrives, with LTXFadeInAnimator or LTXFadeUpAnimator.", "text.bubble")
        case .numericTransition:
            (.animation, "Numeric Transition", "A title and a counter that roll from one value to the next, with LTXNumericTransitionAnimator.", "textformat.123")
        case .cellReuse:
            (.animation, "Cell Reuse", "Reused cells show their text at once while one row keeps streaming.", "list.bullet.rectangle")
        case .animationPolicy:
            (.animation, "Animation Policy", "Which changes animate: the default policy, a closure policy, and reduced motion.", "checklist")
        case .animationControl:
            (.animation, "Animation Control", "finishAnimations(), isAnimating, setAttributedText(_:animated:) and the frame rate range.", "slider.horizontal.3")
        case .customAnimator:
            (.animation, "Custom Animator", "A minimal LTXTextAnimator written from scratch, to show the protocol's moving parts.", "wand.and.stars")
        }
    }
}
