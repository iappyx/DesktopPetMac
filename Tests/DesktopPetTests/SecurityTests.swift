import AppKit
import XCTest
@testable import DesktopPet

/// Pets and READMEs are downloaded, so hostile ones must not crash or hang the app or open other apps.
final class SecurityTests: XCTestCase {
    private func xml(_ animation: String = "", image: String = "") -> Data {
        return Data("""
        <animations><header><title>t</title></header><image>\(image)<png>AAAA</png></image>
        <animations><animation id="1">\(animation)</animation></animations></animations>
        """.utf8)
    }

    private func evaluate(_ s: String) -> Int { Expression.evaluate(s, ExpressionContext()) }

    private func pngPet(tilesX: Int = 1, tilesY: Int = 1) -> PetDefinition {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let pet = PetDefinition()
        pet.pngData = rep.representation(using: .png, properties: [:])!
        pet.tilesX = tilesX
        pet.tilesY = tilesY
        pet.animations[1] = PetAnimation(id: 1, name: "a")
        pet.animationOrder = [1]
        return pet
    }

    private func links(_ markdown: String) -> [URL] {
        let s = PetManager.renderMarkdown(markdown, baseURL: URL(string: "https://github.com/a/b/")!)
        var found: [URL] = []
        s.enumerateAttribute(.link, in: NSRange(location: 0, length: s.length)) { v, _, _ in
            if let u = v as? URL { found.append(u) } else if v != nil { XCTFail("link is not a URL") }
        }
        return found
    }

    // MARK: - README links

    func testUnsafeLinksAreRemoved() {
        for url in ["file:///System/Applications/Calculator.app", "FILE:///etc/hosts", "smb://example.invalid/x",
                    "shortcuts://run-shortcut?name=x", "javascript:alert(1)", "mailto:a@example.com", "https:foo"] {
            XCTAssertEqual(links("[guide](\(url))"), [], url)
        }
        XCTAssertEqual(links("<file:///etc/hosts>"), [])
        XCTAssertEqual(links("file:///etc/hosts smb://example.invalid/x a@example.com"), [])
    }

    func testWebLinksAreKept() {
        XCTAssertEqual(links("[a](https://example.com/x)").map(\.absoluteString), ["https://example.com/x"])
        XCTAssertEqual(links("[a](http://example.com/x)").map(\.absoluteString), ["http://example.com/x"])
        XCTAssertEqual(links("[a](../neko)").map(\.absoluteString), ["https://github.com/a/neko"])
        XCTAssertEqual(links("see https://example.com/y").map(\.absoluteString), ["https://example.com/y"])
    }

    // MARK: - Hostile pet files

    func testHugeXMLNumber() throws {
        let pet = try PetXML.load(data: xml(image: "<tilesx>1e300</tilesx>"))
        XCTAssertEqual(pet.tilesX, PetLimits.maxValue)
    }

    func testNonFiniteOpacity() throws {
        let pet = try PetXML.load(data: xml("<start><opacity>nan</opacity></start>"))
        XCTAssertEqual(pet.animations[1]?.start.opacity, 1)
    }

    func testHugeRepeat() throws {
        let frames = String(repeating: "<frame>0</frame>", count: 20)
        for from in ["0", "-9223372036854775808", "9223372036854775807"] {
            let pet = try PetXML.load(data: xml(
                "<sequence repeat=\"9223372036854775807\" repeatfrom=\"\(from)\">\(frames)</sequence>"))
            let steps = try XCTUnwrap(pet.animations[1]?.sequence.totalSteps)
            XCTAssertTrue((1...PetLimits.maxSteps).contains(steps), from)
        }
    }

    func testHugeDynamicRepeat() throws {
        let pet = try PetXML.load(data: xml(
            "<sequence repeat=\"9223372036854775807+random*0\"><frame>0</frame><frame>0</frame></sequence>"))
        var animation = try XCTUnwrap(pet.animations[1])
        animation.updateValues(ExpressionContext())
        XCTAssertLessThanOrEqual(animation.sequence.totalSteps, PetLimits.maxSteps)
    }

    func testDeepXML() {
        let n = 200_000
        let deep = String(repeating: "<a>", count: n) + String(repeating: "</a>", count: n)
        XCTAssertThrowsError(try PetXML.load(data: Data(deep.utf8)))
    }

