import Foundation

/// A value from the XML that may be a constant or an expression (C# TValue).
struct PetValue {
    var compute: String
    var isDynamic: Bool
    var isScreen: Bool
    var value: Int

    init(_ text: String?, _ ctx: ExpressionContext) {
        let t = (text ?? "0").trimmingCharacters(in: .whitespacesAndNewlines)
        compute = t.isEmpty ? "0" : t
        isDynamic = Expression.isDynamic(compute)
        isScreen = Expression.isScreen(compute)
        value = Expression.evaluate(compute, ctx)
    }

    static let zero = PetValue("0", ExpressionContext())

    /// Re-evaluates if dynamic / screen dependent, otherwise returns the cached value.
    func get(_ ctx: ExpressionContext) -> Int {
        if isDynamic || isScreen { return Expression.evaluate(compute, ctx) }
        return value
    }
}

struct PetMovement {
    var x = PetValue.zero
    var y = PetValue.zero
    var interval = PetValue("1000", ExpressionContext())
    var offsetY = 0
    var opacity = 1.0
}

/// Where the pet must be for a <next> to be eligible (C# TNextAnimation.TOnly). Since upstream v2.0 these are
/// plain values, not bit flags: `matches` holds the selection rule. As a `where` argument, `.anywhere` (NONE)
/// means "consider every candidate".
enum PetOnly {
    case anywhere, taskbar, window, windowSide, horizontal, horizontalPlus, vertical, verticalPlus, petSide

    static func parse(_ s: String?) -> PetOnly {
        switch s ?? "" {
        case "taskbar": return .taskbar
        case "window": return .window
        case "windowSide": return .windowSide
        case "horizontal": return .horizontal
        case "horizontal+": return .horizontalPlus
        case "vertical": return .vertical
        case "vertical+": return .verticalPlus
        case "petSide": return .petSide
        default: return .anywhere      // "none", "" and unknown values
        }
    }

    /// Port of the filter in Animations.SetNextGeneralAnimation (v2.0+): "none" entries always qualify,
    /// horizontal+ covers horizontal/window/taskbar, vertical+ covers vertical/windowSide/petSide,
    /// anything else must match exactly.
    func isEligible(where place: PetOnly) -> Bool {
        if self == .anywhere || place == .anywhere || self == place { return true }
        if self == .horizontalPlus && [.horizontal, .window, .taskbar].contains(place) { return true }
        if self == .verticalPlus && [.vertical, .windowSide, .petSide].contains(place) { return true }
        return false
    }
}

/// Which side the other pet must be on for an <interact> next (C# TNextAnimation.TDirection).
enum PetDirection {
    case any, inFront, behind

    static func parse(_ s: String?) -> PetDirection {
        switch s ?? "" {
        case "infront": return .inFront
        case "behind": return .behind
        default: return .any
        }
    }
}

struct PetNext {
    var id: Int
    var probability: Int
    var only: PetOnly
    /// <interact> only: the other pet's animation id that triggers this one, and where that pet must be.
    var trigger = -1
    var direction = PetDirection.any
}

struct PetSequence {
    var repeatCount = PetValue.zero
    var repeatFrom = 0
    var frames: [Int] = []
    var totalSteps = 1
    var action = ""

    func calculateTotalSteps(_ ctx: ExpressionContext) -> Int {
        return PetLimits.steps(frames.count + (frames.count - repeatFrom) * repeatCount.get(ctx))
    }
}

struct PetAnimation {
    var id: Int
    var name: String
    var start = PetMovement()
    var end = PetMovement()
    var sequence = PetSequence()
    var endAnimation: [PetNext] = []
    var endBorder: [PetNext] = []
    var endGravity: [PetNext] = []
    var endInteract: [PetNext] = []
    var hasGravity = false
    var hasBorder = false

