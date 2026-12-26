import Foundation

/// Minimal DOM built with Foundation's XMLParser.
final class XMLNode {
    let name: String
    let qualifiedName: String
    var attributes: [String: String]
    var text = ""
    var textBytes = 0
    var children: [XMLNode] = []
    weak var parent: XMLNode?

    init(name: String, qualifiedName: String, attributes: [String: String]) {
        self.name = name
        self.qualifiedName = qualifiedName
        self.attributes = attributes
    }

    func child(_ name: String) -> XMLNode? { children.first { $0.name == name } }
    func all(_ name: String) -> [XMLNode] { children.filter { $0.name == name } }
    func childText(_ name: String) -> String? {
        guard let c = child(name) else { return nil }
        return c.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func childInt(_ name: String, _ def: Int = 0) -> Int {
        guard let t = childText(name) else { return def }
        return PetLimits.value(Int(t) ?? PetLimits.int(Double(t) ?? Double(def)))
    }
    func childDouble(_ name: String, _ def: Double) -> Double {
        guard let t = childText(name) else { return def }
        guard let d = Double(t), d.isFinite else { return def }
        return max(-Double(PetLimits.maxValue), min(Double(PetLimits.maxValue), d))
    }
    func attrInt(_ name: String, _ def: Int = 0) -> Int {
        guard let t = attributes[name] else { return def }
        return PetLimits.value(Int(t) ?? def)
    }
}

final class XMLTreeBuilder: NSObject, XMLParserDelegate {
    var root: XMLNode?
    private var current: XMLNode?
    private var depth = 0
    private var elements = 0
    /// Why the document was refused, if it was.
    private(set) var rejection: String?

    private func reject(_ parser: XMLParser, _ reason: String) {
        if rejection == nil { rejection = reason }
        parser.abortParsing()
    }

    /// Only these hold (base64) data; every other text and attribute is short.
    private static let dataElements: Set<String> = ["png", "icon", "base64"]

    private func append(_ parser: XMLParser, _ string: String) {
        guard rejection == nil, let c = current else { return }
        c.textBytes += string.utf8.count
        guard Self.dataElements.contains(c.name) || c.textBytes <= PetLimits.maxTextBytes else {
            reject(parser, "the text of <\(c.name)> is too long")
            return
        }
        c.text += string
    }

    // Pets never need a DTD. PetXML also looks for DOCTYPE in the raw bytes; these cover other encodings.
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        reject(parser, "DTDs are not allowed")
    }
    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
        reject(parser, "DTDs are not allowed")
    }
    func parser(_ parser: XMLParser, foundUnparsedEntityDeclarationWithName name: String, publicID: String?,
                systemID: String?, notationName: String?) {
        reject(parser, "DTDs are not allowed")
    }
    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? {
        reject(parser, "external entities are not allowed")
        return Data()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        // Limit nesting: deep trees overflow the stack when their nodes are released.
        guard rejection == nil else { return }
        guard depth < PetLimits.maxXMLDepth else { reject(parser, "elements are nested too deeply"); return }
        depth += 1
        elements += 1
        guard elements <= PetLimits.maxXMLElements else { reject(parser, "too many elements"); return }
        for (key, value) in attributeDict where key.utf8.count + value.utf8.count > PetLimits.maxTextBytes {
            reject(parser, "an attribute is too long")
            return
        }
        // Strip any namespace prefix ("ns:animation" -> "animation").
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let node = XMLNode(name: name, qualifiedName: elementName, attributes: attributeDict)
        node.parent = current
        if let c = current { c.children.append(node) } else { root = node }
        current = node
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        append(parser, string)
    }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let s = String(data: CDATABlock, encoding: .utf8) { append(parser, s) }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard rejection == nil else { return }
        depth -= 1
        current = current?.parent
    }
}

enum PetXMLError: Error, LocalizedError {
    case parse(String)
    case missing(String)
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .parse(let s): return "XML parse error: \(s)"
        case .missing(let s): return "animations.xml is missing <\(s)>"
        case .invalid(let s): return "animations.xml has an invalid \(s)"
        }
    }
}

