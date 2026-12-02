import AVFoundation
import XCTest
@testable import DesktopPet

final class ModelTests: FakeDesktopTestCase {
    private func eval(_ s: String, _ c: ExpressionContext = ExpressionContext()) -> Int { Expression.evaluate(s, c) }

    // MARK: - Expressions

    func testArithmetic() {
        for (s, v) in [("", 0), ("  7 ", 7), ("1+2*3", 7), ("(1+2)*3", 9), ("-7/2", -3), ("7%4", 3), ("5/0", 0), ("5%0", 0),
                       ("7.5+1", 8), ("7.5-1", 6), ("2.5*2", 5), ("5.0/2", 2), ("5.0/0", 0), ("7.5%2", 1), ("7.5%0", 0),
                       (".5*4", 2), ("--3", 3), ("+3", 3), ("1 ? 2", 1), ("(4", 4), (")", 0), (",", 0), ("1+", 1),
                       ("1.2.3", 0), ("99999999999999999999999+0", 0), ("_x1.y", 0), ("CONVERT(7.9, System.Int32)", 7),
                       ("Convert 3", 3)] {
            XCTAssertEqual(eval(s), v, s)
        }
    }

    func testIdentifiers() {
        var c = ExpressionContext()
        (c.screenW, c.screenH, c.areaW, c.areaH) = (1, 2, 3, 4)
        (c.imageW, c.imageH, c.imageX, c.imageY) = (5, 6, 7, 8)
        (c.random, c.randS, c.scale) = (9, 10, 11)
        for (i, name) in ["screenW", "screenH", "areaW", "areaH", "imageW", "imageH", "imageX", "imageY", "random", "randS",
                          "scale"].enumerated() {
            XCTAssertEqual(eval(name, c), i + 1, name)
        }
        XCTAssertEqual(eval("unknown", c), 0)
    }

    func testFlippedParentMirrorsImageWidth() {
        var c = ExpressionContext()
        (c.imageX, c.imageW, c.parentFlipped) = (100, 40, true)
        XCTAssertEqual(eval("imageX-imageW", c), 140)
        XCTAssertEqual(eval("imageX+imageW", c), 60)
    }

    func testTokens() {
        XCTAssertEqual(Expression.tokenize("a+(1,.5)"),
                       [.ident("a"), .op("+"), .lparen, .num(.int(1)), .comma, .num(.double(0.5)), .rparen])
        XCTAssertNotEqual(Expression.Token.lparen, .rparen)
        XCTAssertNotEqual(Expression.Token.op("+"), .op("-"))
    }

    func testUnknownOperators() {
        XCTAssertEqual(Num.binary("^", .int(2), .int(3)).asInt, 0)
        XCTAssertEqual(Num.binary("^", .double(2), .int(3)).asDouble, 0)
        XCTAssertEqual(Num.int(2).asDouble, 2)
    }

    func testLimits() {
        XCTAssertEqual(PetLimits.int(.infinity), 0)
        XCTAssertEqual(PetLimits.int(1e300), .max)
        XCTAssertEqual(PetLimits.int(-1e300), .min)
        XCTAssertEqual(PetLimits.int(-1.9), -1)
        XCTAssertEqual(PetLimits.value(.min), -PetLimits.maxValue)
        XCTAssertEqual(PetLimits.steps(.max), PetLimits.maxSteps)
        XCTAssertEqual(PetLimits.coordinate(-1e30), -PetLimits.maxCoordinate)
    }

    // MARK: - Values and animations

    func testValues() {
        XCTAssertEqual(PetValue(nil, ExpressionContext()).value, 0)
        XCTAssertEqual(PetValue("  ", ExpressionContext()).compute, "0")
        var c = ExpressionContext()
        (c.screenW, c.imageX, c.imageW) = (500, 9, 40)
        XCTAssertEqual(value("screenW").get(c), 500)
        XCTAssertEqual(value("imageX").get(c), 9)
        XCTAssertEqual(value("imageW").get(c), 0)       // a cached constant, like the original
        for s in ["random", "randS", "imageX", "imageY"] { XCTAssertTrue(value(s).isDynamic, s) }
        for s in ["screenW", "areaH"] { XCTAssertTrue(value(s).isScreen, s) }
        XCTAssertFalse(value("12").isDynamic || value("12").isScreen)
    }

    func testOnly() {
        let all: [(String?, PetOnly)] = [("taskbar", .taskbar), ("window", .window), ("horizontal", .horizontal),
                                         ("horizontal+", .horizontalPlus), ("vertical", .vertical), ("none", .anywhere), (nil, .anywhere)]
        for (s, only) in all { XCTAssertEqual(PetOnly.parse(s), only) }
    }

