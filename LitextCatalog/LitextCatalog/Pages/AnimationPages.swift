#if !os(tvOS)
    import CoreText
    import DisplayLink
    import Litext
    import LitextAnimation
    import Observation
    import QuartzCore
    import SwiftUI

    #if canImport(UIKit)
        import UIKit
    #elseif canImport(AppKit)
        import AppKit
    #endif

    // MARK: - Streaming

    struct StreamingPage: View {
        @State private var script = StreamingScript.make()
        @State private var effect = CatalogLaunchOptions.current.streamingEffect ?? .fadeUp
        @State private var tokensPerSecond = 30.0
        @State private var isSlowMotion = CatalogLaunchOptions.current.isSlowMotion
        @State private var isByWord = false
        @State private var tokenCount = 0
        @State private var runID = 0
        @State private var fade = LTXFadeInAnimator()
        @State private var fadeUp = LTXFadeUpAnimator()

        var body: some View {
            let animator: (any LTXTextAnimator)? = effect == .none ? nil : (effect == .fade ? fade : fadeUp)
            CatalogFillScaffold(.streaming) {
                ScrollViewReader { proxy in
                    ScrollView {
                        AnimatableText(text: script.prefix(tokens: tokenCount), animator: animator)
                            .accessibilityIdentifier("demo.streaming.label")
                            .padding(16).frame(maxWidth: 720, alignment: .leading)
                            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
                            .frame(maxWidth: .infinity).padding(16)
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .onChange(of: tokenCount) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 12) {
                        Picker("Effect", selection: $effect) {
                            Text("None").tag(CatalogLaunchOptions.StreamingEffect.none)
                            Text("Fade").tag(CatalogLaunchOptions.StreamingEffect.fade)
                            Text("Fade Up").tag(CatalogLaunchOptions.StreamingEffect.fadeUp)
                        }
                        .pickerStyle(.segmented).accessibilityIdentifier("demo.streaming.effect")
                        HStack(spacing: 12) {
                            Image(systemName: "tortoise").foregroundStyle(.secondary)
                            Slider(value: $tokensPerSecond, in: 5 ... 200).accessibilityLabel("Tokens per second")
                            Image(systemName: "hare").foregroundStyle(.secondary)
                            Text("\(Int(tokensPerSecond)) tok/s").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
                        }
                        HStack {
                            Toggle("Slow Motion", isOn: $isSlowMotion).fixedSize()
                            Toggle("By Word", isOn: $isByWord).fixedSize().accessibilityIdentifier("demo.streaming.byWord")
                            Spacer()
                            Text("\(tokenCount) / \(script.tokenEnds.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Button { runID += 1 } label: { Label("Restart", systemImage: "arrow.counterclockwise") }
                                .buttonStyle(.bordered).fixedSize().accessibilityIdentifier("demo.streaming.restart")
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12).background(.bar)
                }
                .task(id: runID) {
                    tokenCount = 0; var due = 0.0
                    while tokenCount < script.tokenEnds.count {
                        do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                        due += tokensPerSecond * (isSlowMotion ? CatalogLaunchOptions.slowMotionSpeed : 1) * 0.016
                        let ready = Int(due)
                        guard ready > 0 else { continue }
                        due -= Double(ready); tokenCount = min(tokenCount + ready, script.tokenEnds.count)
                    }
                }
                .onChange(of: isSlowMotion, initial: true) { _, slow in let s = slow ? CatalogLaunchOptions.slowMotionSpeed : 1; fade.speed = s; fadeUp.speed = s }
                .onChange(of: isByWord) { _, byWord in let g: LTXTextUnitGranularity = byWord ? .word : .cluster; fade.configuration.granularity = g; fadeUp.configuration.granularity = g }
            }
        }
    }

    // MARK: - Numeric Transition

    struct NumericTransitionPage: View {
        private static let titles = ["New Conversation", "Swift Concurrency Basics", "Trip to Kyoto 🇯🇵", "如何优化列表滚动性能", "Debugging a Memory Leak", "Weekend Recipe Ideas", "Chat"]

        @State private var titleIndex = 0
        @State private var count = 1024
        @State private var isAutoPlaying = true
        @State private var isSlowMotion = CatalogLaunchOptions.current.isSlowMotion
        @State private var titleAnimator = LTXNumericTransitionAnimator()
        @State private var counterAnimator = LTXNumericTransitionAnimator()

        var body: some View {
            CatalogPageScaffold(.numericTransition, demoInsets: 0) {
                VStack(spacing: 20) {
                    HStack(spacing: 12) {
                        Image(systemName: "sidebar.left")
                        AnimatableText(text: Self.centered(Self.titles[titleIndex], font: .boldSystemFont(ofSize: 17)), animator: titleAnimator, policy: LTXNumericTransitionAnimator.policy)
                            .accessibilityIdentifier("demo.numeric.title")
                        Image(systemName: "square.and.pencil")
                    }
                    .foregroundStyle(.tint).padding(.horizontal, 16).padding(.vertical, 14).background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
                    VStack(spacing: 4) {
                        AnimatableText(text: Self.centered(count.formatted(), font: .monospacedDigitSystemFont(ofSize: 56, weight: .bold)), animator: counterAnimator, policy: LTXNumericTransitionAnimator.policy)
                            .accessibilityIdentifier("demo.numeric.counter")
                        Text("tokens used").font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 24).frame(maxWidth: .infinity).background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            Button("−1") { count -= 1 }.accessibilityIdentifier("demo.numeric.decrement")
                            Button("+1") { count += 1 }.accessibilityIdentifier("demo.numeric.increment")
                            Button("Jump") { jump() }.accessibilityIdentifier("demo.numeric.jump")
                            Button("Next Title") { titleIndex = (titleIndex + 1) % Self.titles.count }.accessibilityIdentifier("demo.numeric.nextTitle")
                        }
                        .buttonStyle(.bordered)
                        Toggle("Auto Play", isOn: $isAutoPlaying)
                        Toggle("Slow Motion", isOn: $isSlowMotion)
                        Text("Glyphs both texts share slide into place; new ones roll in on a spring, old ones roll away. A number that goes down rolls the other way.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 520).frame(maxWidth: .infinity).padding(20)
                .task(id: isAutoPlaying) {
                    guard isAutoPlaying else { return }
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(isSlowMotion ? 12.0 : 2.2)) } catch { return }
                        titleIndex = (titleIndex + 1) % Self.titles.count; jump()
                    }
                }
                .onChange(of: isSlowMotion, initial: true) { _, slow in let s = slow ? CatalogLaunchOptions.slowMotionSpeed : 1; titleAnimator.speed = s; counterAnimator.speed = s }
            }
        }

        private func jump() {
            let m = [1, 7, 42, 380, 2500].randomElement() ?? 1; count = max(count + (Bool.random() ? m : -m), 0)
        }

        private static func centered(_ s: String, font: PlatformFont) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: PlatformColor.label, .paragraphStyle: makeParagraphStyle { $0.alignment = .center }])
        }
    }

    // MARK: - Animation Policy

    struct AnimationPolicyPage: View {
        struct Decision {
            var change: LTXTextChange
            var isIdentityChange, isInWindow, areAnimationsEnabled, prefersReducedMotion, wasAnimating, animates, defaultAnimates: Bool
            var number: Int
        }

        private static let policies: [(title: String, note: String, policy: () -> any LTXAnimationPolicy)] = [
            ("Default", "LTXDefaultAnimationPolicy: in a window, animations enabled, same identity, not a replacement, and the change inserts text or text is still in flight.", { LTXDefaultAnimationPolicy() }),
            ("Appends", "A closure policy that animates only text added at the end, as a chat stream adds it.", { LTXClosureAnimationPolicy { $0.isInWindow && $0.areAnimationsEnabled && !$0.isIdentityChange && $0.change.isAppend } }),
            ("Every", "A closure policy that animates every change in the window for the same identity, replacements included. The animator fades in whatever the change inserted.", { LTXClosureAnimationPolicy { $0.isInWindow && !$0.isIdentityChange } }),
            ("Never", "A closure policy that returns false: every change appears at once, and text in flight finishes.", { LTXClosureAnimationPolicy { _ in false } }),
        ]

        @Observable
        final class Model {
            private static let items = [
                ["Streaming text", "arrives", "a few words", "at a time,", "and only", "the new words", "fade in."],
                ["A reused cell", "shows another", "message:", "its identity", "changed, so", "nothing replays."],
                ["Replies", "can be", "restyled", "while they stream", "without cutting", "the fade short."],
            ]

            let driver = AnimatableLabelDriver()
            let animator = LTXFadeInAnimator()
            var policyIndex = 0 {
                didSet { driver.label?.animationPolicy = wrappedPolicy() }
            }

            private(set) var lastDecision: Decision?
            private(set) var identity = 0
            private var words = Array(Model.items[0].prefix(2))
            private var isHighlighted = false
            private var decisionCount = 0

            init() {
                animator.configuration.duration = 0.9; animator.configuration.stagger = LTXStaggerSchedule(interval: 0.06, maxTotalDelay: 0.6)
            }

            private var phrases: [String] {
                Self.items[identity % Self.items.count]
            }

            var text: NSAttributedString {
                AnimationPageText.render(words.joined(separator: " "), color: isHighlighted ? .systemOrange : .label)
            }

            func makeLabel() -> LTXAnimatableLabel {
                let l = LTXAnimatableLabel(); l.animator = animator; l.animationIdentity = identity; l.attributedText = text; l.animationPolicy = wrappedPolicy(); return l
            }

            private func wrappedPolicy() -> any LTXAnimationPolicy {
                let inner = AnimationPolicyPage.policies[policyIndex].policy()
                return LTXClosureAnimationPolicy { [weak self] ctx in
                    let ok = inner.shouldAnimate(ctx)
                    if let self {
                        decisionCount += 1
                        lastDecision = Decision(
                            change: ctx.change, isIdentityChange: ctx.isIdentityChange, isInWindow: ctx.isInWindow,
                            areAnimationsEnabled: ctx.areAnimationsEnabled, prefersReducedMotion: ctx.prefersReducedMotion,
                            wasAnimating: ctx.wasAnimating, animates: ok, defaultAnimates: LTXDefaultAnimationPolicy().shouldAnimate(ctx), number: decisionCount,
                        )
                    }
                    return ok
                }
            }

            func perform(_ action: String) {
                switch action {
                case "append": words.append(phrases.first { !words.contains($0) } ?? "and more"); driver.setText(text)
                case "insert": words.insert("really", at: max(words.count / 2, 1)); driver.setText(text)
                case "trim": guard words.count > 1 else { return }; words.removeLast(); driver.setText(text)
                case "restyle": isHighlighted.toggle(); driver.setText(text)
                case "replace": words = words == ["Quite", "different", "now!"] ? ["Brand", "new", "text?"] : ["Quite", "different", "now!"]; driver.setText(text)
                case "nextItem": identity += 1; words = Array(phrases.prefix(2)); driver.update { $0.animationIdentity = identity }; driver.setText(text)
                default: words = Array(phrases.prefix(2)); isHighlighted = false; driver.setText(text, animated: false); lastDecision = nil
                }
            }
        }

        private static let actions = [("Append", "append"), ("Insert", "insert"), ("Trim", "trim"), ("Restyle", "restyle"), ("Replace", "replace"), ("Next Item", "nextItem"), ("Reset", "reset")]
        @State private var model = Model()
        @State private var isSlowMotion = CatalogLaunchOptions.current.isSlowMotion

        var body: some View {
            CatalogPageScaffold(.animationPolicy) {
                VStack(alignment: .leading, spacing: 16) {
                    DrivenAnimatableLabel(driver: model.driver) { model.makeLabel() }.accessibilityIdentifier("demo.policy.label")
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { buttons }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], alignment: .leading, spacing: 8) { buttons }
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            } controls: {
                CatalogPicker("Policy", index: $model.policyIndex, titles: Self.policies.map(\.title)).accessibilityIdentifier("demo.policy.choice")
                CatalogNote(Self.policies[model.policyIndex].note, systemImage: "info.circle")
                Toggle("Slow Motion", isOn: $isSlowMotion)
                CatalogReadout("isAnimating", value: model.driver.isAnimating ? "true" : "false", identifier: "state.policy.isAnimating")
                if let d = model.lastDecision {
                    let c = d.change
                    ReadoutList([
                        ("Change #\(d.number)", d.animates ? "animated" : "shown at once", "state.policy.decision"),
                        ("Default policy", d.defaultAnimates ? "would animate" : "would not animate", "state.policy.default"),
                        ("Length", "\(c.previousLength) → \(c.length)", nil),
                        ("Common prefix / suffix", "\(c.commonPrefixLength) / \(c.commonSuffixLength)", nil),
                        ("Inserted / removed", "\(NSStringFromRange(c.insertedRange)) / \(NSStringFromRange(c.removedRange))", "state.policy.ranges"),
                    ])
                    FlagGrid(flags: [
                        ("isAppend", c.isAppend), ("isReplacement", c.isReplacement), ("isAttributeOnly", c.isAttributeOnly),
                        ("hasInsertion", c.hasInsertion), ("hasRemoval", c.hasRemoval), ("isIdentityChange", d.isIdentityChange),
                        ("isInWindow", d.isInWindow), ("areAnimationsEnabled", d.areAnimationsEnabled),
                        ("prefersReducedMotion", d.prefersReducedMotion), ("wasAnimating", d.wasAnimating),
                    ])
                    .accessibilityIdentifier("state.policy.flags")
                } else {
                    Text("Make a change to see what the policy saw.").font(.callout).foregroundStyle(.secondary)
                }
                CatalogNote("Reduced motion does not stop an animation: the context carries prefersReducedMotion to the animator, which tones its effect down. The fade on this page then drops its stagger. Turning reduced motion on finishes the animations in flight. Try it in \(AnimationPageText.reducedMotionSetting).", systemImage: "figure.walk.motion")
            }
            .onChange(of: isSlowMotion, initial: true) { _, slow in model.animator.speed = slow ? CatalogLaunchOptions.slowMotionSpeed : 1 }
        }

        private var buttons: some View {
            ForEach(Self.actions, id: \.1) { title, key in Button(title) { model.perform(key) }.accessibilityIdentifier("demo.policy.\(key)") }
        }
    }

    // MARK: - Animation Control

    struct AnimationControlPage: View {
        final class FrameCountingAnimator: LTXFadeInAnimator {
            var onFinish: ((Int, CFTimeInterval) -> Void)?
            private var frames = 0, firstFrame: CFTimeInterval?, lastFrame: CFTimeInterval = 0

            init() {
                super.init(configuration: .init(duration: 0.6, stagger: LTXStaggerSchedule(interval: 0.02, maxTotalDelay: 0.5), rise: 6))
            }

            override func advance(to time: CFTimeInterval, invalidation: LTXInvalidationContext) -> Bool {
                frames += 1; if firstFrame == nil {
                    firstFrame = time
                }; lastFrame = time
                let active = super.advance(to: time, invalidation: invalidation)
                if !active {
                    report()
                }
                return active
            }

            override func finish() {
                super.finish(); report()
            }

            private func report() {
                if let firstFrame, frames > 1 {
                    onFinish?(frames, lastFrame - firstFrame)
                }; frames = 0; firstFrame = nil
            }
        }

        private static let rates: [(String, DisplayLinkFrameRateRange)] = [
            ("Default", DisplayLinkFrameRateRange(minimum: 30, maximum: 120, preferred: 60)),
            ("30", DisplayLinkFrameRateRange(minimum: 30, maximum: 30, preferred: 30)),
            ("60", DisplayLinkFrameRateRange(minimum: 60, maximum: 60, preferred: 60)),
            ("120", DisplayLinkFrameRateRange(minimum: 80, maximum: 120, preferred: 120)),
        ]

        @Observable
        final class Model {
            private static let sentences = [
                "Each sentence fades up as it arrives.", "Turn off Animated and the next one appears at once.",
                "Finish jumps to the final text.", "A new identity shows its first text without animating.",
                "The frame rate range sets how often the animator runs.",
            ]
            let driver = AnimatableLabelDriver()
            let animator = FrameCountingAnimator()
            var isAnimated = true
            var rateIndex = 0 {
                didSet { driver.update { $0.preferredFrameRateRange = AnimationControlPage.rates[rateIndex].1 } }
            }

            private(set) var identity = 1
            private(set) var lastRun: String?
            private var count = 1

            init() {
                animator.onFinish = { [weak self] f, d in
                    if d > 0 {
                        self?.lastRun = "≈ \(Int((Double(f - 1) / d).rounded())) fps (\(f) frames)"
                    }
                }
            }

            var text: NSAttributedString {
                AnimationPageText.render((0 ..< count).map { Self.sentences[$0 % Self.sentences.count] }.joined(separator: " "))
            }

            func makeLabel() -> LTXAnimatableLabel {
                let l = LTXAnimatableLabel(); l.animator = animator; l.animationIdentity = identity
                l.preferredFrameRateRange = AnimationControlPage.rates[rateIndex].1; l.attributedText = text; return l
            }

            func addSentence() {
                count += 1; driver.setText(text, animated: isAnimated)
            }

            func finish() {
                driver.update { $0.finishAnimations() }
            }

            func newIdentity() {
                identity += 1; count = 1; driver.update { $0.animationIdentity = identity }; driver.setText(text)
            }
        }

        @State private var model = Model()
        @State private var isSlowMotion = CatalogLaunchOptions.current.isSlowMotion

        var body: some View {
            let r = Self.rates[model.rateIndex].1
            CatalogPageScaffold(.animationControl) {
                VStack(alignment: .leading, spacing: 16) {
                    DrivenAnimatableLabel(driver: model.driver) { model.makeLabel() }.frame(minHeight: 60, alignment: .topLeading).accessibilityIdentifier("demo.control.label")
                    HStack(spacing: 8) {
                        Button("Add Sentence") { model.addSentence() }.buttonStyle(.borderedProminent).accessibilityIdentifier("demo.control.add")
                        Button("Finish") { model.finish() }.accessibilityIdentifier("demo.control.finish")
                        Button("New Identity") { model.newIdentity() }.accessibilityIdentifier("demo.control.identity")
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            } controls: {
                Toggle("Animated", isOn: $model.isAnimated).accessibilityIdentifier("demo.control.animated")
                Toggle("Slow Motion", isOn: $isSlowMotion)
                CatalogPicker("Frame rate", index: $model.rateIndex, titles: Self.rates.map(\.0)).accessibilityIdentifier("demo.control.frameRate")
                ReadoutList([
                    ("Frame rate range", "\(Int(r.minimum))–\(Int(r.maximum)), prefers \(Int(r.preferred))", "state.control.range"),
                    ("Display", Self.displayRate, "state.control.display"),
                    ("Last animation", model.lastRun ?? "none yet", "state.control.lastRun"),
                    ("isAnimating", model.driver.isAnimating ? "true" : "false", "state.control.isAnimating"),
                    ("Animations started", "\(model.driver.animationStarts)", "state.control.starts"),
                    ("animationIdentity", "\(model.identity)", "state.control.identity"),
                    ("Reduced motion", AnimationPageText.prefersReducedMotion ? "on" : "off", "state.control.reducedMotion"),
                ])
                CatalogNote("The display link exists only while text is in flight, and asks for the range above; the display rounds it to a rate it can show, so 120 needs a ProMotion display. Turning on reduced motion (\(AnimationPageText.reducedMotionSetting)) finishes the animations in flight, and the fade then drops its stagger and rise.", systemImage: "info.circle")
            }
            .onChange(of: isSlowMotion, initial: true) { _, slow in model.animator.speed = slow ? CatalogLaunchOptions.slowMotionSpeed : 1 }
        }

        private static var displayRate: String {
            #if os(visionOS)
                "set by the system"
            #elseif canImport(UIKit)
                "up to \(UIScreen.main.maximumFramesPerSecond) Hz"
            #else
                (NSScreen.main?.maximumFramesPerSecond).map { "up to \($0) Hz" } ?? "unknown"
            #endif
        }
    }

    // MARK: - Custom Animator

    final class TypewriterAnimator: LTXTextAnimator {
        var charactersPerSecond = 30.0 {
            didSet { origin = (CACurrentMediaTime(), typed) }
        }

        var caretColor = PlatformColor.systemBlue.cgColor
        var speed = 1.0 {
            didSet { origin = (CACurrentMediaTime(), typed) }
        }

        var onChange: ((LTXTextChange) -> Void)?, onFrame: ((Bool, NSRange?) -> Void)?

        private var string: NSString = "", start = 0, typed = 0, end = 0, origin: (time: CFTimeInterval, offset: Int) = (0, 0)
        private static let overhang: CGFloat = 2

        var animatingRange: NSRange? {
            typed < end ? NSRange(location: start, length: end - start) : nil
        }

        var overdrawInsets: LTXInsets {
            LTXInsets(top: Self.overhang, left: 1, bottom: Self.overhang, right: 2)
        }

        func animateChange(_ context: LTXAnimationContext, at time: CFTimeInterval) {
            let c = context.change; onChange?(c); string = context.layout.attributedString.string as NSString
            guard !context.prefersReducedMotion, c.hasInsertion else { finish(); return }
            if typed < end, c.isAppend {
                end = c.length
            } else {
                start = c.insertedRange.location; typed = start; end = NSMaxRange(c.insertedRange); origin = (time, typed)
            }
        }

        func advance(to time: CFTimeInterval, invalidation: LTXInvalidationContext) -> Bool {
            guard typed < end else { onFrame?(false, nil); return false }
            let raw = origin.offset + max(Int((time - origin.time) * charactersPerSecond * speed), 0)
            let next = raw < end ? string.rangeOfComposedCharacterSequence(at: raw).location : end
            let moved = next != typed
            if moved {
                invalidation.invalidateCharacters(in: NSRange(location: typed, length: next - typed))
                invalidation.invalidateCharacters(in: NSRange(location: next, length: 0))
                typed = next
            }
            onFrame?(moved, animatingRange)
            return typed < end
        }

        func draw(_ line: LTXAnimatedLine, in ctx: CGContext, at _: CFTimeInterval) -> Bool {
            let ls = line.stringRange.location, le = NSMaxRange(line.stringRange), hs = max(typed, ls), he = min(end, le)
            let hasCaret = typed >= ls && (typed < le || typed == string.length)
            guard hs < he || hasCaret else { return false }
            let x = line.baselineOrigin.x, hideFrom = x + CTLineGetOffsetForStringIndex(line.line, hs, nil)
            if hasCaret {
                ctx.setFillColor(caretColor); ctx.fill(CGRect(x: hideFrom - 1, y: line.rect.minY - Self.overhang, width: 2, height: line.rect.height + Self.overhang * 2))
            }
            let band = line.rect.insetBy(dx: 0, dy: -line.rect.height)
            var vis = [CGRect(x: band.minX - 1000, y: band.minY, width: hideFrom - band.minX + 1000, height: band.height)]
            if he < le {
                vis.append(CGRect(x: x + CTLineGetOffsetForStringIndex(line.line, he, nil), y: band.minY, width: 100_000, height: band.height))
            }
            ctx.clip(to: vis); line.draw(in: ctx); return true
        }

        func finish() {
            typed = end
        }
    }

    struct CustomAnimatorPage: View {
        @Observable
        final class Model {
            private static let lines = [
                "A typewriter is a complete LTXTextAnimator in about a hundred lines.",
                "Each frame moves the caret and redraws only the lines it crossed.",
                "Text added while it types joins the queue; the caret keeps going.",
            ]
            let driver = AnimatableLabelDriver()
            let animator = TypewriterAnimator()
            var charactersPerSecond = 30.0 {
                didSet { animator.charactersPerSecond = charactersPerSecond }
            }

            var showsCaret = true {
                didSet { animator.caretColor = (showsCaret ? PlatformColor.systemBlue : .clear).cgColor }
            }

            private(set) var lastChange: LTXTextChange?
            private(set) var animatingRange: NSRange?
            private(set) var frames = 0
            private(set) var caretMoves = 0
            private var count = 1
            private var hasAside = false

            init() {
                animator.onChange = { [weak self] in self?.lastChange = $0; self?.frames = 0; self?.caretMoves = 0 }
                animator.onFrame = { [weak self] moved, range in
                    guard let self else { return }
                    frames += 1; if moved {
                        caretMoves += 1
                    }; if range != animatingRange {
                        animatingRange = range
                    }
                }
            }

            var text: NSAttributedString {
                var ls = (0 ..< count).map { Self.lines[$0 % Self.lines.count] }
                if hasAside {
                    ls[0] = ls[0].replacingOccurrences(of: "is a complete", with: "is, as you can see, a complete")
                }
                return AnimationPageText.render(ls.joined(separator: "\n"))
            }

            func makeLabel() -> LTXAnimatableLabel {
                let l = LTXAnimatableLabel(); l.animator = animator; l.attributedText = text; return l
            }

            func typeNext() {
                count += 1; driver.setText(text)
            }

            func toggleAside() {
                hasAside.toggle(); driver.setText(text)
            }

            func finish() {
                driver.update { $0.finishAnimations() }; animatingRange = nil
            }

            func reset() {
                count = 1; hasAside = false; driver.setText(text, animated: false); animatingRange = nil
            }
        }

        @State private var model = Model()
        @State private var isSlowMotion = CatalogLaunchOptions.current.isSlowMotion

        var body: some View {
            CatalogPageScaffold(.customAnimator) {
                VStack(alignment: .leading, spacing: 16) {
                    DrivenAnimatableLabel(driver: model.driver) { model.makeLabel() }.frame(minHeight: 80, alignment: .topLeading).accessibilityIdentifier("demo.customAnimator.label")
                    HStack(spacing: 8) {
                        Button("Type a Line") { model.typeNext() }.buttonStyle(.borderedProminent).accessibilityIdentifier("demo.customAnimator.type")
                        Button("Insert") { model.toggleAside() }.accessibilityIdentifier("demo.customAnimator.insert")
                        Button("Finish") { model.finish() }.accessibilityIdentifier("demo.customAnimator.finish")
                        Button("Reset") { model.reset() }.accessibilityIdentifier("demo.customAnimator.reset")
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                }
            } controls: {
                CatalogSlider("Typing speed", value: $model.charactersPerSecond, in: 5 ... 120, step: 5) { "\(Int($0)) chars/s" }
                Toggle("Caret", isOn: $model.showsCaret)
                Toggle("Slow Motion", isOn: $isSlowMotion)
                ReadoutList([
                    ("animatingRange", model.animatingRange.map(NSStringFromRange) ?? "nil", "state.customAnimator.range"),
                    ("Frames / caret moves", "\(model.frames) / \(model.caretMoves)", "state.customAnimator.frames"),
                    ("isAnimating", model.driver.isAnimating ? "true" : "false", "state.customAnimator.isAnimating"),
                ])
                if let c = model.lastChange {
                    ReadoutList([("Last change", "\(c.previousLength) → \(c.length)", nil), ("Inserted / removed", "\(NSStringFromRange(c.insertedRange)) / \(NSStringFromRange(c.removedRange))", "state.customAnimator.change")])
                    FlagGrid(flags: [("isAppend", c.isAppend), ("isReplacement", c.isReplacement), ("hasInsertion", c.hasInsertion), ("hasRemoval", c.hasRemoval)])
                }
                CatalogNote("A frame where the caret does not move invalidates nothing, so nothing is drawn. Insert adds words in the middle of the first line: only those type out, and the text after them stays visible on both sides of the gap. The clip is a horizontal cut, so this animator suits left-to-right text.", systemImage: "info.circle")
            }
            .onChange(of: isSlowMotion, initial: true) { _, slow in model.animator.speed = slow ? CatalogLaunchOptions.slowMotionSpeed : 1 }
        }
    }

    // MARK: - Cell Reuse

    struct CellReusePage: View {
        @State private var isAutoScrolling = CatalogLaunchOptions.current.isAutoScrolling
        @State private var strayAnimations = 0

        var body: some View {
            CatalogFillScaffold(.cellReuse) {
                PlatformViewHost(make: { ReuseTableView() }, update: { $0.onStrayAnimation = { strayAnimations += 1 }; $0.isAutoScrolling = isAutoScrolling })
                    .accessibilityIdentifier("demo.reuse.table").ignoresSafeArea(edges: .bottom)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        HStack(spacing: 12) {
                            Toggle("Auto Scroll", isOn: $isAutoScrolling).fixedSize()
                            Spacer()
                            Text("Animations on reused rows: \(strayAnimations)").font(.caption.monospacedDigit())
                                .foregroundStyle(strayAnimations == 0 ? Color.secondary : .red).accessibilityIdentifier("state.reuse.strayAnimations")
                        }
                        .padding(.horizontal, 20).padding(.vertical, 10).background(.bar)
                    }
            }
        }
    }

    final class MessageRowView: PlatformView {
        static let padding: CGFloat = 12, trailingInset: CGFloat = 20, textInset: CGFloat = 30
        let label = LTXAnimatableLabel()
        private let dot = CALayer()
        private var observation: NSKeyValueObservation?
        private(set) var messageID: Int?
        var onAnimationStart: ((Int) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            #if canImport(AppKit) && !targetEnvironment(macCatalyst)
                wantsLayer = true; let host = layer!
            #else
                let host = layer
            #endif
            label.animator = LTXFadeInAnimator(); addSubview(label)
            dot.cornerRadius = 4; dot.backgroundColor = PlatformColor.systemGreen.cgColor; dot.opacity = 0; host.addSublayer(dot)
            observation = label.observe(\.isAnimating, options: [.new]) { [weak self] _, change in
                let active = change.newValue ?? false
                MainActor.assumeIsolated {
                    guard let self else { return }
                    CATransaction.begin(); CATransaction.setAnimationDuration(active ? 0.05 : 0.4)
                    self.dot.opacity = active ? 1 : 0; CATransaction.commit()
                    if active, let id = self.messageID {
                        self.onAnimationStart?(id)
                    }
                }
            }
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        func configure(id: Int, text: NSAttributedString) {
            messageID = id; label.animationIdentity = id; label.attributedText = text
        }

        static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
            (TextLabel.Layout(attributedString: text).sizeThatFits(CGSize(width: max(width - textInset - trailingInset, 1), height: .greatestFiniteMagnitude)).height + padding * 2).rounded(.up)
        }

        #if canImport(UIKit)
            override func layoutSubviews() {
                super.layoutSubviews(); layoutRow()
            }
        #else
            override var isFlipped: Bool {
                true
            }

            override func layout() {
                super.layout(); layoutRow()
            }
        #endif

        private func layoutRow() {
            label.frame = CGRect(x: Self.textInset, y: Self.padding, width: max(bounds.width - Self.textInset - Self.trailingInset, 0), height: max(bounds.height - Self.padding * 2, 0))
            CATransaction.begin(); CATransaction.setDisableActions(true); dot.frame = CGRect(x: 12, y: Self.padding + 6, width: 8, height: 8); CATransaction.commit()
        }
    }

    final class ReuseTableView: PlatformView {
        private static let liveRow = 2
        private var messages: [(id: Int, text: NSAttributedString)], liveTokens = 0, pauseTicks = 0, ticks = 0, autoScrollStep = 0
        private let script = StreamingScript.make(fontSize: 15)
        private var streamTimer: Timer?, heightCache: [Int: CGFloat] = [:], cachedWidth: CGFloat = 0
        var onStrayAnimation: (() -> Void)?
        var isAutoScrolling = false {
            didSet { autoScrollStep = 0 }
        }

        #if canImport(UIKit)
            private let tableView = UITableView(frame: .zero, style: .plain)
            private final class Cell: UITableViewCell { var rowView: MessageRowView? }
        #else
            private let scrollView = NSScrollView(), tableView = NSTableView()
        #endif

        override init(frame: CGRect) {
            let samples = [
                "Reused cells show their message at once.",
                "Scroll quickly: no row replays its fade, because each label's animationIdentity is the message id.",
                "表格滚动时，复用的单元格直接显示最终文本，不会重放动画。",
                "Only the live row animates, and only the text it has just received. ✨",
                "Each label owns its animator; an animator keeps one timeline for one label.",
                "Leaving the window finishes a label's animations and releases its display link.",
                "Mixed scripts keep their direction: مرحبا بالعالم.",
                "Short one.",
            ]
            messages = (0 ..< 200).map { ($0, AnimationPageText.render("#\($0)  \(samples[$0 % samples.count])", size: 15)) }
            messages[Self.liveRow].text = script.prefix(tokens: 0)
            super.init(frame: frame)
            #if canImport(UIKit)
                tableView.dataSource = self; tableView.delegate = self; tableView.register(Cell.self, forCellReuseIdentifier: "message")
                tableView.separatorInset = UIEdgeInsets(top: 0, left: MessageRowView.textInset, bottom: 0, right: MessageRowView.trailingInset)
                tableView.frame = bounds; tableView.autoresizingMask = [.flexibleWidth, .flexibleHeight]; addSubview(tableView)
            #else
                let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("message")); col.resizingMask = .autoresizingMask
                tableView.addTableColumn(col); tableView.headerView = nil; tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
                tableView.style = .plain; tableView.dataSource = self; tableView.delegate = self
                scrollView.documentView = tableView; scrollView.hasVerticalScroller = true; scrollView.frame = bounds; scrollView.autoresizingMask = [.width, .height]; addSubview(scrollView)
            #endif
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError()
        }

        #if canImport(UIKit)
            override func layoutSubviews() {
                super.layoutSubviews(); widthDidChange()
            }

            override func didMoveToWindow() {
                super.didMoveToWindow(); updateStreaming()
            }
        #else
            override func layout() {
                super.layout(); widthDidChange()
            }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow(); updateStreaming()
            }
        #endif

        private func noteHeights(_ rows: IndexSet) {
            #if canImport(UIKit)
                _ = rows; UIView.performWithoutAnimation { tableView.performBatchUpdates(nil) }
            #else
                NSAnimationContext.runAnimationGroup { $0.duration = 0; tableView.noteHeightOfRows(withIndexesChanged: rows) }
            #endif
        }

        private func widthDidChange() {
            let w = tableView.bounds.width
            guard w > 0, w != cachedWidth else { return }
            cachedWidth = w; heightCache.removeAll(); noteHeights(IndexSet(integersIn: 0 ..< messages.count))
        }

        private func updateStreaming() {
            streamTimer?.invalidate(); streamTimer = nil
            guard window != nil else { return }
            streamTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        }

        private func tick() {
            ticks += 1
            if ticks.isMultiple(of: 2) {
                var changed = true
                if liveTokens >= script.tokenEnds.count {
                    pauseTicks += 1; if pauseTicks > 60 {
                        pauseTicks = 0; liveTokens = 0
                    } else {
                        changed = false
                    }
                } else {
                    liveTokens += 1
                }
                if changed {
                    messages[Self.liveRow].text = script.prefix(tokens: liveTokens)
                    let msg = messages[Self.liveRow]
                    #if canImport(UIKit)
                        (tableView.cellForRow(at: IndexPath(row: Self.liveRow, section: 0)) as? Cell)?.rowView?.configure(id: msg.id, text: msg.text)
                    #else
                        (tableView.view(atColumn: 0, row: Self.liveRow, makeIfNecessary: false) as? MessageRowView)?.configure(id: msg.id, text: msg.text)
                    #endif
                    let h = MessageRowView.height(of: msg.text, width: cachedWidth)
                    if heightCache[msg.id] != h {
                        heightCache[msg.id] = h; noteHeights(IndexSet(integer: Self.liveRow))
                    }
                }
            }
            if isAutoScrolling, ticks.isMultiple(of: 60) {
                autoScrollStep += 1
                let c = autoScrollStep % 8, target = c < 4 ? min(c * 12 + 12, messages.count - 1) : max((8 - c) * 12 - 12, 0)
                #if canImport(UIKit)
                    tableView.scrollToRow(at: IndexPath(row: target, section: 0), at: .top, animated: true)
                #else
                    tableView.scrollRowToVisible(target)
                #endif
            }
        }

        private func rowHeight(_ row: Int, width: CGFloat) -> CGFloat {
            if width != cachedWidth {
                cachedWidth = width; heightCache.removeAll()
            }
            let msg = messages[row]
            if let h = heightCache[msg.id] {
                return h
            }
            let h = MessageRowView.height(of: msg.text, width: width); heightCache[msg.id] = h; return h
        }

        private func makeRowView() -> MessageRowView {
            let v = MessageRowView()
            v.onAnimationStart = { [weak self] id in
                if id != self?.messages[Self.liveRow].id {
                    self?.onStrayAnimation?()
                }
            }
            return v
        }
    }

    #if canImport(UIKit)
        extension ReuseTableView: UITableViewDataSource, UITableViewDelegate {
            func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int {
                messages.count
            }

            func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
                let cell = tableView.dequeueReusableCell(withIdentifier: "message", for: indexPath) as! Cell
                let rv = cell.rowView ?? { let v = makeRowView(); v.frame = cell.contentView.bounds; v.autoresizingMask = [.flexibleWidth, .flexibleHeight]; cell.contentView.addSubview(v); cell.rowView = v; return v }()
                let msg = messages[indexPath.row]; rv.configure(id: msg.id, text: msg.text); return cell
            }

            func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
                rowHeight(indexPath.row, width: tableView.bounds.width)
            }
        }
    #else
        extension ReuseTableView: NSTableViewDataSource, NSTableViewDelegate {
            func numberOfRows(in _: NSTableView) -> Int {
                messages.count
            }

            func tableView(_ tableView: NSTableView, viewFor _: NSTableColumn?, row: Int) -> NSView? {
                let id = NSUserInterfaceItemIdentifier("message")
                let rv = tableView.makeView(withIdentifier: id, owner: nil) as? MessageRowView ?? { let v = makeRowView(); v.identifier = id; return v }()
                let msg = messages[row]; rv.configure(id: msg.id, text: msg.text); return rv
            }

            func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
                rowHeight(row, width: tableView.bounds.width)
            }
        }
    #endif
#endif