enum PetXML {
    /// Decodes base64 that may carry a data-URL prefix and may lack padding (both occur in the wild).
    static func decodeBase64(_ raw: String) -> Data? {
        var s = raw.filter { !$0.isWhitespace }
        if let r = s.range(of: ";base64,") { s = String(s[r.upperBound...]) }
        let mod4 = s.count % 4
        if mod4 > 0 { s += String(repeating: "=", count: 4 - mod4) }
        return Data(base64Encoded: s)
    }

    /// Reads a local file, refusing oversized ones and anything that is not a regular file.
    static func read(_ url: URL) throws -> Data {
        let file = url.resolvingSymlinksInPath()
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw PetXMLError.parse("not a regular file")
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: PetLimits.maxPetBytes + 1) ?? Data()
        guard data.count <= PetLimits.maxPetBytes else { throw PetXMLError.parse("the file is too large") }
        return data
    }

    private static func hasDoctype(_ data: Data) -> Bool {
        return [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian].contains {
            data.range(of: "<!DOCTYPE".data(using: $0)!) != nil
        }
    }

    /// Catalog pets must declare the pet namespace; hand-made local files may leave it out.
    private static func checkRoot(_ root: XMLNode, requireNamespace: Bool) throws {
        guard root.name == "animations" else { throw PetXMLError.missing("animations") }
        let prefix = root.qualifiedName.contains(":") ? String(root.qualifiedName.prefix { $0 != ":" }) : nil
        let namespace = root.attributes[prefix.map { "xmlns:" + $0 } ?? "xmlns"]
        if namespace == nil && !requireNamespace { return }
        guard namespace == PetLimits.xmlNamespace else { throw PetXMLError.invalid("namespace") }
    }

    private static func limited(_ nodes: [XMLNode], _ max: Int, _ what: String) throws -> [XMLNode] {
        guard nodes.count <= max else { throw PetXMLError.invalid("number of \(what)") }
        return nodes
    }

    static func load(data: Data, requireNamespace: Bool = false) throws -> PetDefinition {
        guard data.count <= PetLimits.maxPetBytes else { throw PetXMLError.parse("the file is too large") }
        guard !hasDoctype(data) else { throw PetXMLError.parse("DTDs are not allowed") }
        let parser = XMLParser(data: data)
        let builder = XMLTreeBuilder()
        parser.delegate = builder
        parser.shouldProcessNamespaces = false
        let parsed = parser.parse()
        if let reason = builder.rejection { throw PetXMLError.parse(reason) }
        if !parsed {
            throw PetXMLError.parse(parser.parserError?.localizedDescription ?? "unknown")
        }
        guard let root = builder.root else { throw PetXMLError.missing("animations") }
        try checkRoot(root, requireNamespace: requireNamespace)
        return try build(root: root)
    }

    private static func build(root: XMLNode) throws -> PetDefinition {
        let pet = PetDefinition()

        if let header = root.child("header") {
            pet.author = header.childText("author") ?? ""
            pet.title = header.childText("title") ?? ""
            pet.petName = String((header.childText("petname") ?? "Pet").prefix(16))
            pet.version = header.childText("version") ?? ""
            pet.info = header.childText("info") ?? ""
            if let ico = header.childText("icon"), let data = decodeBase64(ico), MediaCheck.isIcon(data) {
                pet.iconData = data
            }
        }

        guard let image = root.child("image") else { throw PetXMLError.missing("image") }
        pet.tilesX = max(1, image.childInt("tilesx", 1))
        pet.tilesY = max(1, image.childInt("tilesy", 1))
        pet.skins = max(1, min(PetLimits.maxTiles, image.childInt("skins", 1)))
        guard let pngText = image.childText("png"), let png = decodeBase64(pngText) else {
            throw PetXMLError.missing("image/png")
        }
        pet.pngData = png

        // Expressions are evaluated lazily against a real screen; constants are cached now.
        let ctx = ExpressionContext()

        guard let animations = root.child("animations") else { throw PetXMLError.missing("animations") }
        for node in try limited(animations.all("animation"), PetLimits.maxAnimations, "animations") {
            let id = node.attrInt("id")
            var ani = PetAnimation(id: id, name: node.childText("name") ?? "\(id)")
            switch ani.name {
            case "fall": pet.animationFall = id
            case "drag": pet.animationDrag = id
            case "kill": pet.animationKill = id
            case "sync": pet.animationSync = id
            case "toss": pet.animationToss = id
            case "fall soft": pet.animationFallSoft = id
            case "fall hard": pet.animationFallHard = id
            default: break
            }
            if let s = node.child("start") {
                ani.start.x = PetValue(s.childText("x"), ctx)
                ani.start.y = PetValue(s.childText("y"), ctx)
                ani.start.interval = PetValue(s.childText("interval") ?? "1000", ctx)
                ani.start.offsetY = s.childInt("offsety", 0)
                ani.start.opacity = s.childDouble("opacity", 1.0)
            }
            if let e = node.child("end") {
                ani.end.x = PetValue(e.childText("x"), ctx)
                ani.end.y = PetValue(e.childText("y"), ctx)
                ani.end.interval = PetValue(e.childText("interval") ?? "1000", ctx)
                ani.end.offsetY = e.childInt("offsety", 0)
                ani.end.opacity = e.childDouble("opacity", 1.0)
            }
            if let seq = node.child("sequence") {
                ani.sequence.repeatCount = PetValue(seq.attributes["repeat"] ?? "0", ctx)
                ani.sequence.repeatFrom = seq.attrInt("repeatfrom", 0)
                ani.sequence.action = seq.childText("action") ?? ""
                ani.sequence.frames = seq.all("frame").compactMap {
                    Int($0.text.trimmingCharacters(in: .whitespacesAndNewlines)).map(PetLimits.value)
                }
                ani.endAnimation = seq.all("next").map(parseNext)
            }
            if ani.sequence.frames.isEmpty { ani.sequence.frames = [0] }
            let n = ani.sequence.frames.count
            let rep = ani.sequence.repeatCount.value
            if ani.sequence.repeatFrom > 0 {
                ani.sequence.totalSteps = n + (n - ani.sequence.repeatFrom - 1) * rep
            } else {
                ani.sequence.totalSteps = n + n * rep
            }
            ani.sequence.totalSteps = max(1, PetLimits.steps(ani.sequence.totalSteps))
            if let b = node.child("border") {
                ani.hasBorder = true
                ani.endBorder = b.all("next").map(parseNext)
            }
            if let g = node.child("gravity") {
                ani.hasGravity = true
                ani.endGravity = g.all("next").map(parseNext)
            }
            if let i = node.child("interact") {
                ani.endInteract = try limited(i.all("next"), PetLimits.maxListEntries, "interact entries").map(parseNext)
            }
            pet.animations[id] = ani
            pet.animationOrder.append(id)
        }

        if let spawns = root.child("spawns") {
            for node in try limited(spawns.all("spawn"), PetLimits.maxListEntries, "spawns") {
                var s = PetSpawn(id: node.attrInt("id"), probability: node.attrInt("probability", 100))
                s.x = PetValue(node.childText("x"), ctx)
                s.y = PetValue(node.childText("y"), ctx)
                s.next = node.childInt("next", 1)
                pet.spawns.append(s)
            }
        }

        if let childs = root.child("childs") {
            for node in try limited(childs.all("child"), PetLimits.maxListEntries, "childs") {
                let aid = node.attrInt("animationid")
                var c = PetChild(animationID: aid)
                c.x = PetValue(node.childText("x"), ctx)
                c.y = PetValue(node.childText("y"), ctx)
                c.next = node.childInt("next", 1)
                pet.children[aid, default: []].append(c)
            }
        }

        if let sounds = root.child("sounds") {
            for node in try limited(sounds.all("sound"), PetLimits.maxListEntries, "sounds") {
                let aid = node.attrInt("animationid")
                guard let b64 = node.childText("base64"), let data = decodeBase64(b64), MediaCheck.isMP3(data) else { continue }
                pet.sounds[aid] = PetSound(animationID: aid,
                                           probability: node.childInt("probability", 100),
                                           loop: node.childInt("loop", 0),
                                           data: data)
            }
        }

        return pet
    }

    private static func parseNext(_ node: XMLNode) -> PetNext {
        let id = PetLimits.value(Int(node.text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 1)
        var next = PetNext(id: id, probability: node.attrInt("probability", 100), only: PetOnly.parse(node.attributes["only"]))
        if let t = node.attributes["trigger"], let trigger = Int(t.trimmingCharacters(in: .whitespaces)) {
            next.trigger = PetLimits.value(trigger)
        }
        next.direction = PetDirection.parse(node.attributes["direction"])
        return next
    }
}
