import AppKit
import XCTest
@testable import DesktopPet

/// The animation state machine, one step at a time on a fake desktop. Frames are 40x40, so the floor (Dock) is y 710.
final class PetWindowTests: FakeDesktopTestCase {
    private let floor = 710.0

    /// Animation 1 moves; 2 is what its ends lead to.
    private func walker(x: Int = 0, y: Int = 0, steps: Int = 100, _ change: (inout PetAnimation) -> Void = { _ in }) -> PetDefinition {
        var a = animation(1, x: x, y: y, steps: steps)
        change(&a)
        return pet(a, animation(2, name: "two"), animation(3, name: "three"))
    }

    private func standing(_ w: PetWindow, on id: CGWindowID = 5) throws {
        let d = try XCTUnwrap(DesktopGeometry.otherWindows().first { $0.id == id })
        w.currentWindow = d
        w.currentWindowFrame = d.frame
    }

    private let shelf = CGRect(x: 300, y: 400, width: 300, height: 200)

    private func mouseEvent(_ type: NSEvent.EventType, at time: TimeInterval) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: time, windowNumber: 0,
                                         context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    // MARK: - Setup and spawning

    func testWindowProperties() throws {
        let w = try make(walker(), scale: 2)
        XCTAssertFalse(w.canBecomeKey || w.canBecomeMain || w.isOpaque || w.hasShadow || w.isChild)
        XCTAssertEqual(w.level, .floating)
        XCTAssertEqual([w.petWidth, w.petHeight], [80, 80])
        XCTAssertEqual(try make(walker(), scale: 0).scale, 1)
    }

    func testContext() throws {
        let w = try make(walker(), scale: 2)
        w.parentX = 3; w.parentY = 4; w.parentFlipped = true
        let c = w.context()
        XCTAssertEqual([c.screenW, c.screenH, c.areaW, c.areaH, c.imageW, c.imageH, c.imageX, c.imageY, c.scale],
                       [1000, 800, 1000, 750, 80, 80, 3, 4, 2])
        XCTAssertTrue(c.parentFlipped && (0..<100).contains(c.random) && (10..<90).contains(c.randS))
    }

    func testPlayUsesTheSpawn() throws {
        let p = walker()
        p.spawns = [PetSpawn(id: 1, probability: 100, x: value("screenW-100"), y: value("50"), next: 2),
                    PetSpawn(id: 2, probability: 0, x: value("7"), y: value("8"), next: 3)]
        let w = try make(p)
        w.play(forceSpawn: 0)
        XCTAssertEqual([w.positionX, w.positionY], [900, 50])
        XCTAssertEqual(w.current.id, 2)
        XCTAssertNotNil(w.timer)
        XCTAssertTrue(w.isVisible)
        w.play(forceSpawn: 1)
        XCTAssertEqual([w.positionX, w.positionY], [7, 8])
        w.play(forceSpawn: 99)
        XCTAssertEqual(w.current.id, 2)
        w.isMovingLeft = false
        w.play(forceSpawn: 0)
        XCTAssertEqual(w.positionX, 1000 - 900 - 40)
    }

    func testPlayOnAllDisplays() throws {
        screens = [Self.main, Self.second]
        let m = AppTests.manager()
        m.multiscreen = true
        let w = try make(walker(), manager: m)
        XCTAssertEqual(Set((0..<60).map { _ -> Int in w.play(); return w.displayIndex }), [0, 1])
    }

    func testChildren() throws {
        let p = walker()
        p.children[2] = [PetChild(animationID: 2, x: value("imageX+10"), y: value("imageY-5"), next: 3)]
        let w = try make(p, x: 200, y: 300)
        w.isMovingLeft = false
        w.setNewAnimation(2)
        let c = try XCTUnwrap(w.childPets.first)
        XCTAssertTrue(c.isChild && c.parentFlipped && !c.isMovingLeft)
        XCTAssertEqual([c.childDepth, c.current.id], [1, 3])
        XCTAssertEqual([c.positionX, c.positionY], [210, 295])
        XCTAssertEqual(c.alphaValue, 1)
        c.petMouseDown(try mouseEvent(.leftMouseDown, at: 1))
        XCTAssertFalse(c.isDragging, "children cannot be dragged")
        // A child whose animation leads nowhere goes away.
        c.animationStep = 100
        c.nextStep()
        XCTAssertTrue(c.closed)
        XCTAssertTrue(w.childPets.isEmpty)
    }

