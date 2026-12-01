import AppKit
import XCTest
@testable import DesktopPet

/// The menu bar app, with its own settings and cache, canned downloads, and no dialogs.
final class AppTests: FakeDesktopTestCase {
    private static var suites: [String] = []
    private var root: URL!
    private var alerts: [NSAlert] = []
    private var answer = NSApplication.ModalResponse.alertFirstButtonReturn
    private var managers: [PetManager] = []

    /// Settings and cache of its own; nothing it requests leaves the process.
    static func manager(root: URL? = nil) -> PetManager {
        let name = "DesktopPetTests-" + UUID().uuidString
        suites.append(name)
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        let cache = root ?? FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let m = PetManager(defaults: UserDefaults(suiteName: name)!, catalog: PetCatalog(configuration: c, cacheRoot: cache))
        m.runAlert = { XCTFail("unexpected alert: \($0.messageText) \($0.informativeText)"); return .abort }
        m.runPanel = { _ in XCTFail("unexpected panel"); return nil }
        m.openURL = { XCTFail("unexpected URL \($0)") }
        m.terminate = { XCTFail("unexpected quit") }
        return m
    }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DesktopPetTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        StubProtocol.replies = ["pets.json": .init(body: index), "animations.xml": .init(body: xml()),
                                "icon.png": .init(body: Self.png(48, 24)), "README.md": .init(body: Data("# T\nA pet. More.".utf8))]
    }

    override func tearDown() {
        managers.forEach {
            $0.removeAllPets()
            if let item = $0.statusItem { NSStatusBar.system.removeStatusItem(item) }
        }
        managers = []
        Self.suites.forEach { UserDefaults.standard.removePersistentDomain(forName: $0) }
        Self.suites = []
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private let index = Data(#"{"pets":[{"folder":"esheep64","author":"x","lastupdate":"1"},{"folder":"a_pet","author":"y","lastupdate":"2"}]}"#.utf8)

    private func xml(title: String = "Test Pet", png: Data = FakeDesktopTestCase.png(80, 40), icon: Bool = false) -> Data {
        let ico = icon ? "<icon>\(Self.png(16, 16).base64EncodedString())</icon>" : ""
        return Data("""
        <animations xmlns="https://esheep.petrucci.ch/"><header><author>me</author><title>\(title)</title><petname>Tester</petname>\
        <version>3</version><info>Hi[br][link:there]</info>\(ico)</header>\
        <image><tilesx>2</tilesx><png>\(png.base64EncodedString())</png></image>\
        <animations><animation id="1"><name>walk</name></animation><animation id="2"><name>sync</name></animation></animations></animations>
        """.utf8)
    }

    private func make() -> PetManager {
        let m = Self.manager(root: root)
        m.runAlert = { [unowned self] in self.alerts.append($0); return self.answer }
        managers.append(m)
        return m
    }

    private func local(_ data: Data, _ name: String = "p.xml") throws -> URL {
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func wait(_ what: String, line: UInt = #line, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(20)
        while !done(), Date() < deadline { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), "timed out: \(what)", line: line)
    }

    private func refresh(_ m: PetManager) {
        var done = false
        m.refreshCatalog { done = true }
        func ready(_ f: String) -> Bool {
            m.catalog.icon(f) != nil && m.catalog.readme(f) != nil && m.catalog.displayName(f) == "Test Pet"
        }
        wait("refresh") { done && ready("a_pet") && ready("esheep64") }
        // The completions rebuild the menu after the last file arrives.
        for _ in 0..<5 { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    private func item(_ m: PetManager, _ path: String...) throws -> NSMenuItem {
        var menu = try XCTUnwrap(m.statusItem?.menu)
        for p in path.dropLast() { menu = try XCTUnwrap(menu.items.first { $0.title == p }?.submenu, p) }
        return try XCTUnwrap(menu.items.first { $0.title == path.last }, "\(path) in \(menu.items.map(\.title))")
    }

    private func click(_ i: NSMenuItem) throws {
        _ = (i.target as? NSObject)?.perform(try XCTUnwrap(i.action), with: i)
    }

    // MARK: - Settings

    func testSettings() {
        let m = make()
        XCTAssertEqual(m.scale, 1)
        XCTAssertFalse(m.multiscreen)
        XCTAssertTrue(m.soundEnabled)
        XCTAssertEqual(m.currentPetFolder, "esheep64")
        m.scale = 99
        XCTAssertEqual(m.scale, 4)
        m.scale = -3
        XCTAssertEqual(m.scale, 1)
        m.multiscreen = true
        XCTAssertTrue(m.multiscreen)
        m.soundEnabled = false
        XCTAssertFalse(m.soundEnabled || SoundPlayer.shared.enabled)
    }

    func testCatalogPetForgetsTheLocalFile() throws {
        let m = make()
        m.localAccess.remember(try local(xml()))
        m.currentPetFolder = "/some/file.xml"
        var used = ""
        m.localAccess.withFile("/fallback") { used = $0.lastPathComponent }
        XCTAssertEqual(used, "p.xml")
        m.currentPetFolder = "a_pet"
        m.localAccess.withFile("/fallback") { used = $0.lastPathComponent }
        XCTAssertEqual(used, "fallback")
    }

    // MARK: - Pets

    func testPets() throws {
        let m = make()
        XCTAssertNil(m.addPet())
        try m.loadPet(at: local(xml()))
        let a = try XCTUnwrap(m.addPet()), b = try XCTUnwrap(m.addPet())
        XCTAssertEqual(m.pets.count, 2)
        m.scale = 2
        XCTAssertEqual([a.scale, b.scale], [2, 2])
        m.syncAllPets()
        XCTAssertEqual(a.current.id, 2)
        a.closePet()
        XCTAssertEqual(m.pets.count, 1)
        m.killAllPets()
        XCTAssertTrue(m.pets.isEmpty && b.closed)
        m.addPet()
        m.removeAllPets()
        XCTAssertTrue(m.pets.isEmpty)
        let old = try XCTUnwrap(m.addPet())
        try m.loadPet(at: local(xml(title: "Other")))
        XCTAssertTrue(old.closed && m.pets.isEmpty, "loading a pet replaces the old ones")
    }

    func testFailedLoadKeepsThePets() throws {
        let m = make()
        try m.loadPet(at: local(xml()))
        m.addPet()
        XCTAssertThrowsError(try m.loadPet(at: local(xml(png: Data("no".utf8)), "bad.xml")))
        XCTAssertEqual(m.pets.count, 1)
        XCTAssertEqual(m.definition?.title, "Test Pet")
    }

    func testPresentError() {
        make().presentError(PetXMLError.invalid("thing"))
        XCTAssertEqual(alerts.map(\.messageText), ["Could not load pet"])
        XCTAssertTrue(alerts[0].informativeText.contains("invalid thing"))
    }

    func testScreenChangesMoveThePets() throws {
        let m = make()
        m.installStatusItem()
        try m.loadPet(at: local(xml()))
        let p = try XCTUnwrap(m.addPet())
        p.positionX = 5000
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        XCTAssertEqual(p.positionX, 960)
    }

    // MARK: - Menu

    func testMenuBeforeTheCatalogLoads() throws {
        let m = make()
        m.installStatusItem()
        XCTAssertEqual(m.statusItem?.menu?.items.first?.title, "Desktop Pet")
        XCTAssertNotNil(m.statusItem?.button?.image)
        XCTAssertFalse(try item(m, "Pet", "Loading pet list…").isEnabled)
        XCTAssertNil(m.statusItem?.menu?.items.first { $0.title.hasPrefix("About") })
        StubProtocol.replies = [:]
        var done = false
        m.refreshCatalog { done = true }
        XCTAssertEqual(m.statusItem?.menu?.items.first?.title, "Updating pet list…")
        wait("failed refresh") { done }
        XCTAssertNoThrow(try item(m, "Pet", "Pet list unavailable (offline?)"))
    }

    func testMenuListsPets() throws {
        let m = make()
        m.installStatusItem()
        refresh(m)
        let pets = try XCTUnwrap(try item(m, "Pet").submenu).items.filter { $0.representedObject is String }
        XCTAssertEqual(pets.count, 2)
        let sheep = try XCTUnwrap(pets.first { $0.representedObject as? String == "esheep64" })
        XCTAssertEqual(sheep.state, .on)
        XCTAssertNotNil(sheep.image)
        XCTAssertEqual(sheep.toolTip, "A pet.\nby x, updated 1 (will be downloaded)")
        try click(try XCTUnwrap(pets.first { $0.representedObject as? String == "a_pet" }))
        wait("pet") { m.pets.count == 1 }
        XCTAssertEqual(m.currentPetFolder, "a_pet")
        XCTAssertEqual(m.definition?.title, "Test Pet")
        XCTAssertEqual(m.statusItem?.menu?.items.first?.title, "Tester")
    }

    func testMenuActions() throws {
        let m = make()
        m.installStatusItem()
        try m.loadPet(at: local(xml(icon: true)))
        XCTAssertEqual(m.statusItem?.button?.image?.size, NSSize(width: 18, height: 18))
        try click(item(m, "Add pet"))
        XCTAssertEqual(m.pets.count, 1)
        try click(item(m, "Sync pets"))
        XCTAssertEqual(m.pets.first?.current.id, 2)
        try click(item(m, "Size", "3×"))
        XCTAssertEqual(m.scale, 3)
        XCTAssertEqual(try item(m, "Size", "3×").state, .on)
        try click(item(m, "Sounds"))
        XCTAssertFalse(m.soundEnabled)
        XCTAssertEqual(try item(m, "Sounds").state, .off)
        try click(item(m, "Use all displays"))
        XCTAssertTrue(m.multiscreen)
        XCTAssertEqual(try item(m, "Use all displays").state, .on)
        try click(item(m, "Remove all pets"))
        XCTAssertTrue(m.pets.isEmpty)
        try click(item(m, "Pet", "Refresh pet list"))
        wait("refresh") { m.catalog.entries.count == 2 }
        var quit = false
        m.terminate = { quit = true }
        try click(item(m, "Quit"))
        XCTAssertTrue(quit)
    }

    func testUnselectableMenuItem() {
        let m = make()
        _ = m.perform(NSSelectorFromString("menuSelectPet:"), with: NSMenuItem())
        XCTAssertTrue(m.pets.isEmpty)
    }

    func testOpenXML() throws {
        let m = make()
        m.installStatusItem()
        m.runPanel = { _ in nil }
        try click(item(m, "Pet", "Open animations.xml…"))
        XCTAssertNil(m.definition)
        let url = try local(xml())
        m.runPanel = { panel in
            XCTAssertFalse(panel.canChooseDirectories || panel.allowsMultipleSelection)
            return url
        }
        try click(item(m, "Pet", "Open animations.xml…"))
        XCTAssertEqual(m.pets.count, 1)
        XCTAssertEqual(m.currentPetFolder, url.path)
        var reopened: String?
        m.localAccess.withFile("/fallback") { reopened = $0.lastPathComponent }
        XCTAssertEqual(reopened, "p.xml", "the file can be reopened at the next launch")
        let bad = try local(Data("<x/>".utf8), "bad.xml")
        m.runPanel = { _ in bad }
        try click(item(m, "Pet", "Open animations.xml…"))
        XCTAssertEqual(alerts.map(\.messageText), ["Could not load pet"])
        XCTAssertEqual(m.currentPetFolder, url.path)
    }

    func testSelectPetFailures() {
        let m = make()
        refresh(m)
        StubProtocol.replies["animations.xml"] = .init(status: 500)
        m.selectPet("a_pet")
        wait("alert") { !self.alerts.isEmpty }
        var error: Error?
        m.selectPet("unknown") { error = $0 }
        wait("error") { error != nil }
        XCTAssertEqual(alerts.count, 1)
        XCTAssertTrue(m.pets.isEmpty)
        XCTAssertEqual(m.currentPetFolder, "esheep64")
    }

    // MARK: - About and license

    private func text(in view: NSView?) -> String {
        guard let view = view else { return "" }
        let own = (view as? NSTextView)?.string ?? (view as? NSTextField)?.stringValue ?? ""
        return view.subviews.reduce(own) { $0 + text(in: $1) }
    }

    func testAboutALocalPet() throws {
        let m = make()
        m.installStatusItem()
        _ = m.perform(NSSelectorFromString("menuAbout"))
        XCTAssertTrue(alerts.isEmpty)
        try m.loadPet(at: local(xml(icon: true)))
        try click(item(m, "About Tester…"))
        XCTAssertEqual(alerts.map(\.messageText), ["Test Pet 3"])
        XCTAssertEqual(alerts[0].informativeText, "by me\n\nHi\nthere")
        XCTAssertEqual(alerts[0].buttons.map(\.title), ["OK", "License…"])
        XCTAssertTrue(text(in: alerts[0].accessoryView).contains("Desktop Pet for macOS"))
    }

    func testAboutACatalogPetShowsItsReadme() throws {
        let m = make()
        m.installStatusItem()
        refresh(m)
        m.selectPet("a_pet")
        wait("pet") { m.definition != nil }
        try click(item(m, "About Tester…"))
        XCTAssertEqual(alerts[0].informativeText, "by me")
        XCTAssertTrue(text(in: alerts[0].accessoryView).contains("A pet. More."))
    }

    func testLicense() throws {
        let m = make()
        m.installStatusItem()
        try m.loadPet(at: local(xml()))
        m.licenseURL = try local(Data("One\ntwo\n\nCopyright a\n  b".utf8), "LICENSE")
        answer = .alertSecondButtonReturn
        try click(item(m, "About Tester…"))
        XCTAssertEqual(alerts.map(\.messageText), ["Test Pet 3", "License"])
        XCTAssertEqual(text(in: alerts[1].accessoryView), "One two\n\nCopyright a\nb")
        m.licenseURL = nil
        var opened: URL?
        m.openURL = { opened = $0 }
        try click(item(m, "About Tester…"))
        XCTAssertEqual(opened?.host, "github.com")
    }

    func testMarkdown() {
        let s = PetManager.renderMarkdown("# Title\n\n\nText **bold** *it* `code`\r\n## Sub\n- one\n* two\n\n",
                                          baseURL: URL(string: "https://github.com/a/")!)
        XCTAssertEqual(s.string, "Text bold it code\n\nSub\n•  one\n•  two")
        func font(_ word: String) -> NSFont? {
            s.attribute(.font, at: (s.string as NSString).range(of: word).location, effectiveRange: nil) as? NSFont
        }
        XCTAssertTrue(font("bold")!.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertTrue(font("it ")!.fontDescriptor.symbolicTraits.contains(.italic))
        XCTAssertTrue(font("code")!.isFixedPitch)
        XCTAssertTrue(font("Sub")!.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertEqual(PetManager.renderMarkdown("", baseURL: URL(string: "https://a.b/")!).string, "")
    }

    func testMenuIcon() {
        let icon = PetManager.menuIcon(NSImage(data: Self.png(48, 24))!)
        XCTAssertEqual(icon.size, NSSize(width: 18, height: 18))
        XCTAssertNotNil(icon.tiffRepresentation)
        XCTAssertFalse(PetManager.appVersion.isEmpty)
    }

    // MARK: - Launch

    private func launch(_ m: PetManager, _ arguments: [String] = []) {
        AppDelegate(manager: m, arguments: ["DesktopPet"] + arguments)
            .applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
    }

    func testFirstLaunchDownloadsTheDefaultPet() {
        let m = make()
        launch(m)
        XCTAssertNotNil(m.statusItem)
        wait("pet") { m.pets.count == 1 }
        XCTAssertEqual(m.currentPetFolder, "esheep64")
    }

    func testFirstLaunchWithARemovedPet() {
        let m = make()
        m.currentPetFolder = "gone"
        launch(m)
        wait("pet") { m.pets.count == 1 }
        XCTAssertEqual(m.currentPetFolder, "esheep64")
    }

    func testFirstLaunchOffline() {
        StubProtocol.replies = [:]
        let m = make()
        launch(m)
        wait("alert") { !self.alerts.isEmpty }
        XCTAssertEqual(alerts.map(\.messageText), ["No pet could be loaded"])
        XCTAssertTrue(m.pets.isEmpty)
    }

    func testLaunchFromTheCacheUpdatesIt() throws {
        let dir = root.appendingPathComponent("esheep64")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try xml(title: "Old").write(to: dir.appendingPathComponent("animations.xml"))
        try "0".write(to: dir.appendingPathComponent("lastupdate"), atomically: true, encoding: .utf8)
        let m = make()
        launch(m)
        XCTAssertEqual(m.definition?.title, "Old")
        XCTAssertEqual(m.pets.count, 1)
        wait("update") { (try? Data(contentsOf: dir.appendingPathComponent("animations.xml"))) == self.xml() }
        XCTAssertTrue(m.catalog.isUpToDate("esheep64"))
        XCTAssertEqual(m.definition?.title, "Old", "used from the next launch on")
    }

    func testLaunchWithALocalFile() throws {
        let m = make()
        launch(m, ["-flag", try local(xml(title: "Local")).path])
        XCTAssertEqual(m.definition?.title, "Local")
        XCTAssertEqual(m.pets.count, 1)
        wait("refresh") { m.catalog.entries.count == 2 }
    }

    func testLaunchReopensTheRememberedFile() throws {
        let m = make()
        let url = try local(xml(title: "Remembered"))
        m.localAccess.remember(url)
        m.currentPetFolder = "/moved/away.xml"          // only the bookmark finds it
        launch(m)
        XCTAssertEqual(m.definition?.title, "Remembered")
    }

    func testLaunchWithABadArgument() {
        let m = make()
        launch(m, ["/nonexistent/x.xml"])
        XCTAssertEqual(alerts.map(\.messageText), ["Could not load pet"])
        wait("default pet") { m.pets.count == 1 }
    }

    func testLaunchWithAMissingRememberedFile() {
        let m = make()
        m.currentPetFolder = "/nonexistent/x.xml"
        launch(m)
        XCTAssertTrue(alerts.isEmpty)
        wait("default pet") { m.pets.count == 1 }
        XCTAssertEqual(m.currentPetFolder, "esheep64")
    }

    func testStaysOpenWithoutWindows() {
        XCTAssertFalse(AppDelegate(manager: make(), arguments: []).applicationShouldTerminateAfterLastWindowClosed(NSApp))
    }

    // MARK: - Catalog

    func testDisplayNames() {
        XCTAssertEqual(make().catalog.displayName("blue_ham-ham"), "Blue Ham Ham")
        XCTAssertEqual(PetCatalog.capitalizeLowercaseWords("gSheep fox SSJ"), "gSheep Fox SSJ")
    }

    func testTitles() {
        func title(_ s: String) -> String? { PetCatalog.extractTitle(Data(s.utf8)) }
        XCTAssertEqual(title("<title> a &lt;b&gt; &quot;c&quot; &apos;d&apos; &amp;amp; </title>"), "a <b> \"c\" 'd' &amp;")
        XCTAssertNil(title("<title> </title>"))
        XCTAssertNil(title("<title>a"))
        XCTAssertNil(title("none"))
    }

    func testDescriptions() {
        XCTAssertEqual(PetCatalog.summarize("Negima! mascots. More."), "Negima! mascots.")
        XCTAssertEqual(PetCatalog.summarize("no end"), "no end")
        XCTAssertEqual(PetCatalog.summarize(String(repeating: "a", count: 200))?.count, 140)
        XCTAssertEqual(PetCatalog.plainText("![i](u) __b__ `c`"), "i b c")
        XCTAssertNil(make().catalog.shortDescription("a_pet"))
    }

    func testFolderNames() {
        for good in ["a", "a_b-C9", String(repeating: "a", count: 64)] { XCTAssertTrue(PetCatalog.isValidFolder(good), good) }
        for bad in ["", ".", "..", "a/b", "a.b", "é", "a b", "/a", String(repeating: "a", count: 65)] {
            XCTAssertFalse(PetCatalog.isValidFolder(bad), bad)
        }
        let c = make().catalog
        XCTAssertNil(c.readme("../x"))
        XCTAssertNil(c.icon("../x"))
        XCTAssertNil(c.cachedXML(for: "../x"))
        XCTAssertNil(c.entry("a_pet"))
        var result: Result<URL, Error>?
        c.fetchPet("../x") { result = $0 }
        XCTAssertThrowsError(try result?.get()) { XCTAssertTrue($0.localizedDescription.contains("Invalid pet folder")) }
    }

    func testErrorMessages() {
        let url = URL(string: "https://a.b/c")!
        let all: [(PetCatalog.CatalogError, String)] = [(.badFolderName("x"), "Invalid"), (.unknownPet("x"), "not in the pet list"),
                                                        (.http(404, url), "404"), (.tooLarge(url), "too large")]
        for (e, s) in all { XCTAssertTrue(e.localizedDescription.contains(s), e.localizedDescription) }
    }

    func testCatalogSurvivesARestart() {
        let first = make()
        refresh(first)
        StubProtocol.replies = [:]
        let c = make().catalog
        XCTAssertEqual(c.entries.map(\.folder), ["a_pet", "esheep64"])
        XCTAssertEqual(c.displayName("a_pet"), "Test Pet")
        XCTAssertNotNil(c.icon("a_pet"))
        XCTAssertEqual(c.shortDescription("a_pet"), "A pet.")
        XCTAssertFalse(c.isUpToDate("a_pet"))
        // Everything is current, so nothing is requested and the completions run at once.
        var done = 0
        c.fetchMissingTitles { done += 1 }
        c.fetchMissingIcons { done += 1 }
        c.fetchMissingReadmes { done += 1 }
        XCTAssertEqual(done, 3)
    }

    func testBadReadmesAreNotSaved() {
        StubProtocol.replies["README.md"] = .init(body: Data([0xFF, 0xFE, 0xFF]))
        let c = make().catalog
        var done = false
        c.refreshIndex { _ in c.fetchMissingReadmes { done = true } }
        wait("readmes") { done }
        XCTAssertNil(c.readme("a_pet"))
    }

    func testBadIndex() {
        StubProtocol.replies["pets.json"] = .init(body: Data("[]".utf8))
        var result: Result<[PetCatalog.Entry], Error>?
        let c = make().catalog
        c.refreshIndex { result = $0 }
        wait("index") { result != nil }
        XCTAssertThrowsError(try result?.get())
    }

    func testUpToDatePetIsNotDownloadedAgain() throws {
        let m = make()
        refresh(m)
        var url: URL?
        m.catalog.fetchPet("a_pet") { url = try? $0.get() }
        wait("pet") { url != nil }
        StubProtocol.replies = [:]
        var again: URL?
        m.catalog.fetchPet("a_pet") { again = try? $0.get() }
        XCTAssertEqual(again, url, "answered at once, from the cache")
        XCTAssertTrue(m.catalog.isUpToDate("a_pet"))
    }

    func testRequestWithoutURL() {
        let loader = BoundedLoader(configuration: .ephemeral)
        defer { loader.invalidate() }
        var r = URLRequest(url: URL(string: "https://a.b/")!)
        r.url = nil
        var result: Result<Data, Error>?
        loader.load(r, maxBytes: 1) { result = $0 }
        XCTAssertThrowsError(try result?.get())
    }
}
