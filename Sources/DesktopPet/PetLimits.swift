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

    // Downloads and files. The largest upstream pet is about 4 MB.
    static let maxPetBytes = 16 * 1024 * 1024
    static let maxIndexBytes = 1024 * 1024
    static let maxCatalogIconBytes = 256 * 1024
    static let maxReadmeBytes = 64 * 1024
    static let maxTitleBytes = 4096
    static let maxCatalogPets = 1000

    // XML structure
    static let xmlNamespace = "https://esheep.petrucci.ch/"
    static let maxXMLElements = 100_000
    static let maxTextBytes = 16_384
    static let maxAnimations = 4096
    static let maxListEntries = 1024        // spawns, childs and sounds, each

    // Media
    static let maxSpriteSide = 65_536
    static let maxSpritePixels = 64_000_000
    static let maxIconBytes = 1024 * 1024
    static let maxIconSide = 1024
    static let maxSoundBytes = 4 * 1024 * 1024

    // Runtime
    static let maxChildWindows = 64
    static let maxSoundsPlaying = 16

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