    /// Port of TAnimation.UpdateValues(): re-evaluate dynamic values and apply the pixel scale.
    mutating func updateValues(_ ctx: ExpressionContext) {
        if sequence.repeatCount.isDynamic {
            sequence.totalSteps = sequence.calculateTotalSteps(ctx)
        }
        if start.interval.isDynamic || start.x.isDynamic || start.y.isDynamic || start.x.isScreen || start.y.isScreen {
            start.interval.value = start.interval.get(ctx)
            start.x.value = start.x.get(ctx)
            start.y.value = start.y.get(ctx)
        }
        if end.interval.isDynamic || end.x.isDynamic || end.y.isDynamic || end.x.isScreen || end.y.isScreen {
            end.interval.value = end.interval.get(ctx)
            end.x.value = end.x.get(ctx)
            end.y.value = end.y.get(ctx)
        }
        if ctx.scale > 1 {
            let s = ctx.scale
            start.x.value *= s; start.y.value *= s
            end.x.value *= s; end.y.value *= s
            start.offsetY *= s; end.offsetY *= s
        }
    }
}

struct PetSpawn {
    var id: Int
    var probability: Int
    var x = PetValue.zero
    var y = PetValue.zero
    var next = 1
}

struct PetChild {
    var animationID: Int
    var x = PetValue.zero
    var y = PetValue.zero
    var next = 1
}

struct PetSound {
    var animationID: Int
    var probability: Int
    var loop: Int
    var data: Data
}

/// Everything parsed from one animations.xml (C# Animations + parts of Xml).
final class PetDefinition {
    var author = ""
    var title = ""
    var petName = "Pet"
    var version = ""
    var info = ""
    var iconData: Data?

    var pngData = Data()
    var tilesX = 1
    var tilesY = 1
    /// <image><skins>: the sprite sheet holds this many equal sets of frames (variants of the pet).
    var skins = 1

    var animations: [Int: PetAnimation] = [:]
    var animationOrder: [Int] = []
    var spawns: [PetSpawn] = []
    var children: [Int: [PetChild]] = [:]
    var sounds: [Int: PetSound] = [:]

    var animationDrag = 1
    var animationFall = 1
    var animationKill = -1
    var animationSync = 1
    var animationToss = -1
    var animationFallSoft = 1
    var animationFallHard = 1

    // MARK: next-animation selection (C# SetNextGeneralAnimation)

    /// Weighted random pick among the eligible entries; -1 if there is none.
    func pick(_ list: [PetNext], where place: PetOnly = .anywhere) -> Int {
        let eligible = list.filter { $0.only.isEligible(where: place) }
        let total = eligible.reduce(0) { $0 + $1.probability }
        guard total > 0 else { return -1 }
        let r = Int.random(in: 1...total)
        var sum = 0
        for n in eligible {
            sum += n.probability
            if sum >= r { return n.id }
        }
        return -1
    }

    /// Plays the sound attached to an animation, if any, with its probability (C# Animations.StartSound).
    /// Called whenever an animation starts, so key animations (drag, fall, toss, …) get their sounds too.
    func startSound(_ id: Int) {
        if let snd = sounds[id], Int.random(in: 0..<100) < snd.probability {
            SoundPlayer.shared.play(snd)
        }
    }

    func nextBorderAnimation(_ id: Int, where place: PetOnly) -> Int {
        return pick(animations[id]?.endBorder ?? [], where: place)
    }
    func nextSequenceAnimation(_ id: Int, where place: PetOnly) -> Int {
        return pick(animations[id]?.endAnimation ?? [], where: place)
    }
    func nextGravityAnimation(_ id: Int, where place: PetOnly) -> Int {
        return pick(animations[id]?.endGravity ?? [], where: place)
    }

    func randomSpawn() -> PetSpawn {
        guard !spawns.isEmpty else {
            return PetSpawn(id: 0, probability: 100, x: .zero, y: .zero, next: animationOrder.first ?? 1)
        }
        let total = spawns.reduce(0) { $0 + $1.probability }
        let r = total > 0 ? Int.random(in: 0..<total) : 0
        var sum = 0
        for s in spawns {
            sum += s.probability
            if sum >= r { return s }
        }
        return spawns[0]
    }

    func animation(_ id: Int) -> PetAnimation {
        if let a = animations[id] { return a }
        var a = PetAnimation(id: 0, name: "NULL")
        a.start.interval.value = 1000
        a.end.interval.value = 1000
        a.sequence.frames = [0]
        return a
    }
}
