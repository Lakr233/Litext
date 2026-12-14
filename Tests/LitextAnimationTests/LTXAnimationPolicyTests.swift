//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//

#if !os(watchOS)

    import Foundation
    import Litext
    import LitextAnimation
    import Testing

    @MainActor
    @Suite("Animation policy")
    struct LTXAnimationPolicyTests {
        enum ChangeKind: Sendable { case streamed, deletion, shrinkInFlight, restyle, replacement, initial }

        @Test(arguments: [
            (ChangeKind.streamed, "m" as String?, "m" as String?, true, true, false, false, true),
            (.streamed, nil, nil, true, true, false, false, true),
            (.streamed, "m", "other", true, true, false, false, false),
            (.streamed, nil, "m", true, true, false, false, false),
            (.streamed, "m", nil, true, true, false, false, false),
            (.streamed, "m", "m", false, true, false, false, false),
            (.streamed, "m", "m", true, false, false, false, false),
            (.deletion, "m", "m", true, true, false, false, false),
            (.restyle, "m", "m", true, true, false, false, false),
            (.shrinkInFlight, "m", "m", true, true, false, true, true),
            (.restyle, "m", "m", true, true, false, true, true),
            (.restyle, "m", "other", true, true, false, true, false),
            (.replacement, "m", "m", true, true, false, false, false),
            (.replacement, "m", "m", true, true, false, true, false),
            (.initial, "m", "m", true, true, false, false, true),
            (.streamed, "m", "m", true, true, true, false, true),
        ])
        func `default policy evaluates every condition combination`(
            kind: ChangeKind, prevId: String?, id: String?, inWindow: Bool, enabled: Bool, reducedMotion: Bool, wasAnimating: Bool, expected: Bool,
        ) {
            let change = switch kind {
            case .streamed: LTXTextChange(from: "Hello", to: "Hello, world")
            case .deletion: LTXTextChange(from: "Hello, world", to: "Hello")
            case .shrinkInFlight: LTXTextChange(from: "Hello, world", to: "Hello, wor")
            case .restyle: LTXTextChange(from: NSAttributedString(string: "Hello", attributes: [.testStyle: 1]), to: NSAttributedString(string: "Hello", attributes: [.testStyle: 2]))
            case .replacement: LTXTextChange(from: "Hello", to: "Goodbye")
            case .initial: LTXTextChange(from: "", to: "Hi")
            }
            let context = makeContext(change: change, previousIdentity: prevId, identity: id, isInWindow: inWindow, areAnimationsEnabled: enabled, prefersReducedMotion: reducedMotion, wasAnimating: wasAnimating)
            #expect(context.isIdentityChange == (prevId != id) && context.prefersReducedMotion == reducedMotion)
            #expect(change.isAttributeOnly == (kind == .restyle) && change.isReplacement == (kind == .replacement))
            #expect(LTXDefaultAnimationPolicy().shouldAnimate(context) == expected)
        }

        @Test
        func `the closure policy answers with its closure`() {
            var seen: [Bool] = []
            let policy = LTXClosureAnimationPolicy { seen.append($0.isInWindow); return $0.prefersReducedMotion }
            #expect(policy.shouldAnimate(makeContext(prefersReducedMotion: true)))
            #expect(!policy.shouldAnimate(makeContext(isInWindow: false)))
            #expect(seen == [true, false])
        }
    }

#endif
