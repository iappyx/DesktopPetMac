import XCTest
@testable import DesktopPet

final class LocalPetAccessTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!
    private var dir: URL!

    override func setUpWithError() throws {
        suite = "DesktopPetTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }

    private func file(_ name: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return url
    }

    func testBookmarkReopensTheFile() throws {
        let access = LocalPetAccess(defaults: defaults)
        access.remember(try file("a.xml"))
        XCTAssertNotNil(defaults.data(forKey: LocalPetAccess.key))
        // The path is wrong on purpose: only the bookmark can find the file.
        XCTAssertEqual(try access.withFile("/nonexistent.xml") { try Data(contentsOf: $0) }, Data("a.xml".utf8))
    }

    func testFallsBackToThePath() throws {
        let access = LocalPetAccess(defaults: defaults)
        let path = try file("b.xml").path
        XCTAssertEqual(try access.withFile(path) { try Data(contentsOf: $0) }, Data("b.xml".utf8))
        defaults.set(Data("garbage".utf8), forKey: LocalPetAccess.key)
        XCTAssertEqual(try access.withFile(path) { try Data(contentsOf: $0) }, Data("b.xml".utf8))
        defaults.set("not data", forKey: LocalPetAccess.key)
        XCTAssertEqual(access.withFile(path) { $0.path }, path)
    }

    func testFailedRememberDropsTheOldBookmark() throws {
        let access = LocalPetAccess(defaults: defaults)
        access.remember(try file("c.xml"))
        access.remember(dir.appendingPathComponent("missing.xml"))
        XCTAssertNil(defaults.data(forKey: LocalPetAccess.key))
    }

    func testForget() throws {
        let access = LocalPetAccess(defaults: defaults)
        access.remember(try file("d.xml"))
        access.forget()
        XCTAssertNil(defaults.data(forKey: LocalPetAccess.key))
    }

    /// The sandbox must stay on and stay narrow: the app needs nothing beyond these.
    func testEntitlements() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/DesktopPet.entitlements"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Bool]
        XCTAssertEqual(plist, ["app-sandbox": true, "network.client": true, "files.user-selected.read-only": true,
                               "files.bookmarks.app-scope": true]
            .reduce(into: [:]) { $0["com.apple.security." + $1.key] = $1.value })
    }
}