    func testChildrenAreLimitedInDepth() throws {
        let p = walker()
        p.children[1] = [PetChild(animationID: 1, next: 1)]
        let w = try make(p)
        var depth = 0
        var c = w.childPets.first
        while let x = c { depth = x.childDepth; c = x.childPets.first }
        XCTAssertEqual(depth, 5)
    }

    // MARK: - Kill, sync, close, resize

    func testKill() throws {
        let p = walker()
        let a = try make(p)
        a.kill()
        XCTAssertTrue(a.closed)
        a.setNewAnimation(2)
        XCTAssertNotEqual(a.current.id, 2)
        a.recoverDisplayLayout()
        a.tick()
        a.motionTick()
        XCTAssertNil(a.timer)
        XCTAssertNil(a.motionTimer)

        p.animationKill = 3
        p.animations[3]?.sequence.totalSteps = 1
        p.children[1] = [PetChild(animationID: 1, next: 2)]
        let b = try make(p)
        XCTAssertEqual(b.childPets.count, 1)
        b.kill()
        XCTAssertTrue(b.childPets.isEmpty)
        XCTAssertEqual(b.current.id, 3)
        b.setNewAnimation(1)
        XCTAssertEqual(b.current.id, 3, "nothing interrupts the kill animation")
        var steps = 0
        while !b.closed, steps < 50 { b.tick(); steps += 1 }
        XCTAssertTrue(b.closed)
        XCTAssertGreaterThan(steps, 5, "it fades out")
    }

    func testSync() throws {
        let p = walker()
        let w = try make(p)
        w.sync()
        XCTAssertEqual(w.current.id, 1)
        p.animationSync = 2
        w.sync()
        XCTAssertEqual(w.current.id, 2)
    }

    func testSetScale() throws {
        let w = try make(walker())
        w.setScale(3)
        XCTAssertEqual(w.frame.size, NSSize(width: 120, height: 120))
        XCTAssertEqual(w.spriteLayer.bounds.width, 120)
        w.setScale(0)
        XCTAssertEqual(w.scale, 1)
    }

    func testRecoverDisplayLayout() throws {
        screens = [Self.main, Self.second]
        let w = try make(walker(), x: 1500, y: 300)
        w.recoverDisplayLayout()
        XCTAssertEqual(w.displayIndex, 1)
        XCTAssertEqual(w.positionX, 1500)
        screens = [Self.main]
        w.isLeaving = true
        w.recoverDisplayLayout()
        XCTAssertEqual([w.positionX, w.positionY], [960, 300])
        XCTAssertFalse(w.isLeaving)
        w.positionX = 5000
        w.isDragging = true
        w.recoverDisplayLayout()
        XCTAssertEqual(w.positionX, 5000)
    }

    // MARK: - Steps

    func testTick() throws {
        let w = try make(walker(x: -2))
        w.animationStep = -1
        w.tick()
        XCTAssertEqual(w.animationStep, 1)
        XCTAssertEqual(w.positionX, 398)
        XCTAssertNotNil(w.timer)
    }

    func testTimersFire() throws {
        let w = try make(walker(x: -2) { $0.start.interval = PetValue("1", ExpressionContext()); $0.end.interval = $0.start.interval })
        w.scheduleTimer(ms: 0)
        let deadline = Date().addingTimeInterval(5)
        while w.positionX > 390 || w.frame.minX > 398, Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        XCTAssertLessThanOrEqual(w.positionX, 390)
        XCTAssertLessThanOrEqual(w.frame.minX, 398)
    }

