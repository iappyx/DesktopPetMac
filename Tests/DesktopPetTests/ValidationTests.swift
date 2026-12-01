import AppKit
import XCTest
@testable import DesktopPet

/// Serves canned responses in 64 KB chunks, without Content-Length unless the test sets one.
final class StubProtocol: URLProtocol {
    struct Reply {
        var body = Data()
        var status = 200
        var headers: [String: String] = [:]
        var redirect: URL?
    }
    static var replies: [String: Reply] = [:]
    static var bytesSent = 0
    private let queue = DispatchQueue(label: "stub")
    private let lock = NSLock()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { lock.lock(); stopped = true; lock.unlock() }

    override func startLoading() {
        let url = request.url!
        let reply = Self.replies[url.absoluteString] ?? Self.replies[url.lastPathComponent] ?? Reply(status: 404)
        if let target = reply.redirect {
            let r = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil,
                                    headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: r)
            client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let r = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        send(reply.body, 0)
    }

    private func send(_ body: Data, _ offset: Int) {
        queue.asyncAfter(deadline: .now() + 0.001) {
            self.lock.lock(); let done = self.stopped; self.lock.unlock()
            if done { return }
            guard offset < body.count else { self.client?.urlProtocolDidFinishLoading(self); return }
            let end = min(body.count, offset + 65_536)
            Self.bytesSent += end - offset
            self.client?.urlProtocol(self, didLoad: body.subdata(in: offset..<end))
            self.send(body, end)
        }
    }
}

final class ValidationTests: XCTestCase {
    private var root: URL!
    private var configuration: URLSessionConfiguration!
    private let ns = "xmlns=\"https://esheep.petrucci.ch/\""

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DesktopPetTests-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        configuration = .ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        StubProtocol.replies = [:]
        StubProtocol.bytesSent = 0
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    // MARK: - Builders