    func testHugeDecimal() {
        XCTAssertEqual(evaluate("99999999999999999999.0"), PetLimits.maxValue)
        XCTAssertEqual(evaluate("-99999999999999999999.0"), -PetLimits.maxValue)
        XCTAssertEqual(evaluate("Convert(99999999999999999999.0, System.Int32)"), PetLimits.maxValue)
        XCTAssertEqual(evaluate("9223372036854775807"), PetLimits.maxValue)
    }

    func testMinimumIntegerDividedByMinusOne() {
        XCTAssertEqual(evaluate("(0-9223372036854775807-1)/(0-1)"), -PetLimits.maxValue)
        XCTAssertEqual(evaluate("(0-9223372036854775807-1)%(0-1)"), 0)
    }

    func testDeepExpressions() {
        for unit in ["(", "-", "+", "Convert("] {
            XCTAssertEqual(evaluate(String(repeating: unit, count: 200_000) + "1"), 0)
        }
    }

    func testNormalExpressionsStillWork() {
        var c = ExpressionContext()
        c.screenW = 1001
        c.imageW = 40
        XCTAssertEqual(Expression.evaluate("(screenW-imageW)/2", c), 480)
        XCTAssertEqual(Expression.evaluate("Convert(screenW*0.5, System.Int32)", c), 500)
        XCTAssertEqual(Expression.evaluate("-7/2 + 7%4", c), 0)
        XCTAssertEqual(evaluate(String(repeating: "(", count: 20) + "5" + String(repeating: ")", count: 20)), 5)
    }

    func testBadTileCounts() {
        for (x, y) in [(1 << 40, 1 << 40), (5, 1), (1, 5), (Int.max, 1)] {
            XCTAssertThrowsError(try SpriteSheet(pet: pngPet(tilesX: x, tilesY: y)))
        }
        XCTAssertEqual(try SpriteSheet(pet: pngPet(tilesX: 2, tilesY: 2)).frames.count, 4)
    }

    func testNegativeSpawnDoesNotRecurse() throws {
        _ = NSApplication.shared
        for id in [-1, Int.min] {
            let pet = pngPet()
            pet.spawns = [PetSpawn(id: 1, probability: 100, next: id)]
            let window = PetWindow(pet: pet, sprites: try SpriteSheet(pet: pet), scale: 1, manager: nil)
            window.play()
            window.closePet()
        }
    }

    func testOffScreenSpawnDoesNotRaise() throws {
        _ = NSApplication.shared
        let pet = pngPet()
        pet.spawns = [PetSpawn(id: 1, probability: 100, x: PetValue("9223372036854775807", ExpressionContext()),
                               y: PetValue("-9223372036854775807", ExpressionContext()), next: 1)]
        let window = PetWindow(pet: pet, sprites: try SpriteSheet(pet: pet), scale: 4, manager: nil)
        window.play()
        window.closePet()
    }

    func testCoordinatesAreBounded() {
        XCTAssertEqual(PetLimits.coordinate(1e30), PetLimits.maxCoordinate)
        XCTAssertEqual(PetLimits.coordinate(.nan), 0)
    }

    // MARK: - README performance (the old code needed over 10 s for 32 KB)

    func testHostileReadmesAreFast() {
        for unit in ["[", "[](", "![", ". ", "e\u{301}\u{301}["] {
            let text = String(repeating: unit, count: 65_536 / unit.utf8.count)
            let start = Date()
            _ = PetCatalog.summarize(text)
            XCTAssertLessThan(Date().timeIntervalSince(start), 2, "summarize \(unit)")
            let render = Date()
            _ = PetManager.renderMarkdown(text, baseURL: URL(string: "https://github.com/")!)
            XCTAssertLessThan(Date().timeIntervalSince(render), 5, "render \(unit)")
        }
    }

    func testDescriptionIsUnchangedForNormalReadmes() {
        XCTAssertEqual(PetCatalog.summarize("# Pet\n\n## Description\nA **nice** [sheep](https://a.b). More text."),
                       "A nice sheep.")
        XCTAssertNil(PetCatalog.summarize("# Only a title"))
    }
}