    func testFramesRepeat() throws {
        let p = walker { $0.sequence.frames = [0, 1, 0]; $0.sequence.repeatFrom = 1 }
        let w = try make(p)
        func shown(_ step: Int) -> Int? {
            w.animationStep = step
            w.nextStep()
            return w.sprites.frames.firstIndex { $0 === (w.spriteLayer.contents as! CGImage) }
        }
        // The original's formula does not resume exactly at repeatFrom (index 1); existing pets rely on it.
        XCTAssertEqual((0...6).map(shown), [0, 1, 0, 0, 1, 0, 1])
        w.current.sequence.frames = []
        w.positionX = 1
        w.nextStep()
        w.showFrame(index: 0)
        XCTAssertEqual(w.positionX, 1)
    }

    func testInterpolation() throws {
        let p = walker(x: -10, steps: 11) {
            $0.end.x = PetValue("-20", ExpressionContext())
            $0.start.interval = PetValue("100", ExpressionContext()); $0.end.interval = PetValue("210", ExpressionContext())
            $0.start.opacity = 1; $0.end.opacity = 0
            $0.end.offsetY = 22
        }
        let w = try make(p)
        w.animationStep = 5
        w.nextStep()
        XCTAssertEqual(w.positionX, 385)
        XCTAssertEqual(w.intervalMs, 150)
        XCTAssertEqual(w.offsetY, 10)
        XCTAssertEqual(Double(w.alphaValue), 1 - 5.0 / 11, accuracy: 0.01)
        XCTAssertTrue(w.motion.initialized)
    }

    func testFlippedPetsWalkTheOtherWay() throws {
        let w = try make(walker(x: -5))
        w.flipImages()
        XCTAssertEqual(w.spriteLayer.transform.m11, -1)
        w.nextStep()
        XCTAssertEqual(w.positionX, 405)
    }

    // MARK: - Screen borders

    func testScreenBorders() throws {
        // x, y, where it starts, the border, where it ends up
        let cases: [(Int, Int, Double, Double, PetOnly, Double, Double)] = [
            (-10, 0, 5, 300, .vertical, 0, 300), (10, 0, 955, 300, .vertical, 960, 300),
            (0, -10, 400, 30, .horizontal, 400, 24), (0, 10, 400, 705, .taskbar, 400, 710)]
        for (x, y, px, py, only, ex, ey) in cases {
            let bounce = try make(walker(x: x, y: y) { $0.endBorder = [self.next(2, only)] }, x: px, y: py)
            bounce.nextStep()
            XCTAssertEqual(bounce.current.id, 2)
            XCTAssertEqual([bounce.positionX, bounce.positionY], [ex, ey])
            XCTAssertEqual(bounce.intervalMs, 1)
            XCTAssertFalse(bounce.isLeaving)
            let leave = try make(walker(x: x, y: y), x: px, y: py)
            leave.nextStep()
            XCTAssertEqual(leave.current.id, 1)
            XCTAssertEqual(leave.isLeaving, only != .taskbar)
            XCTAssertEqual([leave.positionX, leave.positionY], [px + Double(x), py + Double(y)])
        }
    }

    func testFullscreenLowersThePet() throws {
        let w = try make(walker(x: -1))
        windows = [window(1, CGRect(x: 0, y: 0, width: 1000, height: 800))]
        w.nextStep()
        XCTAssertEqual(w.level, .normal)
        w.nextStep()
        XCTAssertEqual(w.level, .normal)
        windows = []
        w.nextStep()
        XCTAssertEqual(w.level, .floating)
    }

    // MARK: - Windows

    func testLandingOnAWindow() throws {
        windows = [window(5, shelf)]
        let w = try make(walker(y: 10) { $0.endBorder = [self.next(2, .window)] }, x: 400, y: 355)
        w.nextStep()
        XCTAssertEqual(w.currentWindow?.id, 5)
        XCTAssertEqual(w.positionY, 360)
        XCTAssertEqual(w.current.id, 2)
        // An animation that moves vertically does not stay on the window.
        let p = walker(y: 10) { $0.endBorder = [self.next(2, .window)] }
        p.animations[2] = animation(2, y: 3)
        let v = try make(p, x: 400, y: 355)
        v.nextStep()
        XCTAssertNil(v.currentWindow)
    }

