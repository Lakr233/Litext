//
//  Created by Litext Team.
//  Copyright (c) 2025 Litext Team. All rights reserved.
//
//  Reproduce a fuzz failure with:
//  `LITEXT_FUZZ_SEED=<seed> LITEXT_FUZZ_ITERATIONS=1 swift test --filter LTXTextChange`.
//

#if !os(watchOS)

    import Foundation
    import LitextAnimation
    import Testing

    @Suite("Text change")
    struct LTXTextChangeTests {
        @Test(arguments: [
            // Edits
            ("Hello", "Hello, world", (5, 7), (5, 0), 5, 0, true, false),
            ("", "Hi", (0, 2), (0, 0), 0, 0, true, false),
            ("Hello world", "Hello brave world", (6, 6), (6, 0), 6, 5, false, false),
            ("Hello brave world", "Hello world", (6, 0), (6, 6), 6, 5, false, false),
            ("Hello world", "Hello", (5, 0), (5, 6), 5, 0, false, false),
            ("abc", "xyz", (0, 3), (0, 3), 0, 0, false, true),
            ("abc!", "xyz!", (0, 3), (0, 3), 0, 1, false, false),
            ("abc", "", (0, 0), (0, 3), 0, 0, false, false),
            ("Same", "Same", (4, 0), (4, 0), 4, 0, false, false),
            // Newlines
            ("Line", "Line\n", (4, 1), (4, 0), 4, 0, true, false),
            ("Line\n", "Line\nNext", (5, 4), (5, 0), 5, 0, true, false),
            ("Line\n", "Line", (4, 0), (4, 1), 4, 0, false, false),
            ("Line\r", "Line\r\n", (4, 2), (4, 1), 4, 0, true, false),
            // Grapheme clusters: ZWJ, skin tones, flags, combining marks, RTL Arabic, Hangul jamo
            ("Hi 👩", "Hi 👩\u{200D}", (3, 3), (3, 2), 3, 0, true, false),
            ("Hi 👩\u{200D}", "Hi 👩\u{200D}💻", (3, 5), (3, 3), 3, 0, true, false),
            ("Hi ", "Hi 👩\u{200D}👩\u{200D}👧\u{200D}👦", (3, 11), (3, 0), 3, 0, true, false),
            ("👍", "👍🏽", (0, 4), (0, 2), 0, 0, true, false),
            ("Go 🇺", "Go 🇺🇸", (3, 4), (3, 2), 3, 0, true, false),
            ("🇺🇸", "🇺🇸🇫", (4, 2), (4, 0), 4, 0, true, false),
            ("🇺🇸🇫🇷", "🇸🇫🇷", (0, 6), (0, 8), 0, 0, false, false),
            ("Cafe", "Cafe\u{301}", (3, 2), (3, 1), 3, 0, true, false),
            ("Cafe\u{301}!", "Cafe!", (3, 1), (3, 2), 3, 1, false, false),
            ("resume", "re\u{301}sume", (1, 2), (1, 1), 1, 4, false, false),
            ("مرحبا", "مرحبا بالعالم", (5, 8), (5, 0), 5, 0, true, false),
            ("سلام", "سَلام", (0, 2), (0, 1), 0, 3, false, false),
            ("\u{1100}\u{1161}", "\u{1100}\u{1161}\u{11A8}", (0, 3), (0, 2), 0, 0, true, false),
        ])
        func `edits, newlines, and grapheme clusters diff cleanly`(
            from: String, to: String, ins: (Int, Int), rem: (Int, Int), pre: Int, suf: Int, append: Bool, replace: Bool,
        ) {
            let c = LTXTextChange(from: from, to: to)
            #expect(c.insertedRange == NSRange(location: ins.0, length: ins.1) && c.removedRange == NSRange(location: rem.0, length: rem.1))
            #expect(c.commonPrefixLength == pre && c.commonSuffixLength == suf && c.isAppend == append && c.isReplacement == replace)
            #expect(c.hasInsertion == (ins.1 > 0) && c.hasRemoval == (rem.1 > 0) && c.isTextUnchanged == (from == to) && !c.isAttributeOnly)
        }

        @Test(arguments: [
            ("Bold", 1, "Bold", 2, true, true, (4, 0)),
            ("Bold", 1, "Bold", 1, false, true, (4, 0)),
            ("Bold", 1, "Bolder", 2, false, false, (4, 2)),
        ])
        func `attributed string diffs distinguish restyles, identity, and growth`(
            from: String, fromStyle: Int, to: String, toStyle: Int, attrOnly: Bool, unchanged: Bool, ins: (Int, Int),
        ) {
            let c = LTXTextChange(from: NSAttributedString(string: from, attributes: [.testStyle: fromStyle]), to: NSAttributedString(string: to, attributes: [.testStyle: toStyle]))
            #expect(c.isAttributeOnly == attrOnly && c.isTextUnchanged == unchanged && c.insertedRange == NSRange(location: ins.0, length: ins.1) && c.hasInsertion == (ins.1 > 0))
        }

        @Test
        func `long streams compare across chunk boundaries`() {
            let previous = String(repeating: "Lorem ipsum é 👩‍💻 ", count: 300), units = Array(previous.utf16)
            let current = String(decoding: units[..<1001] + Array("XYZ".utf16) + units[1001...], as: UTF16.self)
            let reference = Self.referenceChange(from: previous, to: current)
            for change in [LTXTextChange(from: previous, to: current), LTXTextChange(from: NSAttributedString(string: previous), to: NSAttributedString(string: current))] {
                #expect(change.commonPrefixLength == reference.prefix && change.commonSuffixLength == reference.suffix && change.insertedRange.length >= 3)
            }
        }

        // MARK: - Fuzz

        private static let pieces = [
            "a", "b", " ", "\n", "\r", "\r\n", "e", "\u{301}", "\u{302}", "🇺", "🇸", "🇫", "👩", "💻", "👍", "🏽", "\u{200D}", "\u{FE0F}",
            "ا", "\u{64B}", "ب", "\u{1100}", "\u{1161}", "\u{11A8}", "क", "\u{94D}", "ष", "中", "😀",
        ]

        private static func randomText(length: Int, random: inout SeededGenerator) -> String {
            (0 ..< length).map { _ in pieces.randomElement(using: &random)! }.joined()
        }

        private static func randomEdit(of text: String, random: inout SeededGenerator) -> String {
            let units = Array(text.utf16), start = Int.random(in: 0 ... units.count, using: &random), end = Int.random(in: start ... units.count, using: &random)
            let inserted = Array(randomText(length: Int.random(in: 0 ... 4, using: &random), random: &random).utf16)
            return String(decoding: units[..<start] + inserted + (Bool.random(using: &random) ? units[end...] : units[start...]), as: UTF16.self)
        }

        private static func referenceChange(from previous: String, to current: String) -> (prefix: Int, suffix: Int) {
            let old = previous.map { Array($0.utf16) }, new = current.map { Array($0.utf16) }, limit = min(old.count, new.count)
            var preCount = 0, prefix = 0, sufCount = 0, suffix = 0
            while preCount < limit, old[preCount] == new[preCount] {
                prefix += old[preCount].count; preCount += 1
            }
            while sufCount < limit - preCount, old[old.count - 1 - sufCount] == new[new.count - 1 - sufCount] {
                suffix += old[old.count - 1 - sufCount].count; sufCount += 1
            }
            return (prefix, suffix)
        }

        @Test
        func `the diff matches whole-cluster comparison on random edits`() {
            let env = ProcessInfo.processInfo.environment
            let iterations = env["LITEXT_FUZZ_ITERATIONS"].flatMap(Int.init) ?? 2000
            let baseSeed = env["LITEXT_FUZZ_SEED"].flatMap(UInt64.init) ?? 0x5EED_1A7E
            var mismatches = 0
            for iteration in 0 ..< iterations {
                let seed = baseSeed &+ UInt64(iteration)
                var random = SeededGenerator(seed: seed)
                let previous = Self.randomText(length: Int.random(in: 0 ... 12, using: &random), random: &random)
                let current = Self.randomEdit(of: previous, random: &random)
                let change = LTXTextChange(from: previous, to: current), ref = Self.referenceChange(from: previous, to: current)
                if change.commonPrefixLength != ref.prefix || change.commonSuffixLength != ref.suffix {
                    mismatches += 1
                    Issue.record("seed \(seed): \(previous.debugDescription) -> \(current.debugDescription): got (\(change.commonPrefixLength), \(change.commonSuffixLength)), expected \(ref)")
                    if mismatches > 20 {
                        break
                    }
                }
                #expect(change.previousLength == previous.utf16.count && change.length == current.utf16.count)
                #expect(change.isAppend == (current.utf16.starts(with: previous.utf16) && current.utf16.count > previous.utf16.count))
            }
        }
    }

#endif
