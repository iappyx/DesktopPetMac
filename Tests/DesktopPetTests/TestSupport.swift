import AppKit
import XCTest
@testable import DesktopPet

/// A desktop that does not depend on the machine: one 1000x800 display whose working area spans y 24...750 (menu
/// bar on top, 50 pt Dock below; coordinates top-left), no windows, and the mouse at (100, 100).
class FakeDesktopTestCase: XCTestCase {
    private let savedScreens = DesktopGeometry.screenProvider
    private let savedWindows = DesktopGeometry.windowProvider
    private let savedMouse = DesktopGeometry.mouseProvider
    static let main = DesktopGeometry.Screen(frame: NSRect(x: 0, y: 0, width: 1000, height: 800),
                                             visibleFrame: NSRect(x: 0, y: 50, width: 1000, height: 726))
    /// Right of the main display, without menu bar or Dock.
    static let second = DesktopGeometry.Screen(frame: NSRect(x: 1000, y: 0, width: 1000, height: 800),
                                               visibleFrame: NSRect(x: 1000, y: 0, width: 1000, height: 800))
    var screens: [DesktopGeometry.Screen] = [] { didSet { DesktopGeometry.resetCaches() } }
    var windows: [[String: Any]] = [] { didSet { DesktopGeometry.resetCaches() } }
    /// Top-left coordinates on the fake display.
    var mouse = CGPoint(x: 100, y: 100)
    private var pets: [PetWindow] = []

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        screens = [Self.main]
        windows = []
        DesktopGeometry.screenProvider = { [unowned self] in self.screens }
        DesktopGeometry.windowProvider = { [unowned self] option, id in
            option.contains(.optionIncludingWindow)
                ? self.windows.filter { $0[kCGWindowNumber as String] as? CGWindowID == id } : self.windows
        }
        DesktopGeometry.mouseProvider = { [unowned self] in NSPoint(x: self.mouse.x, y: 800 - self.mouse.y) }
        DesktopGeometry.resetCaches()
        SoundPlayer.shared.enabled = false
        // Stops the process before a runaway spawn can flood WindowServer (see ValidationTests.limitWindows).
        var created = 0
        PetWindow.willCreateChild = {
            created += 1
            if created > PetLimits.maxChildWindows { fputs("error: too many child windows\n", stderr); exit(1) }
        }
    }

    override func tearDown() {
        pets.forEach { $0.closePet() }
        pets = []
        PetWindow.willCreateChild = nil
        DesktopGeometry.screenProvider = savedScreens
        DesktopGeometry.windowProvider = savedWindows
        DesktopGeometry.mouseProvider = savedMouse
        DesktopGeometry.resetCaches()
        super.tearDown()
    }

    func window(_ id: CGWindowID, _ r: CGRect, owner: String = "App", layer: Int = 0, alpha: Double = 1,
                pid: pid_t = 1, onScreen: Bool = true) -> [String: Any] {
        return [kCGWindowNumber as String: id, kCGWindowOwnerName as String: owner, kCGWindowLayer as String: layer,
                kCGWindowAlpha as String: alpha, kCGWindowOwnerPID as String: pid, kCGWindowIsOnscreen as String: onScreen,
                kCGWindowBounds as String: r.dictionaryRepresentation as NSDictionary]
    }

    static func png(_ w: Int, _ h: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    func value(_ s: String) -> PetValue { PetValue(s, ExpressionContext()) }

    func next(_ id: Int, _ only: PetOnly = .anywhere) -> PetNext { PetNext(id: id, probability: 100, only: only) }

    func animation(_ id: Int, name: String = "a", x: Int = 0, y: Int = 0, frames: [Int] = [0, 1], steps: Int = 100) -> PetAnimation {
        var a = PetAnimation(id: id, name: name)
        a.start.x = value("\(x)"); a.start.y = value("\(y)")
        a.end = a.start
        a.sequence.frames = frames
        a.sequence.totalSteps = steps
        return a
    }

    /// 40x40 frames, two of them. Animation 1 is the default one.
    func pet(_ animations: PetAnimation...) -> PetDefinition {
        let p = PetDefinition()
        p.pngData = Self.png(80, 40)
        p.tilesX = 2
        for a in animations { p.animations[a.id] = a; p.animationOrder.append(a.id) }
        return p
    }

    /// A pet running animation 1 at a position, with all timers stopped: the tests call the steps themselves.
    func make(_ p: PetDefinition, x: Double = 400, y: Double = 300, scale: Int = 1, manager: PetManager? = nil) throws -> PetWindow {
        let w = PetWindow(pet: p, sprites: try SpriteSheet(pet: p), scale: scale, manager: manager)
        pets.append(w)
        w.setNewAnimation(1)
        w.animationStep = 1
        w.positionX = x
        w.positionY = y
        w.applyPosition()
        return w
    }
}