    func testMissingAWindow() throws {
        windows = [window(5, shelf)]
        for (x, y) in [(100.0, 355.0), (400, 300), (400, 380)] {
            let w = try make(walker(y: 10) { $0.endBorder = [self.next(2, .window)] }, x: x, y: y)
            w.nextStep()
            XCTAssertEqual(w.current.id, 1)
        }
        windows = [window(6, CGRect(x: 380, y: 300, width: 200, height: 200)), window(5, shelf)]    // top edge is covered
        let covered = try make(walker(y: 10), x: 400, y: 355)
        XCTAssertEqual(covered.fallDetect(10), -1)
    }

    /// The working area starts at y 24, so a 40 pt pet fits on windows from y 64 on.
    func testLandingNearTheTopOfTheScreen() throws {
        for (top, scale, lands) in [(24.0, 1, false), (63, 1, false), (64, 1, true), (80, 1, true), (103, 2, false), (104, 2, true)] {
            windows = [window(5, CGRect(x: 300, y: top, width: 300, height: 200))]
            let w = try make(walker(), x: 400, y: top - Double(40 * scale) - 1, scale: scale)
            XCTAssertEqual(w.fallDetect(10), lands ? Int(top) : -1, "\(top) at \(scale)x")
            XCTAssertEqual(w.currentWindow != nil, lands)
        }
    }

    /// A real layout where pets used to fall past the window: menu bar 31 pt high, window at y 88, second display.
    func testLandsOnAWindowJustBelowTheMenuBar() throws {
        screens = [Self.main, DesktopGeometry.Screen(frame: NSRect(x: -1920, y: -280, width: 1920, height: 1080),
                                                     visibleFrame: NSRect(x: -1920, y: -280, width: 1920, height: 1049))]
        windows = [window(5, CGRect(x: -1825, y: 88, width: 1627, height: 900))]
        let w = try make(walker(y: 10) { $0.endBorder = [self.next(2, .window)] }, x: -1000, y: 0)
        w.displayIndex = 1
        for _ in 0..<20 where w.currentWindow == nil { w.nextStep() }
        XCTAssertEqual(w.currentWindow?.id, 5)
        XCTAssertEqual(w.positionY, 48)
        XCTAssertEqual(w.current.id, 2)
    }

    /// A pet on a window just below the menu bar that jumps into the top of the screen lets go of the window and falls
    /// back onto it, instead of walking on with its feet in the air.
    func testJumpingIntoTheTopLeavesTheWindow() throws {
        let top = CGRect(x: 300, y: 70, width: 300, height: 200)
        windows = [window(5, top)]
        var jump = animation(1, y: -15)
        jump.endBorder = [next(2, .horizontal)]
        var stand = animation(2, name: "stand")
        stand.hasGravity = true
        stand.endGravity = [next(3)]
        var fall = animation(3, name: "fall", y: 10)
        fall.endBorder = [next(2, .window)]
        let w = try make(pet(jump, stand, fall), x: 400, y: 30)
        try standing(w)
        w.nextStep()
        XCTAssertEqual(w.positionY, 24)
        XCTAssertEqual(w.current.id, 3)     // the border animation has gravity, so it falls at once
        XCTAssertNil(w.currentWindow)
        for _ in 0..<5 where w.currentWindow == nil { w.nextStep() }
        XCTAssertEqual(w.currentWindow?.id, 5)
        XCTAssertEqual(w.positionY, 30)
        XCTAssertEqual(w.current.id, 2)
    }