    func testUpdateValues() {
        var a = animation(1, x: 3, y: -2)
        a.start.offsetY = 5
        a.end.offsetY = 6
        var c = ExpressionContext()
        c.scale = 2
        a.updateValues(c)
        XCTAssertEqual([a.start.x.value, a.start.y.value, a.end.x.value, a.end.y.value, a.start.offsetY, a.end.offsetY],
                       [6, -4, 6, -4, 10, 12])
        var d = animation(1)
        d.start.x = value("screenW/10"); d.start.y = value("random"); d.start.interval = value("randS")
        d.end.x = value("imageX"); d.end.y = value("areaH"); d.end.interval = value("randS+1")
        d.sequence.repeatCount = value("random")
        (c.scale, c.screenW, c.random, c.randS, c.imageX, c.areaH) = (1, 1000, 7, 50, 4, 8)
        d.updateValues(c)
        XCTAssertEqual([d.start.x.value, d.start.y.value, d.start.interval.value], [100, 7, 50])
        XCTAssertEqual([d.end.x.value, d.end.y.value, d.end.interval.value], [4, 8, 51])
        XCTAssertEqual(d.sequence.totalSteps, 2 + 2 * 7)
    }

    // MARK: - Choosing what comes next

    func testNextAnimations() {
        var a = animation(1)
        a.endAnimation = [next(2, .window), next(3, .taskbar)]
        a.endBorder = [next(4, .vertical)]
        a.endGravity = [next(5)]
        let p = pet(a)
        XCTAssertEqual(p.nextSequenceAnimation(1, where: .window), 2)
        XCTAssertEqual(p.nextSequenceAnimation(1, where: .taskbar), 3)
        XCTAssertEqual(p.nextSequenceAnimation(1, where: .horizontal), -1)
        XCTAssertEqual(p.nextBorderAnimation(1, where: .vertical), 4)
        XCTAssertEqual(p.nextGravityAnimation(1, where: .taskbar), 5)
        for f in [p.nextBorderAnimation, p.nextGravityAnimation, p.nextSequenceAnimation] { XCTAssertEqual(f(99, .anywhere), -1) }
    }

    func testProbabilities() {
        var a = animation(1)
        a.endAnimation = [PetNext(id: 2, probability: 0, only: .anywhere), PetNext(id: 3, probability: 10, only: .anywhere),
                          PetNext(id: 4, probability: 10, only: .anywhere)]
        let p = pet(a)
        let seen = Set((0..<300).map { _ in p.nextSequenceAnimation(1, where: .anywhere) })
        XCTAssertEqual(seen, [3, 4])
        p.animations[1]?.endAnimation = [PetNext(id: 2, probability: 0, only: .anywhere)]
        XCTAssertEqual(p.nextSequenceAnimation(1, where: .anywhere), -1)
    }

    func testSpawns() {
        let p = pet(animation(7))
        XCTAssertEqual(p.randomSpawn().next, 7)
        XCTAssertEqual(PetDefinition().randomSpawn().next, 1)
        p.spawns = [PetSpawn(id: 1, probability: 50, next: 2), PetSpawn(id: 2, probability: 50, next: 3)]
        XCTAssertEqual(Set((0..<300).map { _ in p.randomSpawn().id }), [1, 2])
        p.spawns = [PetSpawn(id: 5, probability: 0)]
        XCTAssertEqual(p.randomSpawn().id, 5)
        p.spawns = [PetSpawn(id: 6, probability: -1)]
        XCTAssertEqual(p.randomSpawn().id, 6)
    }

    func testUnknownAnimation() {
        let a = pet().animation(42)
        XCTAssertEqual(a.name, "NULL")
        XCTAssertEqual(a.start.interval.value, 1000)
    }

    // MARK: - Sounds and sprites

