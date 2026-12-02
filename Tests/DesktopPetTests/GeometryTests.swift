import AppKit
import XCTest
@testable import DesktopPet

final class GeometryTests: FakeDesktopTestCase {
    private typealias G = DesktopGeometry

    func testCoordinatesAreFlipped() {
        let r = NSRect(x: 10, y: 20, width: 30, height: 40)
        XCTAssertEqual(G.topLeft(r), CGRect(x: 10, y: 740, width: 30, height: 40))
        XCTAssertEqual(G.appKit(G.topLeft(r)), r)
        XCTAssertEqual(G.mouseLocation, CGPoint(x: 100, y: 100))
    }

    func testScreens() {
        screens = [Self.main, Self.second]
        XCTAssertEqual(G.bounds(ofScreen: 0), CGRect(x: 0, y: 0, width: 1000, height: 800))
        XCTAssertEqual(G.workingArea(ofScreen: 0), CGRect(x: 0, y: 24, width: 1000, height: 726))
        XCTAssertEqual(G.bounds(ofScreen: 1).minX, 1000)
        XCTAssertEqual(G.bounds(ofScreen: 9).minX, 1000)
        XCTAssertEqual(G.workingArea(ofScreen: -1).minX, 0)
        XCTAssertEqual(G.screenIndex(containing: CGPoint(x: 1500, y: 10)), 1)
        XCTAssertNil(G.screenIndex(containing: CGPoint(x: 1500, y: 900)))
    }