    func testWindowBorders() throws {
        windows = [window(5, shelf)]
        for (x, start, end) in [(-10, 305.0, 300.0), (10, 555, 560)] {
            let turn = try make(walker(x: x) { $0.endBorder = [self.next(2, .window)] }, x: start, y: 360)
            try standing(turn)
            turn.nextStep()
            XCTAssertEqual(turn.current.id, 2)
            XCTAssertEqual(turn.positionX, end)
            let off = try make(walker(x: x), x: start, y: 360)
            try standing(off)
            off.nextStep()
            XCTAssertNil(off.currentWindow)
            let gone = try make(walker(x: x), x: 400, y: 360)
            try standing(gone)
            gone.currentWindow = DesktopGeometry.DesktopWindow(id: 99, ownerPID: 1, ownerName: "", title: "", frame: shelf)
            gone.nextStep()
            XCTAssertNil(gone.currentWindow)
            let inside = try make(walker(x: x), x: 400, y: 360)
            try standing(inside)
            inside.nextStep()
            XCTAssertEqual(inside.currentWindow?.id, 5)
        }
    }

    private func gravity(_ change: (inout PetAnimation) -> Void = { _ in }) -> PetDefinition {
        walker { $0.hasGravity = true; $0.endGravity = [self.next(2)]; change(&$0) }
    }

    func testGravityInTheAir() throws {
        let w = try make(gravity(), y: 300)
        w.nextStep()
        XCTAssertEqual(w.current.id, 2)
        let close = try make(gravity(), y: floor - 2)
        close.nextStep()
        XCTAssertEqual(close.positionY, floor)
        XCTAssertEqual(close.current.id, 1)
        let onFloor = try make(gravity(), y: floor)
        onFloor.nextStep()
        XCTAssertEqual(onFloor.current.id, 1)
    }

    func testGravityOnAWindow() throws {
        windows = [window(5, shelf)]
        let still = try make(gravity(), y: 360)
        try standing(still)
        still.nextStep()
        XCTAssertEqual(still.current.id, 1)

        let covered = try make(gravity(), y: 360)
        try standing(covered)
        windows = [window(6, CGRect(x: 350, y: 300, width: 200, height: 200)), window(5, shelf)]
        covered.nextStep()
        XCTAssertNil(covered.currentWindow)
        XCTAssertEqual(covered.current.id, 2)

        windows = [window(5, shelf)]
        let moved = try make(gravity(), y: 360)
        try standing(moved)
        windows = [window(5, shelf.offsetBy(dx: 20, dy: 30))]
        moved.nextStep()
        XCTAssertEqual([moved.positionX, moved.positionY], [420, 390])
        XCTAssertEqual(moved.currentWindow?.frame, shelf.offsetBy(dx: 20, dy: 30))

        let gone = try make(gravity(), y: 360)
        try standing(gone)
        windows = []
        gone.nextStep()
        XCTAssertNil(gone.currentWindow)
        XCTAssertEqual(gone.current.id, 2)
    }

    func testFollowingAResizedWindow() throws {
        windows = [window(5, shelf)]
        let w = try make(walker(), x: 400, y: 360)
        try standing(w)
        w.followWindow(newFrame: CGRect(x: 300, y: 400, width: 600, height: 200))
        XCTAssertEqual(w.positionX, 500)
        w.currentWindow = nil
        w.currentWindowFrame = .zero
        w.followWindow(newFrame: CGRect(x: 10, y: 0, width: 5, height: 5))
        XCTAssertNil(w.currentWindow)
        XCTAssertEqual(w.positionX, 510)
    }

    func testMotionTimerFollowsTheWindow() throws {
        windows = [window(5, shelf)]
        let w = try make(walker(), x: 400, y: 360)
        try standing(w)
        w.startMotionTimer()
        let timer = w.motionTimer
        w.startMotionTimer()
        XCTAssertTrue(w.motionTimer === timer)
        windows = [window(5, shelf.offsetBy(dx: 15, dy: 0))]
        w.motionTick()
        XCTAssertEqual(w.positionX, 415)
        XCTAssertEqual(w.frame.minX, 415)
        XCTAssertNotNil(w.motionTimer)
        windows = []
        w.lastFollowCheck = -10_000
        w.motionTick()
        XCTAssertEqual(w.positionX, 415)
        w.currentWindow = nil
        w.motionTick()
        XCTAssertNil(w.motionTimer, "stops when there is nothing to do")
        w.isDragging = true
        w.startMotionTimer()
        w.motionTick()
        XCTAssertNotNil(w.motionTimer)
    }