    private func png(_ w: Int = 4, _ h: Int = 4) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    /// Only a PNG header that declares a size.
    private func pngHeader(_ w: UInt32, _ h: UInt32) -> Data {
        func big(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (24 - 8 * $0)) } }
        return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52] + big(w) + big(h))
    }

    private func little(_ v: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }

    private func ico(_ image: Data, size: Int? = nil, offset: Int = 22) -> Data {
        return Data([0, 0, 1, 0, 1, 0] + [16, 16, 0, 0, 1, 0, 32, 0] + little(size ?? image.count) + little(offset)) + image
    }

    private func dib(_ w: Int, _ h: Int) -> Data { Data(little(40) + little(w) + little(h) + [UInt8](repeating: 0, count: 28)) }

    private func xml(attributes: String? = nil, header: String = "", sprite: Data? = nil,
                     animations: String = "<animation id=\"1\"/>", extra: String = "", prolog: String = "") -> Data {
        let image = (sprite ?? png()).base64EncodedString()
        return Data("""
        \(prolog)<animations \(attributes ?? ns)><header><title>t</title>\(header)</header><image><png>\(image)</png></image>\
        <animations>\(animations)</animations>\(extra)</animations>
        """.utf8)
    }

    private func assertRejected(_ data: Data, _ reason: String, line: UInt = #line) {
        XCTAssertThrowsError(try PetXML.load(data: data), line: line) {
            XCTAssertTrue($0.localizedDescription.contains(reason), $0.localizedDescription, line: line)
        }
    }

    // MARK: - XML structure

    func testValidPetLoads() throws {
        let pet = try PetXML.load(data: xml(), requireNamespace: true)
        XCTAssertEqual(try SpriteSheet(pet: pet).frames.count, 1)
    }

    func testNamespace() throws {
        XCTAssertNoThrow(try PetXML.load(data: xml(attributes: "")))
        XCTAssertThrowsError(try PetXML.load(data: xml(attributes: ""), requireNamespace: true))
        XCTAssertThrowsError(try PetXML.load(data: xml(attributes: "xmlns=\"https://example.com/\"")))
        let prefixed = "<p:animations xmlns:p=\"https://esheep.petrucci.ch/\"><p:image><p:png>AAAA</p:png></p:image>"
            + "<p:animations/></p:animations>"
        XCTAssertNoThrow(try PetXML.load(data: Data(prefixed.utf8), requireNamespace: true))
    }

    func testWrongRoot() {
        assertRejected(Data("<html><image><png>AAAA</png></image><animations/></html>".utf8), "missing <animations>")
    }

    func testDoctypeIsRejected() {
        assertRejected(xml(prolog: "<!DOCTYPE animations>"), "DTD")
        assertRejected(xml(prolog: "<!DOCTYPE a [<!ENTITY x SYSTEM \"file:///etc/hosts\">]>"), "DTD")
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            let text = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><!DOCTYPE animations><animations/>"
            assertRejected(text.data(using: encoding)!, "DTD")
        }
    }

    func testEntityDeclarationsAreRejectedInOtherEncodings() {
        let text = "<?xml version=\"1.0\" encoding=\"UTF-32\"?><!DOCTYPE a [<!ENTITY x \"y\">]><animations>&x;</animations>"
        XCTAssertThrowsError(try PetXML.load(data: Data([0, 0, 0xFE, 0xFF]) + text.data(using: .utf32BigEndian)!))
    }

    func testBuilderRejectsEntityDeclarations() {
        let builder = XMLTreeBuilder()
        let parser = XMLParser(data: Data("<!DOCTYPE a [<!ENTITY x \"y\">]><a/>".utf8))
        parser.delegate = builder
        _ = parser.parse()
        XCTAssertNotNil(builder.rejection)
    }

    func testTooManyElements() {
        let many = String(repeating: "<frame>0</frame>", count: PetLimits.maxXMLElements)
        assertRejected(xml(animations: "<animation id=\"1\"><sequence>\(many)</sequence></animation>"), "too many elements")
    }

    func testLongText() {
        let long = String(repeating: "a", count: PetLimits.maxTextBytes + 1)
        assertRejected(xml(header: "<info>\(long)</info>"), "too long")
        assertRejected(xml(header: "<info><![CDATA[\(long)]]></info>"), "too long")
        assertRejected(xml(animations: "<animation id=\"1\"><sequence repeat=\"\(long)\"/></animation>"), "too long")
        XCTAssertNoThrow(try PetXML.load(data: xml(header: "<info>\(long.dropLast())</info>")))
    }

    func testListLimits() {
        let over = PetLimits.maxListEntries + 1
        assertRejected(xml(animations: String(repeating: "<animation/>", count: PetLimits.maxAnimations + 1)), "number of animations")
        for name in ["spawn", "child", "sound"] {
            let list = String(repeating: "<\(name)/>", count: over)
            assertRejected(xml(extra: "<\(name)s>\(list)</\(name)s>"), "number of \(name)s")
        }
    }

    func testMissingAnimationFallsBack() throws {
        let pet = try PetXML.load(data: xml(
            animations: "<animation id=\"1\"><sequence><frame>0</frame><next>999</next></sequence></animation>"))
        XCTAssertEqual(pet.nextSequenceAnimation(1, where: .anywhere), 999)
        XCTAssertEqual(pet.animation(999).sequence.frames, [0])
    }

    // MARK: - Files

    func testOversizedData() {
        assertRejected(Data(count: PetLimits.maxPetBytes + 1), "too large")
    }

    func testLocalFiles() throws {
        let good = root.appendingPathComponent("good.xml"), big = root.appendingPathComponent("big.xml")
        try xml().write(to: good)
        try Data(count: PetLimits.maxPetBytes + 1).write(to: big)
        let link = root.appendingPathComponent("link.xml")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: good)
        XCTAssertEqual(try PetXML.read(good), xml())
        XCTAssertEqual(try PetXML.read(link), xml())
        XCTAssertThrowsError(try PetXML.read(big))
        XCTAssertThrowsError(try PetXML.read(root))
        XCTAssertThrowsError(try PetXML.read(URL(fileURLWithPath: "/dev/null")))
    }

    func testLargestAllowedPetParsesQuickly() throws {
        let base64 = String(repeating: "A", count: PetLimits.maxPetBytes - 2048)
        let data = Data("<animations><image><png>\(base64)</png></image><animations/></animations>".utf8)
        let start = Date()
        _ = try PetXML.load(data: data)
        XCTAssertLessThan(Date().timeIntervalSince(start), 15)
    }

    // MARK: - Media

    func testSpriteMustBePNG() throws {
        let pdf = NSMutableData()
        let context = CGContext(consumer: CGDataConsumer(data: pdf)!, mediaBox: nil, nil)!
        context.beginPDFPage(nil); context.endPDFPage(); context.closePDF()
        XCTAssertNotNil(NSImage(data: pdf as Data))     // AppKit alone would accept it
        for data in [pdf as Data, Data(), Data([0x89, 0x50, 0x4E, 0x47]), pngHeader(4, 4)] {
            let pet = PetDefinition()
            pet.pngData = data
            XCTAssertThrowsError(try SpriteSheet(pet: pet))
        }
    }

    func testSpriteSize() {
        XCTAssertTrue(MediaCheck.isSprite(pngHeader(35_216, 300)))
        XCTAssertTrue(MediaCheck.isSprite(pngHeader(8000, 8000)))
        XCTAssertFalse(MediaCheck.isSprite(pngHeader(8001, 8000)))
        XCTAssertFalse(MediaCheck.isSprite(pngHeader(65_537, 1)))
        XCTAssertFalse(MediaCheck.isSprite(pngHeader(0, 1)))
        XCTAssertFalse(MediaCheck.isSprite(pngHeader(.max, .max)))
    }

    func testSignatureChecksAcceptDataSlices() {
        XCTAssertTrue(MediaCheck.isSprite((Data([1, 2, 3]) + png()).dropFirst(3)))
    }

    func testIcons() {
        XCTAssertTrue(MediaCheck.isIcon(png()))
        XCTAssertTrue(MediaCheck.isIcon(ico(png())))
        XCTAssertTrue(MediaCheck.isIcon(ico(dib(48, 96))))
        XCTAssertFalse(MediaCheck.isIcon(pngHeader(1025, 1)))
        XCTAssertFalse(MediaCheck.isIcon(ico(pngHeader(60_000, 60_000))))
        XCTAssertFalse(MediaCheck.isIcon(ico(dib(60_000, 96))))
        XCTAssertFalse(MediaCheck.isIcon(ico(dib(48, -96))))
        XCTAssertFalse(MediaCheck.isIcon(ico(png(), size: Int(UInt32.max))))
        XCTAssertFalse(MediaCheck.isIcon(ico(png(), offset: Int(UInt32.max))))
        XCTAssertFalse(MediaCheck.isIcon(Data([0, 0, 1, 0, 0, 0])))
        XCTAssertFalse(MediaCheck.isIcon(Data([0, 0, 1, 0, 255, 255])))
        XCTAssertFalse(MediaCheck.isIcon(Data("%PDF-1.4".utf8)))
        XCTAssertFalse(MediaCheck.isIcon(png() + Data(count: PetLimits.maxIconBytes)))
        XCTAssertFalse(MediaCheck.isPNGIcon(ico(png())))
    }

    func testSounds() {
        XCTAssertTrue(MediaCheck.isMP3(Data("ID3\u{3}".utf8)))
        for b: UInt8 in [0xFB, 0xF3, 0xE3] { XCTAssertTrue(MediaCheck.isMP3(Data([0xFF, b, 0x90, 0xC4]))) }
        for b: UInt8 in [0xF1, 0xF9, 0x0B] { XCTAssertFalse(MediaCheck.isMP3(Data([0xFF, b, 0x90, 0xC4]))) }  // AAC etc.
        for s in ["RIFF....WAVE", "OggS", "fLaC", ""] { XCTAssertFalse(MediaCheck.isMP3(Data(s.utf8))) }
        XCTAssertFalse(MediaCheck.isMP3(Data("ID3".utf8) + Data(count: PetLimits.maxSoundBytes)))
    }

    func testBadIconAndSoundAreDropped() throws {
        func pet(_ icon: Data, _ sound: Data) throws -> PetDefinition {
            try PetXML.load(data: xml(header: "<icon>\(icon.base64EncodedString())</icon>", extra:
                "<sounds><sound animationid=\"1\"><base64>\(sound.base64EncodedString())</base64></sound></sounds>"))
        }
        let bad = try pet(Data("%PDF-1.4".utf8), Data("RIFFxxxx".utf8))
        XCTAssertNil(bad.iconData)
        XCTAssertTrue(bad.sounds.isEmpty)
        let good = try pet(png(), Data([0xFF, 0xFB, 0x90, 0xC4]))
        XCTAssertNotNil(good.iconData)
        XCTAssertEqual(good.sounds.count, 1)
    }

    // MARK: - Child windows

    /// Windows this process has in WindowServer, shown or not.
    private var serverWindows: Int {
        let all = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
        return all.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == getpid() }.count
    }

    /// Without the limit, play() would not return until every child exists, and tens of thousands of windows
    /// can crash WindowServer. So the tree is small (3 children, 5 levels: 363 windows) and creating one
    /// window too many ends the process. This counts by itself because liveChildren may be what is broken.
    private func limitWindows() {
        var created = 0
        PetWindow.willCreateChild = {
            created += 1
            guard created > PetLimits.maxChildWindows else { return }
            fputs("error: \(#file):\(#line): more than \(PetLimits.maxChildWindows) child windows\n", stderr)
            exit(1)
        }
    }

    private func petWithChildren() throws -> PetDefinition {
        let children = String(repeating: "<child animationid=\"1\"><next>1</next></child>", count: 3)
        return try PetXML.load(data: xml(extra: "<childs>\(children)</childs>"))
    }

    private func tree(_ w: PetWindow) -> [PetWindow] { [w] + w.childPets.flatMap(tree) }

    func testChildWindowsAreLimitedAndReleased() throws {
        _ = NSApplication.shared
        XCTAssertEqual(PetWindow.liveChildren, 0)
        limitWindows()
        defer { PetWindow.willCreateChild = nil }
        let pet = try petWithChildren()
        let sprites = try SpriteSheet(pet: pet)
        let before = serverWindows
        struct Weak { weak var window: PetWindow? }
        var made: [Weak] = []
        try autoreleasepool {
            let window = PetWindow(pet: pet, sprites: sprites, scale: 1, manager: nil)
            window.play(forceSpawn: 0)
            XCTAssertEqual(PetWindow.liveChildren, PetLimits.maxChildWindows)
            let all = tree(window)
            made = all.map { Weak(window: $0) }
            XCTAssertEqual(all.count, PetLimits.maxChildWindows + 1)
            XCTAssertTrue(all.allSatisfy(\.isVisible))
            // Proves that the count below can see a leak.
            XCTAssertGreaterThanOrEqual(serverWindows - before, all.count)
            let first = try XCTUnwrap(window.childPets.first)
            let count = window.childPets.count
            first.closePet()
            first.closePet()
            XCTAssertEqual(window.childPets.count, count - 1)
            XCTAssertLessThan(PetWindow.liveChildren, PetLimits.maxChildWindows)
            window.closePet()
            XCTAssertEqual(PetWindow.liveChildren, 0)
            XCTAssertFalse(all.contains(where: \.isVisible), "closed pets must not stay on screen")
        }
        // AppKit and WindowServer let go of windows a little late.
        let deadline = Date().addingTimeInterval(5)
        while made.contains(where: { $0.window != nil }) || serverWindows > before, Date() < deadline {
            autoreleasepool { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        }
        XCTAssertEqual(made.filter { $0.window != nil }.count, 0, "pet windows were not freed")
        XCTAssertLessThanOrEqual(serverWindows, before, "windows are left in WindowServer")
    }

    func testClosedPetStaysClosed() throws {
        _ = NSApplication.shared
        defer { PetWindow.willCreateChild = nil }
        let pet = try petWithChildren()
        let sprites = try SpriteSheet(pet: pet)
        // What a context menu that outlived its pet can still call.
        let item = NSMenuItem()
        item.tag = 1
        let spawn = NSMenuItem()
        let calls: [(PetWindow) -> Void] = [
            { $0.play(forceSpawn: 0) },
            { _ = $0.perform(NSSelectorFromString("menuJump:"), with: item) },
            { _ = $0.perform(NSSelectorFromString("menuSpawn:"), with: spawn) },
        ]
        for (i, call) in calls.enumerated() {
            let window = PetWindow(pet: pet, sprites: sprites, scale: 1, manager: nil)
            window.closePet()
            limitWindows()
            call(window)
            XCTAssertFalse(window.isVisible, "call \(i)")
            XCTAssertTrue(window.childPets.isEmpty, "call \(i)")
            XCTAssertEqual(PetWindow.liveChildren, 0, "call \(i)")
        }
    }

    // MARK: - Downloads

    private func load(_ reply: StubProtocol.Reply, max: Int, truncate: Bool = false) -> Result<Data, Error> {
        StubProtocol.replies["file"] = reply
        let loader = BoundedLoader(configuration: configuration)
        defer { loader.invalidate() }
        let done = expectation(description: "load")
        var result: Result<Data, Error>!
        loader.load(URLRequest(url: URL(string: "https://example.com/file")!), maxBytes: max, truncate: truncate) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        return result
    }

    private func isTooLarge(_ r: Result<Data, Error>) -> Bool {
        if case .failure(PetCatalog.CatalogError.tooLarge) = r { return true }
        return false
    }

    func testDownloadWithinLimit() throws {
        let body = Data(repeating: 7, count: 200_000)
        XCTAssertEqual(try load(.init(body: body), max: 200_000).get(), body)
        XCTAssertTrue(isTooLarge(load(.init(body: body), max: 199_999)))
    }

    func testDownloadStopsEarly() {
        let size = 64 * 1024 * 1024
        XCTAssertTrue(isTooLarge(load(.init(body: Data(count: size)), max: 100_000)))
        XCTAssertLessThan(StubProtocol.bytesSent, size / 4)
    }

    func testDeclaredLengthIsChecked() {
        XCTAssertTrue(isTooLarge(load(.init(headers: ["Content-Length": "999999999"]), max: 1000)))
    }

    func testTruncatedDownload() throws {
        XCTAssertEqual(try load(.init(body: Data(repeating: 7, count: 300_000)), max: 4096, truncate: true).get(),
                       Data(repeating: 7, count: 4096))
    }

    func testHTTPErrors() {
        guard case .failure(PetCatalog.CatalogError.http(404, _)) = load(.init(status: 404), max: 10) else {
            return XCTFail("expected HTTP 404")
        }
    }

    func testOnlyHTTPSRedirects() throws {
        StubProtocol.replies["target"] = .init(body: Data("ok".utf8))
        let insecure = load(.init(redirect: URL(string: "http://example.com/target")!), max: 100)
        XCTAssertNotEqual(try? insecure.get(), Data("ok".utf8))
        let secure = load(.init(redirect: URL(string: "https://example.com/target")!), max: 100)
        XCTAssertEqual(try secure.get(), Data("ok".utf8))
    }

    private func catalog() -> PetCatalog {
        StubProtocol.replies["pets.json"] = .init(
            body: Data(#"{"pets":[{"folder":"a","author":"x","lastupdate":"1"},{"folder":"../b","author":"x","lastupdate":"1"}]}"#.utf8))
        let c = PetCatalog(configuration: configuration, cacheRoot: root)
        let done = expectation(description: "index")
        c.refreshIndex { _ in done.fulfill() }
        wait(for: [done], timeout: 10)
        return c
    }

    private func fetch(_ c: PetCatalog) -> Result<URL, Error> {
        let done = expectation(description: "pet")
        var result: Result<URL, Error>!
        c.fetchPet("a") { result = $0; done.fulfill() }
        wait(for: [done], timeout: 20)
        return result
    }

    func testCatalogCachesOnlyValidPets() throws {
        let c = catalog()
        XCTAssertEqual(c.entries.map(\.folder), ["a"])
        for bad in [xml(attributes: ""), xml(sprite: Data("%PDF-1.4".utf8)), xml(prolog: "<!DOCTYPE a>"),
                    Data(count: PetLimits.maxPetBytes + 1)] {
            StubProtocol.replies["animations.xml"] = .init(body: bad)
            XCTAssertThrowsError(try fetch(c).get())
            XCTAssertNil(c.cachedXML(for: "a"))
        }
        StubProtocol.replies["animations.xml"] = .init(body: xml())
        XCTAssertEqual(try Data(contentsOf: fetch(c).get()), xml())
    }

    func testBadUpdateKeepsCachedPet() throws {
        let c = catalog()
        StubProtocol.replies["animations.xml"] = .init(body: xml())
        let url = try fetch(c).get()
        try "0".write(to: url.deletingLastPathComponent().appendingPathComponent("lastupdate"), atomically: true, encoding: .utf8)
        StubProtocol.replies["animations.xml"] = .init(body: xml(sprite: Data("%PDF-1.4".utf8)))
        XCTAssertEqual(try Data(contentsOf: fetch(c).get()), xml())
    }

    func testCatalogIconsMustBePNG() {
        func fetchIcon(_ data: Data) -> NSImage? {
            StubProtocol.replies["icon.png"] = .init(body: data)
            let c = catalog()
            let done = expectation(description: "icons")
            c.fetchMissingIcons { done.fulfill() }
            wait(for: [done], timeout: 10)
            return c.icon("a")
        }
        XCTAssertNil(fetchIcon(Data("%PDF-1.4".utf8)))
        XCTAssertNil(fetchIcon(ico(png())))
        XCTAssertNil(fetchIcon(png() + Data(count: PetLimits.maxCatalogIconBytes)))
        XCTAssertNotNil(fetchIcon(png()))
    }

    func testCachedIconsAreCheckedToo() throws {
        let c = catalog()
        let dir = root.appendingPathComponent("a")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try ico(png()).write(to: dir.appendingPathComponent("icon.png"))
        XCTAssertNil(c.icon("a"))
    }

    func testTitleIsReadFromTruncatedResponse() {
        StubProtocol.replies["animations.xml"] = .init(body: Data("<animations><title>Nice Pet</title>".utf8) + Data(count: 500_000))
        let c = catalog()
        let done = expectation(description: "titles")
        c.fetchMissingTitles { done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(c.displayName("a"), "Nice Pet")
    }
}
