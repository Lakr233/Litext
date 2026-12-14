import CoreGraphics
import Foundation
import Litext

#if !os(watchOS)

    /// A cubic Bezier timing curve from (0, 0) to (1, 1), shaped like CSS `cubic-bezier(x1, y1, x2, y2)`.
    public struct LTXCubicBezierCurve: Sendable, Hashable {
        public let x1, y1, x2, y2: Double

        /// Creates a curve with control points whose x values are clamped to `0...1`.
        public init(x1: Double, y1: Double, x2: Double, y2: Double) {
            self.x1 = min(max(x1, 0), 1)
            self.y1 = y1
            self.x2 = min(max(x2, 0), 1)
            self.y2 = y2
        }

        public static let easeOut = LTXCubicBezierCurve(x1: 0.22, y1: 1, x2: 0.36, y2: 1)
        public static let easeInOut = LTXCubicBezierCurve(x1: 0.42, y1: 0, x2: 0.58, y2: 1)
        public static let linear = LTXCubicBezierCurve(x1: 0, y1: 0, x2: 1, y2: 1)

        /// Evaluates the curve at `progress`, clamped to `0` before start and `1` after end.
        public func value(at progress: Double) -> Double {
            guard progress > 0 else { return 0 }
            guard progress < 1 else { return 1 }
            return Self.bezier(parameter(forX: progress), y1, y2)
        }

        private func parameter(forX x: Double) -> Double {
            var t = x
            for _ in 0 ..< 8 {
                let error = Self.bezier(t, x1, x2) - x
                guard abs(error) >= 1e-7 else { return t }
                let slope = Self.derivative(t, x1, x2)
                guard abs(slope) > 1e-6 else { break }
                t = min(max(t - error / slope, 0), 1)
            }
            var low = 0.0, high = 1.0
            t = x
            for _ in 0 ..< 40 {
                let value = Self.bezier(t, x1, x2)
                guard abs(value - x) >= 1e-7 else { break }
                (low, high) = value < x ? (t, high) : (low, t)
                t = (low + high) / 2
            }
            return t
        }

        private static func bezier(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t
        }

        private static func derivative(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * p1 + 6 * u * t * (p2 - p1) + 3 * t * t * (1 - p2)
        }
    }

    /// A closed-form damped spring released from rest.
    public struct LTXDampedSpring: Sendable, Hashable {
        public let response, dampingRatio: Double

        /// Creates a spring with `response` and `dampingRatio` clamped to at least `0.01`.
        public init(response: Double, dampingRatio: Double) {
            self.response = max(response, 0.01)
            self.dampingRatio = max(dampingRatio, 0.01)
        }

        public static let bouncy = LTXDampedSpring(response: 0.4, dampingRatio: 0.54)
        public static let smooth = LTXDampedSpring(response: 0.42, dampingRatio: 1)

        /// Remaining fraction of distance `time` seconds after release.
        public func displacement(at time: Double) -> Double {
            guard time > 0 else { return 1 }
            let omega = 2 * Double.pi / response, zeta = dampingRatio
            if zeta < 1 {
                let dampedOmega = omega * (1 - zeta * zeta).squareRoot()
                return exp(-zeta * omega * time) * (cos(dampedOmega * time) + zeta * omega / dampedOmega * sin(dampedOmega * time))
            }
            guard zeta != 1 else { return exp(-omega * time) * (1 + omega * time) }
            let root = (zeta * zeta - 1).squareRoot(), slow = -omega * (zeta - root), fast = -omega * (zeta + root)
            return (fast * exp(slow * time) - slow * exp(fast * time)) / (fast - slow)
        }

        /// Fraction of distance covered `time` seconds after release.
        public func progress(at time: Double) -> Double {
            1 - displacement(at: time)
        }

        /// Duration in seconds until the spring stays within `tolerance` of its target.
        public func settlingDuration(tolerance: Double = 0.001) -> Double {
            let omega = 2 * Double.pi / response, zeta = dampingRatio
            guard zeta >= 1 else {
                return max(log((1 / (1 - zeta * zeta).squareRoot()) / tolerance) / (zeta * omega), 0)
            }
            var high = response
            while displacement(at: high) > tolerance, high < 60 {
                high *= 2
            }
            var low = 0.0
            for _ in 0 ..< 40 {
                let mid = (low + high) / 2
                (low, high) = displacement(at: mid) > tolerance ? (mid, high) : (low, mid)
            }
            return high
        }
    }

    /// Stagger delays for arriving text units, capped to a maximum total delay.
    public struct LTXStaggerSchedule: Sendable, Hashable {
        public var interval, maxTotalDelay: Double

        public init(interval: Double, maxTotalDelay: Double) {
            self.interval = interval
            self.maxTotalDelay = maxTotalDelay
        }

        /// Delay between neighbouring units when `count` arrive together.
        public func interval(forUnitCount count: Int) -> Double {
            guard count > 1 else { return 0 }
            return max(min(interval, maxTotalDelay / Double(count - 1)), 0)
        }
    }

    /// First index in `0 ..< count` where monotonic `predicate` holds, or `count`.
    func partitionPoint(_ count: Int, where predicate: (Int) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            (low, high) = predicate(mid) ? (low, mid) : (mid + 1, high)
        }
        return low
    }

    extension CGRect {
        var isFiniteNonEmpty: Bool {
            !isNull && !isEmpty && minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite
        }
    }

    @MainActor
    extension TextLabel.Layout {
        /// The height layout space is flipped against (`view y = flip - layout y`), or `nil` if non-finite.
        var flipHeight: CGFloat? {
            let flip = viewRect(fromLayoutRect: .zero).minY
            return flip.isFinite ? flip : nil
        }
    }

#endif