    // MARK: - End of a sequence

    func testSequenceEnd() throws {
        func end(x: Double = 400, y: Double, steps: Int = 1, _ change: @escaping (inout PetAnimation) -> Void) throws -> PetWindow {
            let p = walker(steps: steps, change)
            p.spawns = [PetSpawn(id: 1, probability: 100, x: value("11"), y: value("12"), next: 3)]
            let w = try make(p, x: x, y: y)
            return w
        }
        let nexts = [next(2, .taskbar)]
        let onFloor = try end(y: floor) { $0.endAnimation = nexts }
        onFloor.nextStep()
        XCTAssertEqual(onFloor.current.id, 2)

        let nowhere = try end(y: floor) { _ in }
        nowhere.nextStep()
        XCTAssertEqual(nowhere.current.id, 3, "respawns")
        XCTAssertEqual([nowhere.positionX, nowhere.positionY], [11, 12])

        for (x, y) in [(-50.0, 300.0), (1001, 300), (400, -50), (400, 801)] {
            let off = try end(x: x, y: y) { $0.endAnimation = [self.next(2)] }
            off.nextStep()
            XCTAssertEqual(off.current.id, 3, "respawns from off screen")
        }

        windows = [window(5, shelf)]
        let onWindow = try end(y: 360) { $0.endAnimation = [self.next(2, .window)]; $0.sequence.action = "flip" }
        try standing(onWindow)
        onWindow.nextStep()
        XCTAssertEqual(onWindow.current.id, 2)
        XCTAssertFalse(onWindow.isMovingLeft)
    }

    func testNegativeAnimationRespawns() throws {
        let p = walker()
        p.spawns = [PetSpawn(id: 1, probability: 100, x: value("11"), y: value("12"), next: 3)]
        let w = try make(p)
        w.setNewAnimation(-1)
        XCTAssertEqual(w.positionX, 11)
        XCTAssertEqual(w.current.id, 3)
    }

    // MARK: - Dragging and tossing

    private func tossable() -> PetDefinition {
        let p = walker()
        p.animations[10] = animation(10, name: "drag"); p.animationDrag = 10
        p.animations[11] = animation(11, name: "fall"); p.animationFall = 11
        p.animations[12] = animation(12, name: "toss"); p.animationToss = 12
        p.animations[13] = animation(13, name: "fall soft"); p.animationFallSoft = 13
        p.animations[14] = animation(14, name: "fall hard"); p.animationFallHard = 14
        return p
    }

    func testDragAndDrop() throws {
        screens = [Self.main, Self.second]
        let w = try make(tossable(), x: 90, y: 80)
        w.offsetY = 10
        w.petMouseDragged(try mouseEvent(.leftMouseDragged, at: 1))     // without a press: ignored
        w.petMouseUp(try mouseEvent(.leftMouseUp, at: 1))
        XCTAssertEqual(w.positionX, 90)
        let view = w.petView
        view.mouseDown(with: try mouseEvent(.leftMouseDown, at: 1))
        XCTAssertTrue(w.isDragging)
        XCTAssertEqual(w.current.id, 10)
        XCTAssertEqual(w.positionY, 90)
        w.nextStep()
        XCTAssertEqual(w.positionX, 90, "only the mouse moves it")
        mouse = CGPoint(x: 1310, y: 300)
        view.mouseDragged(with: try mouseEvent(.leftMouseDragged, at: 1.2))
        XCTAssertEqual([w.positionX, w.positionY], [1300, 290])
        view.mouseUp(with: try mouseEvent(.leftMouseUp, at: 2))         // held still before the release
        XCTAssertFalse(w.isDragging || w.isTossing)
        XCTAssertEqual(w.current.id, 11)
        XCTAssertEqual(w.displayIndex, 1)
        XCTAssertTrue(view.acceptsFirstMouse(for: nil))
        XCTAssertFalse(view.mouseDownCanMoveWindow)
    }

