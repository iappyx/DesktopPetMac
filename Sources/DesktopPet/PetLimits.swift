import Foundation

/// Bounds for untrusted pet files. They are far beyond what real pets use, and small enough that the engine's
/// integer arithmetic (value difference x scale x step) cannot overflow.
enum PetLimits {
    static let maxValue = 100_000_000
    static let maxSteps = 1_000_000_000
    static let maxTiles = 100_000
    static let maxFrameSide = 10_000
    static let maxXMLDepth = 64
    static let maxExpressionDepth = 64
    /// Window coordinates beyond the Int32 range make AppKit raise an exception.
    static let maxCoordinate = 1_000_000.0
    /// README text considered for a pet's one-line description.
    static let maxDescriptionScalars = 2048

    static func value(_ v: Int) -> Int { max(-maxValue, min(maxValue, v)) }
    static func steps(_ v: Int) -> Int { max(-maxSteps, min(maxSteps, v)) }
    static func coordinate(_ v: CGFloat) -> CGFloat {
        return v.isNaN ? 0 : max(-maxCoordinate, min(maxCoordinate, v))
    }

    /// Truncating conversion that saturates instead of trapping; NaN and infinities become 0.
    static func int(_ d: Double) -> Int {
        guard d.isFinite else { return 0 }
        if d >= 9.2e18 { return Int.max }
        if d <= -9.2e18 { return Int.min }
        return Int(d)
    }
}
