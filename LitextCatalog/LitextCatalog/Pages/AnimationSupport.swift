#if !os(tvOS) && !os(watchOS)
    import Litext
    import LitextAnimation
    import Observation
    import SwiftUI

    #if canImport(UIKit)
        import UIKit
    #elseif canImport(AppKit)
        import AppKit
    #endif

    struct StreamingScript {
        enum Style { case heading, body, bold, italic, code, link, strike, bullet }
        let text: NSAttributedString, tokenEnds: [Int]

        func prefix(tokens count: Int) -> NSAttributedString {
            count > 0 ? text.attributedSubstring(from: NSRange(location: 0, length: tokenEnds[min(count, tokenEnds.count) - 1])) : NSAttributedString()
        }

        private static let reply: [(Style, String)] = [
            (.heading, "Streaming with Litext\n"),
            (.body, "Each chunk a model sends lands at the end of the label, and only the "), (.bold, "new characters"),
            (.body, " animate. Text that arrived earlier stays exactly where it was, so the reader never loses their place. "), (.italic, "Nothing above the cursor is redrawn.\n"),
            (.bullet, "• Styled runs: "), (.code, "CTRunDraw"), (.bullet, " draws each stretch of glyphs at its own opacity.\n"),
            (.bullet, "• Links like "), (.link, "the Litext repository"), (.bullet, " keep their underline while they fade.\n"),
            (.bullet, "• Edits too: "), (.strike, "struck-through drafts"), (.bullet, " fade with their line.\n"),
            (.body, "流式输出的中文也会逐字淡入，标点、全角空格和换行都不会打乱节奏。日本語のかな混じり文も同じように表示されます。\n"),
            (.body, "Emoji arrive whole, never half a sequence: 👩‍💻 🧑🏽‍🚀 🇯🇵 ❤️‍🔥 — and mixed scripts like שלום or مرحبا keep their direction. "), (.bold, "Done."),
        ]

        static func make(fontSize: CGFloat = 17) -> StreamingScript {
            let para = makeParagraphStyle { $0.lineSpacing = 4; $0.paragraphSpacing = 8 }
            let bullet = makeParagraphStyle { $0.lineSpacing = 4; $0.paragraphSpacing = 4; $0.headIndent = fontSize }
            let text = AttrBuilder.build(size: fontSize, paragraph: para) { b in
                for (style, s) in reply {
                    switch style {
                    case .heading: b.add(s, font: .systemFont(ofSize: fontSize * 1.35, weight: .bold))
                    case .body: b.add(s)
                    case .bold: b.add(s, font: .systemFont(ofSize: fontSize, weight: .semibold))
                    case .italic: b.add(s, font: .catalogFont(ofSize: fontSize, italic: true), color: .secondaryLabel)
                    case .code: b.add(s, font: .monospacedSystemFont(ofSize: fontSize * 0.9, weight: .medium), color: .systemPink, extra: [.paragraphStyle: bullet])
                    case .link: b.link(s, url: "https://github.com/Lakr233/Litext", color: .link, extra: [.underlineStyle: NSUnderlineStyle.single.rawValue, .paragraphStyle: bullet])
                    case .strike: b.add(s, color: .secondaryLabel, extra: [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .paragraphStyle: bullet])
                    case .bullet: b.add(s, extra: [.paragraphStyle: bullet])
                    }
                }
            }
            var ends: [Int] = [], offset = 0, current = 0, cjk = 0, prev: Character?
            for ch in text.string {
                let len = ch.utf16.count, isWord = ch.isLetter && ch.unicodeScalars.allSatisfy { $0.value < 0x2E80 }, isCJK = ch.unicodeScalars.contains { $0.value >= 0x2E80 && $0.value < 0xFFEF }
                if !(prev.map { isWord ? ($0.isLetter || $0 == " ") : (isCJK ? cjk == 1 : false) } ?? true), current > 0 {
                    ends.append(offset); current = 0; cjk = 0
                }
                offset += len; current += len; cjk = isCJK ? cjk + 1 : 0; prev = ch
            }
            if current > 0 {
                ends.append(offset)
            }
            return StreamingScript(text: text, tokenEnds: ends)
        }
    }

    @Observable
    final class AnimatableLabelDriver {
        private(set) var isAnimating = false
        private(set) var animationStarts = 0
        private(set) var revision = 0
        @ObservationIgnored private(set) weak var label: LTXAnimatableLabel?
        @ObservationIgnored private var observation: NSKeyValueObservation?

        func attach(_ label: LTXAnimatableLabel) {
            self.label = label
            observation = label.observe(\.isAnimating, options: [.new]) { [weak self] _, change in
                let active = change.newValue ?? false
                MainActor.assumeIsolated {
                    guard let self, active != self.isAnimating else { return }
                    self.isAnimating = active
                    if active {
                        self.animationStarts += 1
                    }
                }
            }
        }

        func setText(_ text: NSAttributedString, animated: Bool? = nil) {
            guard let label else { return }
            if let animated {
                label.setAttributedText(text, animated: animated)
            } else {
                label.attributedText = text
            }
            revision += 1
        }

        func update(_ body: (LTXAnimatableLabel) -> Void) {
            guard let label else { return }; body(label); revision += 1
        }
    }

    struct DrivenAnimatableLabel: View {
        let driver: AnimatableLabelDriver
        let make: () -> LTXAnimatableLabel
        var body: some View {
            let rev = driver.revision
            PlatformViewHost.label(make: { let l = make(); driver.attach(l); return l }, update: { _ in _ = rev })
        }
    }

    struct AnimatableText: View {
        var text: NSAttributedString
        var animator: (any LTXTextAnimator)?
        var policy: (any LTXAnimationPolicy)?
        var identity: AnyHashable?

        var body: some View {
            PlatformViewHost<LTXAnimatableLabel>.label { label in
                if label.animator !== animator {
                    label.animator = animator
                }
                if let policy {
                    label.animationPolicy = policy
                }
                label.animationIdentity = identity; label.attributedText = text
            }
        }
    }

    enum AnimationPageText {
        static func render(_ s: String, color: PlatformColor = .label, size: CGFloat = 19) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: PlatformFont.systemFont(ofSize: size), .foregroundColor: color])
        }

        static var prefersReducedMotion: Bool {
            #if canImport(UIKit)
                UIAccessibility.isReduceMotionEnabled
            #else
                NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            #endif
        }

        static var reducedMotionSetting: String {
            #if os(macOS) || targetEnvironment(macCatalyst)
                "System Settings › Accessibility › Display › Reduce motion"
            #else
                "Settings › Accessibility › Motion › Reduce Motion"
            #endif
        }
    }

    struct FlagGrid: View {
        let flags: [(String, Bool)]
        var body: some View {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(flags, id: \.0) { name, value in
                    Label { Text(name).font(.callout.monospaced()).foregroundStyle(value ? .primary : .secondary) } icon: {
                        Image(systemName: value ? "checkmark.circle.fill" : "circle").foregroundStyle(value ? Color.green : .secondary)
                    }
                    .accessibilityElement(children: .combine).accessibilityValue(value ? "true" : "false")
                }
            }
        }
    }
#endif
