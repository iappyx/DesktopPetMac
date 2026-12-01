import AppKit
import AVFoundation

/// Sliced sprite frames for one pet definition, shared by every window showing that pet.
final class SpriteSheet {
    let frames: [CGImage]
    /// Unscaled frame size in points.
    let frameWidth: Int
    let frameHeight: Int
    let icon: NSImage?

    init(pet: PetDefinition) throws {
        guard MediaCheck.isSprite(pet.pngData) else { throw PetXMLError.invalid("sprite sheet (not a PNG, or too large)") }
        guard let source = NSImage(data: pet.pngData),
              let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw PetXMLError.missing("image/png (undecodable)")
        }
        let w = cg.width / pet.tilesX
        let h = cg.height / pet.tilesY
        guard w >= 1, h >= 1, w <= PetLimits.maxFrameSide, h <= PetLimits.maxFrameSide,
              pet.tilesX <= PetLimits.maxTiles / pet.tilesY else {
            throw PetXMLError.invalid("sprite sheet size (tilesx/tilesy)")
        }
        frameWidth = w
        frameHeight = h
        var list: [CGImage] = []
        list.reserveCapacity(pet.tilesX * pet.tilesY)
        for row in 0..<pet.tilesY {
            for col in 0..<pet.tilesX {
                let rect = CGRect(x: col * w, y: row * h, width: w, height: h)
                if let f = cg.cropping(to: rect) { list.append(f) }
            }
        }
        frames = list
        if let d = pet.iconData, let img = NSImage(data: d) {
            icon = img
        } else {
            icon = nil
        }
    }

    func frame(_ index: Int) -> CGImage? {
        guard !frames.isEmpty else { return nil }
        return frames[min(max(index, 0), frames.count - 1)]
    }
}

/// Plays the base64 MP3 sounds attached to animations (replaces NAudio).
final class SoundPlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = SoundPlayer()
    var volume: Float = 0.5
    var enabled = true {
        didSet { if !enabled { stopAll() } }
    }
    /// Tests replace these, since starting fails on machines without an audio device.
    var make: (Data) throws -> AVAudioPlayer = { try AVAudioPlayer(data: $0) }
    var start: (AVAudioPlayer) -> Bool = { $0.play() }
    private(set) var players: [ObjectIdentifier: AVAudioPlayer] = [:]

    func play(_ sound: PetSound) {
        guard enabled, volume > 0, players.count < PetLimits.maxSoundsPlaying else { return }
        do {
            let p = try make(sound.data)
            p.volume = volume
            p.numberOfLoops = max(0, sound.loop)
            p.delegate = self
            players[ObjectIdentifier(p)] = p
            // A sound that does not start never finishes either, so it must not count as playing.
            if !start(p) {
                players.removeValue(forKey: ObjectIdentifier(p))
                NSLog("DesktopPet: cannot start sound")
            }
        } catch {
            NSLog("DesktopPet: cannot play sound: \(error)")
        }
    }

    private func stopAll() {
        players.values.forEach { $0.stop() }
        players.removeAll()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        player.stop()
        players.removeValue(forKey: ObjectIdentifier(player))
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        players.removeValue(forKey: ObjectIdentifier(player))
    }
}