    func testFlickTosses() throws {
        for tossAnimation in [12, -1] {
            mouse = CGPoint(x: 100, y: 100)
            let p = tossable()
            p.animationToss = tossAnimation
            let w = try make(p, x: 90, y: 90)
            w.petMouseDown(try mouseEvent(.leftMouseDown, at: 1))
            mouse = CGPoint(x: 200, y: 100)
            w.petMouseDragged(try mouseEvent(.leftMouseDragged, at: 1.05))
            mouse = CGPoint(x: 300, y: 100)
            w.petMouseUp(try mouseEvent(.leftMouseUp, at: 1.1))
            XCTAssertTrue(w.isTossing)
            XCTAssertEqual(w.current.id, tossAnimation == 12 ? 12 : 10)
            XCTAssertGreaterThan(w.tossForce.dx, 5)
            XCTAssertNotNil(w.motionTimer)
            let x = w.positionX
            w.nextStep()
            XCTAssertEqual(w.positionX, x, "toss physics are not on the step timer")
            w.tossUpdatedAt = PetWindow.now() - 30
            w.motionTick()
            XCTAssertGreaterThan(w.positionX, x)
        }
    }

    private func tossed(x: Double, y: Double, dx: Double, dy: Double) throws -> PetWindow {
        let w = try make(tossable(), x: x, y: y)
        w.isTossing = true
        w.tossForce = CGVector(dx: dx, dy: dy)
        w.tossVertVel = dy
        w.tossUpdatedAt = 1000
        return w
    }

    func testTossPhysics() throws {
        let w = try tossed(x: 400, y: 300, dx: 20, dy: -10)
        w.advanceToss(1000)
        XCTAssertEqual(w.positionX, 400, "no time has passed")
        w.advanceToss(1030)
        XCTAssertEqual(w.positionX, 420)
        XCTAssertEqual(w.positionY, 300 - 10 + 0.75)
        XCTAssertEqual(w.tossVertVel, -8.5)
        w.advanceToss(9000)
        XCTAssertEqual(w.positionX, 420 + 20 * 50 / 30, accuracy: 0.001, "a pause is capped")
    }

    func testTossBouncesOffTheSides() throws {
        for (x, dx, edge) in [(955.0, 20.0, 960.0), (5, -20, 0)] {
            let w = try tossed(x: x, y: 300, dx: dx, dy: 0)
            w.advanceToss(1030)
            XCTAssertEqual(w.tossForce.dx, -0.3 * dx, accuracy: 0.001)
            XCTAssertEqual(w.positionX, edge - (x + dx - edge) * 0.3, accuracy: 0.001)
        }
    }

    func testTossLands() throws {
        for (dx, dy, id) in [(20.0, 10.0, 13), (-20, 60, 14)] {
            let w = try tossed(x: 400, y: 705, dx: dx, dy: dy)
            w.advanceToss(1030)
            XCTAssertFalse(w.isTossing)
            XCTAssertEqual(w.positionY, floor)
            XCTAssertEqual(w.current.id, id)
            XCTAssertEqual(w.isMovingLeft, dx < 0)
        }
    }

    func testTossLandsOnAWindow() throws {
        windows = [window(5, shelf)]
        let w = try tossed(x: 400, y: 350, dx: 0, dy: 20)
        w.advanceToss(1030)
        XCTAssertFalse(w.isTossing)
        XCTAssertEqual(w.positionY, 360)
        XCTAssertEqual(w.currentWindow?.id, 5)
    }

