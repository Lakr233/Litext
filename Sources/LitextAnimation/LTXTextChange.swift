import CoreFoundation
import Foundation

#if !os(watchOS)

    /// UTF-16 diff between two label strings, aligned to Swift grapheme-cluster boundaries.
    public struct LTXTextChange: Sendable, Hashable {
        public let previousLength, length, commonPrefixLength, commonSuffixLength: Int
        public let isAppend, isReplacement, isAttributeOnly: Bool

        public var insertedRange: NSRange {
            NSRange(location: commonPrefixLength, length: length - commonPrefixLength - commonSuffixLength)
        }

        public var removedRange: NSRange {
            NSRange(location: commonPrefixLength, length: previousLength - commonPrefixLength - commonSuffixLength)
        }

        public var hasInsertion: Bool {
            insertedRange.length > 0
        }

        public var hasRemoval: Bool {
            removedRange.length > 0
        }

        public var isTextUnchanged: Bool {
            !hasInsertion && !hasRemoval
        }

        /// Compares two attributed strings (UTF-16 chunks, attributes only if characters match).
        public init(from previous: NSAttributedString, to current: NSAttributedString) {
            self.init(previous: previous.string, current: current.string) { !previous.isEqual(to: current) }
        }

        /// Compares two plain strings (`isAttributeOnly` is always `false`).
        public init(from previous: String, to current: String) {
            self.init(previous: previous, current: current) { false }
        }

        private init(previous: String, current: String, attributesDiffer: () -> Bool) {
            let oldNS = previous as NSString, newNS = current as NSString
            let oldLength = oldNS.length, newLength = newNS.length
            let rawPrefix = Self.commonMatchLength(oldNS, newNS, limit: min(oldLength, newLength), fromEnd: false)
            let prefix = min(
                Self.clusterBoundary(in: previous, at: rawPrefix, length: oldLength, toEnd: false),
                Self.clusterBoundary(in: current, at: rawPrefix, length: newLength, toEnd: false),
            )
            let rawSuffix = Self.commonMatchLength(oldNS, newNS, limit: min(oldLength, newLength) - prefix, fromEnd: true)
            var suffix = rawSuffix
            while suffix > 0 {
                let next = min(
                    newLength - Self.clusterBoundary(in: current, at: newLength - suffix, length: newLength, toEnd: true),
                    oldLength - Self.clusterBoundary(in: previous, at: oldLength - suffix, length: oldLength, toEnd: true),
                )
                guard next != suffix else { break }
                suffix = next
            }
            previousLength = oldLength
            length = newLength
            commonPrefixLength = prefix
            commonSuffixLength = suffix
            isAppend = rawPrefix == oldLength && newLength > oldLength
            isReplacement = oldLength > 0 && newLength > 0 && rawPrefix == 0 && rawSuffix == 0
            isAttributeOnly = rawPrefix == oldLength && oldLength == newLength && attributesDiffer()
        }

        private static let chunkLength = 256

        private static func clusterBoundary(in string: String, at offset: Int, length: Int, toEnd: Bool) -> Int {
            guard offset > 0, offset < length else { return offset }
            let index = String.Index(utf16Offset: offset, in: string)
            guard index.samePosition(in: string) == nil else { return offset }
            let end = string.index(after: index)
            return (toEnd ? end : string.index(before: end)).utf16Offset(in: string)
        }

        private static func commonMatchLength(_ lhs: NSString, _ rhs: NSString, limit: Int, fromEnd: Bool) -> Int {
            guard limit > 0 else { return 0 }
            let lhsLength = lhs.length, rhsLength = rhs.length
            if let left = CFStringGetCharactersPtr(lhs as CFString), let right = CFStringGetCharactersPtr(rhs as CFString) {
                var count = 0
                while count < limit, fromEnd ? left[lhsLength - 1 - count] == right[rhsLength - 1 - count] : left[count] == right[count] {
                    count += 1
                }
                return count
            }
            return withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunkLength) { left in
                withUnsafeTemporaryAllocation(of: unichar.self, capacity: chunkLength) { right in
                    var matched = 0
                    while matched < limit {
                        let count = min(chunkLength, limit - matched)
                        lhs.getCharacters(left.baseAddress!, range: NSRange(location: fromEnd ? lhsLength - matched - count : matched, length: count))
                        rhs.getCharacters(right.baseAddress!, range: NSRange(location: fromEnd ? rhsLength - matched - count : matched, length: count))
                        if memcmp(left.baseAddress!, right.baseAddress!, count * MemoryLayout<unichar>.stride) != 0 {
                            var offset = 0
                            while fromEnd ? left[count - 1 - offset] == right[count - 1 - offset] : left[offset] == right[offset] {
                                offset += 1
                            }
                            return matched + offset
                        }
                        matched += count
                    }
                    return limit
                }
            }
        }
    }

#endif