    func testNoScreens() {
        screens = []
        XCTAssertEqual(G.primaryHeight, 0)
        XCTAssertEqual(G.bounds(ofScreen: 0), CGRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertEqual(G.workingArea(ofScreen: 0), CGRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertEqual(G.nearestScreenIndex(to: .zero), 0)
    }

    func testNearestScreen() {
        screens = [Self.main, Self.second]
        XCTAssertEqual(G.nearestScreenIndex(to: CGRect(x: 990, y: 0, width: 40, height: 40)), 1)
        XCTAssertEqual(G.nearestScreenIndex(to: CGRect(x: 970, y: 0, width: 40, height: 40)), 0)
        XCTAssertEqual(G.nearestScreenIndex(to: CGRect(x: 5000, y: 0, width: 40, height: 40)), 1)
        XCTAssertEqual(G.nearestScreenIndex(to: CGRect(x: -900, y: 0, width: 40, height: 40)), 0)
        // On a wide display, but closer to the center of the other one.
        let wide = NSRect(x: 1000, y: 0, width: 5000, height: 800)
        screens = [Self.main, G.Screen(frame: wide, visibleFrame: wide)]
        XCTAssertEqual(G.nearestScreenIndex(to: CGRect(x: 1100, y: 0, width: 40, height: 40)), 1)
    }

    func testDockFallsBackToTheFullWidth() {
        XCTAssertEqual(G.bottomDockFrame(onScreen: 0), CGRect(x: 0, y: 750, width: 1000, height: 50))
        XCTAssertEqual(G.floorY(onScreen: 0, petMinX: 0, petMaxX: 40), 750)
    }

    func testDockIsNarrowedToItsWindow() {
        windows = [window(1, CGRect(x: 0, y: 750, width: 1000, height: 50), owner: "Dock"),    // as wide as the screen
                   window(2, CGRect(x: 300, y: 755, width: 200, height: 45), owner: "Dock"),
                   window(3, CGRect(x: 250, y: 755, width: 500, height: 45), owner: "Dock"),
                   window(4, CGRect(x: 100, y: 755, width: 800, height: 45), owner: "Other"),
                   [kCGWindowOwnerName as String: "Dock"]]
        XCTAssertEqual(G.bottomDockFrame(onScreen: 0), CGRect(x: 250, y: 750, width: 500, height: 50))
        XCTAssertEqual(G.floorY(onScreen: 0, petMinX: 400, petMaxX: 440), 750)
        XCTAssertEqual(G.floorY(onScreen: 0, petMinX: 0, petMaxX: 40), 800)
        XCTAssertEqual(G.floorY(onScreen: 0, petMinX: 900, petMaxX: 940), 800)
    }

    func testDockIsCachedUntilReset() {
        XCTAssertNotNil(G.bottomDockFrame(onScreen: 0))
        G.screenProvider = { [Self.second] }
        XCTAssertNotNil(G.bottomDockFrame(onScreen: 0))
        G.resetCaches()
        XCTAssertNil(G.bottomDockFrame(onScreen: 0))
    }

    func testHiddenDock() {
        screens = [Self.second]
        XCTAssertNil(G.bottomDockFrame(onScreen: 0))
        XCTAssertEqual(G.floorY(onScreen: 0, petMinX: 1400, petMaxX: 1440), 800)
    }

    func testOtherWindowsAreFiltered() {
        let r = CGRect(x: 100, y: 100, width: 300, height: 200)
        windows = [window(1, r), window(2, r, layer: 25), window(3, r, alpha: 0), window(4, r, pid: getpid()),
                   window(5, CGRect(x: 0, y: 0, width: 99, height: 200)), window(6, CGRect(x: 0, y: 0, width: 300, height: 59)),
                   [kCGWindowLayer as String: 0], [kCGWindowLayer as String: 0, kCGWindowOwnerPID as String: pid_t(1)],
                   window(7, r, owner: "B")]
        XCTAssertEqual(G.otherWindows().map(\.id), [1, 7])
        XCTAssertEqual(G.otherWindows().last?.ownerName, "B")
        XCTAssertEqual(G.otherWindows().first?.frame, r)
    }

    func testOtherWindowsAreCachedAndMayBeUnavailable() {
        windows = [window(1, CGRect(x: 0, y: 100, width: 300, height: 200))]
        XCTAssertEqual(G.otherWindows().count, 1)
        G.windowProvider = { _, _ in nil }
        XCTAssertEqual(G.otherWindows().count, 1)
        G.resetCaches()
        XCTAssertEqual(G.otherWindows().count, 0)
        XCTAssertNil(G.frame(ofWindow: 1))
    }

    func testFrameOfWindow() {
        let r = CGRect(x: 1, y: 2, width: 300, height: 200)
        windows = [window(1, r), window(2, r, onScreen: false)]
        XCTAssertEqual(G.frame(ofWindow: 1), r)
        XCTAssertNil(G.frame(ofWindow: 2))
        XCTAssertNil(G.frame(ofWindow: 3))
        XCTAssertNil(G.frame(ofWindow: 0))
    }

    func testCoveredTopEdge() throws {
        windows = [window(1, CGRect(x: 100, y: 50, width: 200, height: 200)),
                   window(2, CGRect(x: 0, y: 100, width: 900, height: 300))]
        let back = try XCTUnwrap(G.otherWindows().last)
        XCTAssertTrue(G.isTopEdgeCovered(of: back, atX: 150, width: 40))
        XCTAssertFalse(G.isTopEdgeCovered(of: back, atX: 600, width: 40))
        XCTAssertFalse(G.isTopEdgeCovered(of: try XCTUnwrap(G.otherWindows().first), atX: 150, width: 40))
        windows = windows.reversed()        // now the other window is behind, and covers nothing
        XCTAssertFalse(G.isTopEdgeCovered(of: back, atX: 150, width: 40))
        windows = []
        XCTAssertFalse(G.isTopEdgeCovered(of: back, atX: 150, width: 40))
    }

    func testFullscreen() {
        XCTAssertFalse(G.hasFullscreenWindow(onScreen: 0))
        windows = [window(1, CGRect(x: 0, y: 0, width: 1000, height: 799))]
        XCTAssertFalse(G.hasFullscreenWindow(onScreen: 0))
        windows = [window(1, CGRect(x: 0, y: 0, width: 1000, height: 800))]
        XCTAssertTrue(G.hasFullscreenWindow(onScreen: 0))
        windows = [window(1, CGRect(x: 1000, y: 0, width: 1000, height: 800))]
        XCTAssertFalse(G.hasFullscreenWindow(onScreen: 0))
    }
}

/// The real desktop, which every other test replaces.
final class RealDesktopTests: XCTestCase {
    func testProviders() throws {
        XCTAssertEqual(DesktopGeometry.screens.map(\.frame), NSScreen.screens.map(\.frame))
        XCTAssertNotNil(DesktopGeometry.windowProvider([.optionAll], kCGNullWindowID))
        let p = DesktopGeometry.mouseProvider()
        XCTAssertTrue(p.x.isFinite && p.y.isFinite)
    }
}