    func testDragVelocity() {
        var v = DragVelocity()
        XCTAssertEqual(v.tossForce(at: 0), .zero)
        v.reset(x: 0, y: 0, at: 1)
        XCTAssertEqual(v.tossForce(at: 1), .zero)
        v.add(x: 50, y: 50, at: 1)                                      // same time: ignored
        v.add(x: 50, y: -25, at: 1.05)
        XCTAssertEqual(v.tossForce(at: 1.05).dx, 10, accuracy: 0.001)
        XCTAssertEqual(v.tossForce(at: 1.05).dy, -5, accuracy: 0.001)
        XCTAssertEqual(v.tossForce(at: 1.2), .zero, "the mouse had stopped")
        v.add(x: 50, y: -25, at: 1.3)
        v.add(x: 60, y: -25, at: 1.35)                                  // samples before 1.3 no longer matter
        v.add(x: 70, y: -25, at: 1.4)
        XCTAssertEqual(v.tossForce(at: 1.4).dx, 2, accuracy: 0.001)
        v.reset(x: 0, y: 0, at: 2)
        v.add(x: 9, y: 9, at: 2.004)
        XCTAssertEqual(v.tossForce(at: 2.004), .zero, "too short to measure")
    }

    func testMotionTrack() {
        var m = MotionTrack()
        XCTAssertFalse(m.isMoving(0))
        m.move(to: CGPoint(x: 1, y: 2), now: 0, milliseconds: 100)
        XCTAssertTrue(m.initialized)
        XCTAssertEqual(m.sample(0), CGPoint(x: 1, y: 2))
        m.move(to: CGPoint(x: 11, y: 22), now: 100, milliseconds: 100)
        XCTAssertEqual(m.sample(150), CGPoint(x: 6, y: 12))
        XCTAssertEqual(m.sample(50), CGPoint(x: 1, y: 2))
        XCTAssertEqual(m.sample(900), CGPoint(x: 11, y: 22))
        XCTAssertTrue(m.isMoving(150))
        XCTAssertFalse(m.isMoving(200))
        m.follow(oldLeft: 0, newLeft: 100, ratio: 2, dy: 5)
        XCTAssertEqual(m.sample(900), CGPoint(x: 122, y: 27))
        XCTAssertEqual(m.sample(100), CGPoint(x: 102, y: 7))
    }

    func testQueueMotionStartsFromTheWindow() throws {
        let w = try make(walker(), x: 400, y: 300)
        w.motion = MotionTrack()
        w.positionX = 500
        w.queueMotion(60_000)
        XCTAssertEqual(w.motion.sample(0).x, 400)
        XCTAssertNotNil(w.motionTimer)
    }

    // MARK: - Context menu

    func testContextMenu() throws {
        let p = walker {
            $0.endAnimation = [self.next(2)]
            $0.endBorder = [self.next(3)]
        }
        p.spawns = [PetSpawn(id: 4, probability: 100, x: value("11"), y: value("12"), next: 3)]
        let w = try make(p)
        let menu = w.contextMenu()
        XCTAssertEqual(menu.items.first?.title, "Pet – a (#1)")
        let debug = try XCTUnwrap(menu.items.last?.submenu)
        XCTAssertEqual(debug.items.map(\.title), ["Next", "Border", "Gravity", "Spawns"])
        XCTAssertEqual(debug.items[0].submenu?.items.map(\.title), ["#2 two  (p=100)"])
        XCTAssertEqual(debug.items[2].isEnabled, false)
        func click(_ item: NSMenuItem?) throws {
            let item = try XCTUnwrap(item)
            _ = (item.target as? NSObject)?.perform(try XCTUnwrap(item.action), with: item)
        }
        try click(debug.items[0].submenu?.items.first)
        XCTAssertEqual(w.current.id, 2)
        try click(debug.items[3].submenu?.items.first)
        XCTAssertEqual([w.positionX, w.positionY], [11, 12])
        try click(menu.items.first { $0.title == "Remove this pet" })
        XCTAssertTrue(w.closed)
    }
}