    /// One second of silence. AVAudioPlayer plays WAV too, and the tests need no MP3 encoder.
    private var silence: Data {
        func le(_ v: UInt32, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * UInt32($0))) } }
        let fmt = le(16, 4) + le(1, 2) + le(1, 2) + le(8000, 4) + le(16_000, 4) + le(2, 2) + le(16, 2)
        return Data("RIFF".utf8) + Data(le(36 + 16_000, 4)) + Data("WAVEfmt ".utf8) + Data(fmt)
            + Data("data".utf8) + Data(le(16_000, 4)) + Data(count: 16_000)
    }

    private func sound(_ data: Data, probability: Int = 100) -> PetSound {
        PetSound(animationID: 1, probability: probability, loop: 0, data: data)
    }

    func testSoundPlayer() throws {
        let player = SoundPlayer()
        player.start = { _ in true }
        player.play(sound(Data("no sound".utf8)))
        XCTAssertTrue(player.players.isEmpty)
        player.enabled = false
        player.play(sound(silence))
        XCTAssertTrue(player.players.isEmpty)
        player.enabled = true
        player.volume = 0
        player.play(sound(silence))
        XCTAssertTrue(player.players.isEmpty)
        player.volume = 0.5
        player.play(sound(silence))
        let one = try XCTUnwrap(player.players.values.first)
        XCTAssertEqual(one.volume, 0.5)
        player.audioPlayerDidFinishPlaying(one, successfully: true)
        XCTAssertTrue(player.players.isEmpty)
        for _ in 0..<(PetLimits.maxSoundsPlaying + 3) { player.play(sound(silence)) }
        XCTAssertEqual(player.players.count, PetLimits.maxSoundsPlaying)
        player.players.values.forEach { $0.stop() }
    }

    /// These used to count as playing forever, so that after 16 of them no sound played at all.
    func testSoundsThatFailDoNotPileUp() throws {
        let player = SoundPlayer()
        player.start = { _ in false }
        for _ in 0..<(2 * PetLimits.maxSoundsPlaying) { player.play(sound(silence)) }
        XCTAssertTrue(player.players.isEmpty)
        player.start = { _ in true }
        player.play(sound(silence))
        let p = try XCTUnwrap(player.players.values.first)
        player.audioPlayerDecodeErrorDidOccur(p, error: nil)
        XCTAssertTrue(player.players.isEmpty)
    }

    /// Stands in for playing, so the test needs no audio device.
    private final class StoppablePlayer: AVAudioPlayer {
        static var stops = 0
        override func stop() { Self.stops += 1; super.stop() }
    }

    func testDisablingStopsSounds() throws {
        let player = SoundPlayer()
        player.start = { _ in true }
        player.make = { try StoppablePlayer(data: $0) }
        StoppablePlayer.stops = 0
        player.play(PetSound(animationID: 1, probability: 100, loop: 1000, data: silence))
        player.play(sound(silence))
        player.enabled = true
        XCTAssertEqual(player.players.count, 2, "still on: nothing stops")
        player.enabled = false
        XCTAssertTrue(player.players.isEmpty)
        XCTAssertEqual(StoppablePlayer.stops, 2)
    }

    func testDefaultStartPlays() throws {
        let p = try AVAudioPlayer(data: silence)
        p.volume = 0
        XCTAssertEqual(SoundPlayer().start(p), p.isPlaying)
        p.stop()
    }

    func testStartSound() {
        let player = SoundPlayer.shared
        let start = player.start
        player.start = { _ in true }
        player.enabled = true
        defer { player.enabled = false; player.start = start }
        let p = pet(animation(1))
        let before = player.players.count
        p.sounds = [1: sound(silence, probability: 0)]
        p.startSound(1)
        p.startSound(2)
        XCTAssertEqual(player.players.count, before)
        p.sounds = [1: sound(silence)]
        p.startSound(1)
        XCTAssertEqual(player.players.count, before + 1)
        for q in player.players.values { q.stop(); player.audioPlayerDidFinishPlaying(q, successfully: true) }
    }

    func testSprites() throws {
        let p = pet(animation(1))
        p.iconData = Self.png(16, 16)
        let s = try SpriteSheet(pet: p)
        XCTAssertEqual([s.frameWidth, s.frameHeight, s.frames.count], [40, 40, 2])
        XCTAssertNotNil(s.icon)
        XCTAssertTrue(s.frame(-5) === s.frames[0])
        XCTAssertTrue(s.frame(99) === s.frames[1])
        p.iconData = nil
        XCTAssertNil(try SpriteSheet(pet: p).icon)
    }

    // MARK: - XML

    func testFullPetIsParsed() throws {
        let png = Self.png(80, 40).base64EncodedString()
        let names = ["fall", "drag", "kill", "sync", "toss", "fall soft", "fall hard"]
        let keys = names.enumerated().map { "<animation id=\"\($0 + 10)\"><name>\($1)</name></animation>" }.joined()
        let p = try PetXML.load(data: Data("""
        <animations><header><author>A</author><title>T</title><petname>A very long pet name</petname>
        <version>1.2</version><info><![CDATA[I & J]]></info></header>
        <image><tilesx>2</tilesx><tilesy>0</tilesy><png>data:image/png;base64,\(png)</png></image>
        <spawns><spawn id="3" probability="40"><x>screenW</x><y>5</y><next>2</next></spawn></spawns>
        <animations><animation id="1"><name>walk</name>
        <start><x>-3</x><y>1</y><interval>50</interval><offsety>2</offsety><opacity>0.5</opacity></start>
        <end><x>-4</x><y>2</y><interval>60</interval><offsety>3</offsety><opacity>0.25</opacity></end>
        <sequence repeat="4" repeatfrom="1"><frame>0</frame><frame>1</frame><frame>x</frame><frame>1.5</frame>
        <next probability="30" only="taskbar">2</next><next>bad</next><action>flip</action></sequence>
        <border><next only="window">3</next></border><gravity><next>4</next></gravity></animation>\(keys)</animations>
        <childs><child animationid="1"><x>imageX</x><y>6</y><next>9</next></child></childs></animations>
        """.utf8))
        XCTAssertEqual([p.author, p.title, p.petName, p.version, p.info], ["A", "T", "A very long pet", "1.2", "I & J"].map {
            $0 == "A very long pet" ? String("A very long pet name".prefix(16)) : $0 })
        XCTAssertEqual([p.tilesX, p.tilesY], [2, 1])
        XCTAssertEqual(p.pngData, Self.png(80, 40))
        let a = try XCTUnwrap(p.animations[1])
        XCTAssertEqual([a.start.x.value, a.start.y.value, a.start.interval.value, a.start.offsetY], [-3, 1, 50, 2])
        XCTAssertEqual([a.end.x.value, a.end.y.value, a.end.interval.value, a.end.offsetY], [-4, 2, 60, 3])
        XCTAssertEqual([a.start.opacity, a.end.opacity], [0.5, 0.25])
        XCTAssertEqual(a.sequence.frames, [0, 1])
        XCTAssertEqual(a.sequence.totalSteps, 2 + (2 - 1 - 1) * 4)
        XCTAssertEqual(a.sequence.action, "flip")
        XCTAssertEqual(a.endAnimation.map(\.id), [2, 1])
        XCTAssertEqual(a.endAnimation.map(\.probability), [30, 100])
        XCTAssertEqual(a.endAnimation.map(\.only), [.taskbar, .anywhere])
        XCTAssertTrue(a.hasBorder && a.hasGravity)
        XCTAssertEqual(a.endBorder.map(\.only), [.window])
        XCTAssertEqual(a.endGravity.map(\.id), [4])
        XCTAssertEqual([p.animationFall, p.animationDrag, p.animationKill, p.animationSync, p.animationToss,
                        p.animationFallSoft, p.animationFallHard], Array(10...16))
        XCTAssertEqual(p.spawns.map(\.id), [3])
        XCTAssertEqual(p.spawns[0].y.value, 5)
        XCTAssertEqual(p.children[1]?.map(\.next), [9])
    }

    func testMissingParts() {
        for s in ["<animations/>", "<animations><image/></animations>", "<animations><image><png>!</png></image></animations>",
                  "<animations><image><png>AAAA</png></image></animations>", "<animations>", ""] {
            XCTAssertThrowsError(try PetXML.load(data: Data(s.utf8)), s) { XCTAssertFalse($0.localizedDescription.isEmpty) }
        }
        XCTAssertTrue(PetXMLError.invalid("x").localizedDescription.contains("invalid x"))
    }

    func testBase64() {
        XCTAssertEqual(PetXML.decodeBase64("aGk"), Data("hi".utf8))
        XCTAssertEqual(PetXML.decodeBase64(" a G\nk= "), Data("hi".utf8))
        XCTAssertNil(PetXML.decodeBase64("***"))
    }

    func testNodeNumbers() {
        let n = XMLNode(name: "n", qualifiedName: "n", attributes: ["a": "5", "b": "x"])
        let c = XMLNode(name: "c", qualifiedName: "c", attributes: [:])
        c.text = " 1.5 "
        n.children = [c]
        XCTAssertEqual([n.attrInt("a"), n.attrInt("b", 7), n.attrInt("z", 8), n.childInt("c"), n.childInt("z", 9)], [5, 7, 8, 1, 9])
        XCTAssertEqual([n.childDouble("c", 0), n.childDouble("z", 2)], [1.5, 2])
        c.text = "1e300"
        XCTAssertEqual(n.childDouble("c", 0), Double(PetLimits.maxValue))
        XCTAssertNil(n.childText("z"))
        XCTAssertEqual(n.all("c").count, 1)
    }

    /// XMLParser does not report all of these for data the app accepts, so they are called directly.
    func testDTDCallbacksReject() {
        let parser = XMLParser(data: Data())
        let calls: [(XMLTreeBuilder) -> Void] = [
            { $0.parser(parser, foundInternalEntityDeclarationWithName: "x", value: nil) },
            { $0.parser(parser, foundExternalEntityDeclarationWithName: "x", publicID: nil, systemID: nil) },
            { $0.parser(parser, foundUnparsedEntityDeclarationWithName: "x", publicID: nil, systemID: nil, notationName: nil) },
            { XCTAssertEqual($0.parser(parser, resolveExternalEntityName: "x", systemID: nil), Data()) },
        ]
        for call in calls {
            let b = XMLTreeBuilder()
            call(b)
            XCTAssertNotNil(b.rejection)
        }
    }
}
