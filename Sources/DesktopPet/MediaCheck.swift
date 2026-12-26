import Foundation

/// Checks untrusted images and sounds by signature and header, before any system decoder sees them.
enum MediaCheck {
    private static func bytes(_ d: Data, _ offset: Int, _ count: Int) -> [UInt8]? {
        guard offset >= 0, count >= 0, offset <= d.count, count <= d.count - offset else { return nil }
        let start = d.startIndex + offset
        return [UInt8](d[start..<(start + count)])
    }

    private static func little(_ b: ArraySlice<UInt8>) -> Int { b.reversed().reduce(0) { $0 << 8 | Int($1) } }
    private static func big(_ b: ArraySlice<UInt8>) -> Int { b.reduce(0) { $0 << 8 | Int($1) } }

    /// Pixel size from the header of a PNG, or nil if the data is not a PNG.
    static func pngSize(_ d: Data) -> (width: Int, height: Int)? {
        guard let h = bytes(d, 0, 24), Array(h[0..<16]) ==
                [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52] else { return nil }
        return (big(h[16..<20]), big(h[20..<24]))
    }

    private static func fits(_ size: (width: Int, height: Int), side: Int, pixels: Int) -> Bool {
        return (1...side).contains(size.width) && (1...side).contains(size.height)
            && size.width <= pixels / size.height
    }

    static func isSprite(_ d: Data) -> Bool {
        guard let s = pngSize(d) else { return false }
        return fits(s, side: PetLimits.maxSpriteSide, pixels: PetLimits.maxSpritePixels)
    }

    static func isPNGIcon(_ d: Data) -> Bool {
        guard d.count <= PetLimits.maxIconBytes, let s = pngSize(d) else { return false }
        let side = PetLimits.maxIconSide
        return fits(s, side: side, pixels: side * side)
    }

    /// A PNG, or an ICO whose every image is a PNG or bitmap of acceptable size.
    static func isIcon(_ d: Data) -> Bool {
        if isPNGIcon(d) { return true }
        guard d.count <= PetLimits.maxIconBytes, let h = bytes(d, 0, 6), Array(h[0..<4]) == [0, 0, 1, 0] else { return false }
        let count = little(h[4..<6])
        guard (1...32).contains(count) else { return false }
        let side = PetLimits.maxIconSide
        for i in 0..<count {
            guard let e = bytes(d, 6 + 16 * i, 16),
                  let image = bytes(d, little(e[12..<16]), little(e[8..<12])) else { return false }
            let data = Data(image)
            if pngSize(data) != nil {
                guard isPNGIcon(data) else { return false }
            } else {
                // BITMAPINFOHEADER; an icon's height counts both the image and its mask.
                guard image.count >= 40, little(image[0..<4]) == 40 else { return false }
                let w = little(image[4..<8]), h = little(image[8..<12])
                guard (1...side).contains(w), (1...(2 * side)).contains(h) else { return false }
            }
        }
        return true
    }

    /// An ID3 tag or an MPEG Layer III frame.
    static func isMP3(_ d: Data) -> Bool {
        guard d.count <= PetLimits.maxSoundBytes, let h = bytes(d, 0, 4) else { return false }
        if Array(h[0..<3]) == [0x49, 0x44, 0x33] { return true }
        return h[0] == 0xFF && h[1] & 0xE0 == 0xE0 && h[1] & 0x06 == 0x02
    }
}
