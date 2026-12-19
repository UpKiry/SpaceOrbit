import Compression
import Foundation
import SceneKit
import simd

// Alpha 2: native 3MF preview decoder.
//
// Supported: OPC/ZIP container, Core mesh + component + build transforms, unit scaling,
// basematerials and Materials-extension color groups, Production `p:path` model parts,
// and colour hints read from Bambu Studio, OrcaSlicer and PrusaSlicer project metadata.
//
// Deliberate limits (surface in the support notes):
// - Slicer `paint_color` / `slic3rpe:mmu_segmentation` trees are parsed to leaf states; a split
//   triangle is NOT geometrically subdivided, so the dominant (most frequent) leaf state colours
//   the whole original triangle. Gradients (p1/p2/p3 differing) use p1, as allowed by Core.
// - `printable="0"` build items are still rendered: they are part of the project geometry and
//   BambuStudio's own loader instantiates them. Hidden/negative volumes are rendered too because
//   they are ordinary mesh geometry to a Core consumer.
// - Textures, beam lattices, slices and other extensions are ignored; a file that requires an
//   unknown extension is rejected with MeshError.unsupported.

struct ThreeMFDecoder: SpatialDecoder {
    func geometry(at url: URL) throws -> SCNNode {
        guard url.pathExtension.lowercased() == "3mf" else { throw MeshError.unsupported }
        try validateModel(url)
        guard let file = try? FileHandle(forReadingFrom: url) else { throw MeshError.malformed }
        defer { try? file.close() }
        let limit = 64 * 1024 * 1024
        guard let data = try file.read(upToCount: limit + 1), !data.isEmpty else { throw MeshError.malformed }
        guard data.count <= limit else { throw MeshError.oversized }
        let root = SCNNode()
        root.addChildNode(try Self.decode(data).node())
        return root
    }

    /// Decodes the archive into `Triangles` (positions in millimetres, sRGB vertex colours).
    static func decode(_ data: Data) throws -> Triangles {
        try ThreeMFReader(data: data).decode()
    }
}

// MARK: - Limits

private enum ThreeMFLimits {
    static let entries = 4096
    static let entryBytes = 128 * 1024 * 1024
    static let totalBytes = 256 * 1024 * 1024
    static let objectDepth = 64
    static let visits = 250_000
    static let vertices = 3_000_000
    static let triangleDefinitions = 2_000_000
    static let objects = 100_000
    static let buildItems = 100_000
    static let elements = 16_000_000
    static let nameBytes = 1024
}

private let tmTracing = ProcessInfo.processInfo.environment["THREEMF_TRACE"] == "1"
private func tmTrace(_ text: String) {
    guard tmTracing else { return }
    FileHandle.standardError.write(Data(("[3mf] " + text + "\n").utf8))
}

// MARK: - Little-endian binary helpers

private func tmU16(_ data: Data, _ offset: Int) -> UInt16? {
    guard offset >= 0, offset <= data.count - 2 else { return nil }
    return data.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) }
}

private func tmU32(_ data: Data, _ offset: Int) -> UInt32? {
    guard offset >= 0, offset <= data.count - 4 else { return nil }
    return data.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
}

private func tmU64(_ data: Data, _ offset: Int) -> UInt64? {
    guard offset >= 0, offset <= data.count - 8 else { return nil }
    return data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
}

private enum ThreeMFCrc32 {
    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { bytes in
            for byte in bytes {
                crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static let table: [UInt32] = (0..<256).map { value in
        var c = UInt32(value)
        for _ in 0..<8 { c = (c & 1) == 1 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1) }
        return c
    }
}

// MARK: - OPC / ZIP

private final class ThreeMFArchive {
    struct Entry {
        let name: String
        let key: String
        let flags: UInt16
        let method: UInt16
        let crc: UInt32
        let compressedSize: Int
        let uncompressedSize: Int
        let localOffset: Int
    }

    private let data: Data
    private let entries: [String: Entry]
    private var remaining = ThreeMFLimits.totalBytes
    private var readCount = 0

    init(data: Data) throws {
        self.data = data
        self.entries = try Self.readDirectory(data)
    }

    var count: Int { entries.count }

    /// Normalises an OPC part name / relationship target to an archive key.
    /// Returns nil for unsafe paths (absolute, `..`, empty components, backslashes, control characters).
    static func pathKey(_ raw: String) -> String? {
        var text = raw
        if let cut = text.firstIndex(where: { $0 == "#" || $0 == "?" }) { text = String(text[..<cut]) }
        while text.hasPrefix("/") { text.removeFirst() }
        guard !text.isEmpty, text.utf8.count <= ThreeMFLimits.nameBytes * 4 else { return nil }
        let decoded = text.removingPercentEncoding ?? text
        guard !decoded.isEmpty, decoded.utf8.count <= ThreeMFLimits.nameBytes * 4, !decoded.contains("\\") else { return nil }
        let parts = decoded.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        for scalar in decoded.unicodeScalars where scalar.value < 0x20 || scalar.value == 0x7F { return nil }
        return decoded.lowercased()
    }

    func contains(_ path: String) -> Bool {
        guard let key = Self.pathKey(path) else { return false }
        return entries[key] != nil
    }

    /// Reads and decompresses one part, charging the shared 256 MiB decompression budget.
    func read(_ path: String) throws -> Data {
        guard let key = Self.pathKey(path), let entry = entries[key] else { throw MeshError.malformed }
        try Task.checkCancellation()
        guard entry.method == 0 || entry.method == 8 else { throw MeshError.unsupported }
        guard entry.flags & 0x1 == 0 else { throw MeshError.unsupported } // encrypted
        guard entry.uncompressedSize >= 0, entry.uncompressedSize <= ThreeMFLimits.entryBytes else { throw MeshError.oversized }
        guard entry.uncompressedSize <= remaining else { throw MeshError.oversized }
        guard entry.localOffset >= 0, entry.localOffset <= data.count - 30 else { throw MeshError.malformed }
        guard tmU32(data, entry.localOffset) == 0x0403_4B50 else { throw MeshError.malformed }
        let nameLength = Int(tmU16(data, entry.localOffset + 26) ?? 0)
        let extraLength = Int(tmU16(data, entry.localOffset + 28) ?? 0)
        let start = entry.localOffset + 30 + nameLength + extraLength
        guard start >= 0, entry.compressedSize >= 0, entry.compressedSize <= data.count - start else { throw MeshError.malformed }
        let compressed = data.subdata(in: start..<(start + entry.compressedSize))
        var plain: Data
        if entry.method == 0 {
            guard compressed.count == entry.uncompressedSize else { throw MeshError.malformed }
            plain = compressed
        } else {
            guard !compressed.isEmpty else { throw MeshError.malformed }
            let expected = entry.uncompressedSize
            var buffer = Data(count: expected + 1)
            let decoded = buffer.withUnsafeMutableBytes { destination -> Int in
                compressed.withUnsafeBytes { source -> Int in
                    guard let dst = destination.bindMemory(to: UInt8.self).baseAddress,
                          let src = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(dst, destination.count, src, source.count, nil, COMPRESSION_ZLIB)
                }
            }
            guard decoded == expected else { throw MeshError.malformed }
            if expected > 0 { buffer.removeLast() }
            plain = buffer
        }
        guard ThreeMFCrc32.checksum(plain) == entry.crc else { throw MeshError.malformed }
        remaining -= plain.count
        readCount += 1
        try Task.checkCancellation()
        return plain
    }

    /// Slicer metadata is optional: unreadable or damaged auxiliary parts must never fail the model.
    func optionalData(_ path: String) -> Data? {
        guard contains(path) else { return nil }
        do { return try read(path) } catch { return nil }
    }

    private static func readDirectory(_ data: Data) throws -> [String: Entry] {
        guard data.count >= 22, let eocd = findEndOfCentralDirectory(data) else { throw MeshError.malformed }
        let disk = tmU16(data, eocd + 4) ?? 1
        let cdDisk = tmU16(data, eocd + 6) ?? 1
        guard disk == 0, cdDisk == 0 else { throw MeshError.malformed }
        var count = Int(tmU16(data, eocd + 10) ?? 0)
        var cdSize = Int(tmU32(data, eocd + 12) ?? 0)
        var cdOffset = Int(tmU32(data, eocd + 16) ?? 0)
        if count == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF {
            guard eocd >= 20, tmU32(data, eocd - 20) == 0x0706_4B50,
                  let locatorDisk = tmU32(data, eocd - 16), locatorDisk == 0,
                  let totalDisks = tmU32(data, eocd - 4), totalDisks == 1,
                  let rawOffset = tmU64(data, eocd - 12) else { throw MeshError.malformed }
            guard rawOffset <= UInt64(Int.max) else { throw MeshError.malformed }
            let offset = Int(rawOffset)
            guard offset >= 0, offset <= data.count - 56, tmU32(data, offset) == 0x0606_4B50,
                  let recordSize = tmU64(data, offset + 4), recordSize >= 44,
                  let total = tmU64(data, offset + 32), let size = tmU64(data, offset + 40),
                  let start = tmU64(data, offset + 48) else { throw MeshError.malformed }
            guard total <= UInt64(Int.max), size <= UInt64(Int.max), start <= UInt64(Int.max) else { throw MeshError.malformed }
            count = Int(total); cdSize = Int(size); cdOffset = Int(start)
        }
        guard count <= ThreeMFLimits.entries else { throw MeshError.oversized }
        guard cdOffset >= 0, cdSize >= 0, cdOffset <= eocd, cdSize <= eocd - cdOffset else { throw MeshError.malformed }
        var result = [String: Entry]()
        var position = cdOffset
        let directoryEnd = cdOffset + cdSize
        for index in 0..<count {
            if index % 256 == 0 { try Task.checkCancellation() }
            guard position >= 0, position <= data.count - 46, tmU32(data, position) == 0x0201_4B50 else { throw MeshError.malformed }
            let flags = tmU16(data, position + 8) ?? 0
            let method = tmU16(data, position + 10) ?? 0
            let crc = tmU32(data, position + 16) ?? 0
            let compressed32 = tmU32(data, position + 20) ?? 0
            let uncompressed32 = tmU32(data, position + 24) ?? 0
            let nameLength = Int(tmU16(data, position + 28) ?? 0)
            let extraLength = Int(tmU16(data, position + 30) ?? 0)
            let commentLength = Int(tmU16(data, position + 32) ?? 0)
            let diskStart = tmU16(data, position + 34) ?? 0
            let localOffset32 = tmU32(data, position + 42) ?? 0
            let nameStart = position + 46
            let extraStart = nameStart + nameLength
            let commentStart = extraStart + extraLength
            let next = commentStart + commentLength
            guard next <= data.count, next <= directoryEnd + 65536 else { throw MeshError.malformed }
            guard let name = String(data: data.subdata(in: nameStart..<extraStart), encoding: .utf8) else { throw MeshError.malformed }
            guard nameLength > 0, name.utf8.count <= ThreeMFLimits.nameBytes else { throw MeshError.malformed }
            var uncompressed = UInt64(uncompressed32)
            var compressed = UInt64(compressed32)
            var localOffset = UInt64(localOffset32)
            var diskNumber = UInt64(diskStart)
            // ZIP64 extended information extra field (0x0001) supplies the fields that are 0xFFFFFFFF.
            var extra = extraStart
            let extraEnd = extraStart + extraLength
            while extra + 4 <= extraEnd {
                let identifier = tmU16(data, extra) ?? 0
                let fieldSize = Int(tmU16(data, extra + 2) ?? 0)
                let fieldStart = extra + 4
                guard fieldStart <= extraEnd, fieldSize <= extraEnd - fieldStart else { throw MeshError.malformed }
                if identifier == 0x0001 {
                    var cursor = fieldStart
                    let fieldEnd = fieldStart + fieldSize
                    func nextValue() throws -> UInt64 {
                        guard cursor <= fieldEnd - 8, let value = tmU64(data, cursor) else { throw MeshError.malformed }
                        cursor += 8
                        return value
                    }
                    if uncompressed32 == 0xFFFF_FFFF { uncompressed = try nextValue() }
                    if compressed32 == 0xFFFF_FFFF { compressed = try nextValue() }
                    if localOffset32 == 0xFFFF_FFFF { localOffset = try nextValue() }
                    if diskStart == 0xFFFF { diskNumber = UInt64(tmU32(data, cursor) ?? 0); cursor += 4 }
                }
                extra = fieldStart + fieldSize
            }
            guard diskNumber == 0, uncompressed <= UInt64(Int.max), compressed <= UInt64(Int.max), localOffset <= UInt64(Int.max) else { throw MeshError.malformed }
            let isDirectory = name.hasSuffix("/")
            let checked = isDirectory ? String(name.dropLast()) : name
            guard !checked.isEmpty, !checked.hasPrefix("/"), !checked.contains("\\") else { throw MeshError.malformed }
            let components = checked.split(separator: "/", omittingEmptySubsequences: false)
            guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw MeshError.malformed }
            for scalar in checked.unicodeScalars where scalar.value < 0x20 || scalar.value == 0x7F { throw MeshError.malformed }
            if checked.count >= 2, checked[checked.index(after: checked.startIndex)] == ":" { throw MeshError.malformed }
            guard let key = Self.pathKey(checked) else { throw MeshError.malformed }
            position = next
            if isDirectory { continue }
            guard result[key] == nil else { throw MeshError.malformed } // duplicate part names are ambiguous
            guard Int(compressed) <= data.count, Int(uncompressed) <= ThreeMFLimits.entryBytes * 4 else { throw MeshError.malformed }
            result[key] = Entry(name: name, key: key, flags: flags, method: method, crc: crc,
                                compressedSize: Int(compressed), uncompressedSize: Int(uncompressed), localOffset: Int(localOffset))
        }
        guard position == directoryEnd else { throw MeshError.malformed }
        return result
    }

    private static func findEndOfCentralDirectory(_ data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let lowest = max(0, data.count - 22 - 65535)
        var offset = data.count - 22
        while offset >= lowest {
            if tmU32(data, offset) == 0x0605_4B50 {
                let comment = Int(tmU16(data, offset + 20) ?? 0)
                if offset + 22 + comment <= data.count { return offset }
            }
            offset -= 1
        }
        return nil
    }
}

// MARK: - Small XML helpers

private enum ThreeMFName {
    static func local(_ name: String) -> String {
        if let colon = name.lastIndex(of: ":") { return String(name[name.index(after: colon)...]) }
        return name
    }

    /// Attribute lookup by local name (core attributes are unprefixed, extension attributes carry a prefix).
    static func attribute(_ attributes: [String: String], _ localName: String) -> String? {
        if let value = attributes[localName] { return value }
        for (key, value) in attributes {
            if key.hasPrefix("xmlns") { continue }
            if let colon = key.lastIndex(of: ":"), key[key.index(after: colon)...] == localName { return value }
        }
        return nil
    }

    static func insensitiveAttribute(_ attributes: [String: String], _ localName: String) -> String? {
        let wanted = localName.lowercased()
        for (key, value) in attributes where local(key).lowercased() == wanted { return value }
        return nil
    }

    static func integer(_ text: String?) -> Int? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Int(trimmed), value >= 0 else { return nil }
        return value
    }

    static func number(_ text: String?) -> Float? {
        guard let text, let value = Float(text.trimmingCharacters(in: .whitespacesAndNewlines)), value.isFinite else { return nil }
        return value
    }
}

// MARK: - Affine transform (3MF 4x3 row-vector matrix)

private struct ThreeMFTransform {
    var matrix: simd_float4x4

    init(_ matrix: simd_float4x4) { self.matrix = matrix }

    static let identity = ThreeMFTransform(matrix_identity_float4x4)

    static func scale(_ factor: Float) -> ThreeMFTransform {
        ThreeMFTransform(simd_float4x4(columns: (SIMD4(factor, 0, 0, 0), SIMD4(0, factor, 0, 0), SIMD4(0, 0, factor, 0), SIMD4(0, 0, 0, 1))))
    }

    /// Parses `m00 m01 m02 m10 m11 m12 m20 m21 m22 m30 m31 m32`.
    static func parse(_ text: String?) throws -> ThreeMFTransform {
        guard let text else { return .identity }
        let fields = text.split(whereSeparator: \.isWhitespace)
        guard fields.count == 12 else { throw MeshError.malformed }
        var values = [Float](); values.reserveCapacity(12)
        for field in fields {
            guard let value = Float(field), value.isFinite else { throw MeshError.malformed }
            values.append(value)
        }
        let matrix = simd_float4x4(columns: (
            SIMD4(values[0], values[1], values[2], 0),
            SIMD4(values[3], values[4], values[5], 0),
            SIMD4(values[6], values[7], values[8], 0),
            SIMD4(values[9], values[10], values[11], 1)
        ))
        return ThreeMFTransform(matrix)
    }

    func applying(_ point: Point) -> Point {
        let result = matrix * SIMD4<Float>(point, 1)
        return Point(result.x, result.y, result.z)
    }

    var determinant: Float {
        let c = matrix.columns
        let linear = simd_float3x3(columns: (SIMD3(c.0.x, c.0.y, c.0.z), SIMD3(c.1.x, c.1.y, c.1.z), SIMD3(c.2.x, c.2.y, c.2.z)))
        return simd_determinant(linear)
    }

    static func * (left: ThreeMFTransform, right: ThreeMFTransform) -> ThreeMFTransform {
        ThreeMFTransform(simd_mul(left.matrix, right.matrix))
    }
}

// MARK: - Parsed model structures

private struct ThreeMFTriangle {
    var v1: Int32
    var v2: Int32
    var v3: Int32
    var pid: Int32 = -1
    var p1: Int32 = -1
    var paint: String?
}

private struct ThreeMFComponent {
    var objectID: Int
    var transform: ThreeMFTransform
    var path: String?
}

private struct ThreeMFObject {
    var id: Int
    var type: String = "model"
    var name: String?
    var vertices: [Point] = []
    var triangles: [ThreeMFTriangle] = []
    var components: [ThreeMFComponent] = []
    var pid: Int? = nil
    var pindex: Int? = nil
}

private struct ThreeMFBuildItem {
    var objectID: Int
    var transform: ThreeMFTransform
    var path: String?
    var printable: Bool
}

private struct ThreeMFModel {
    var path: String
    var unitScale: Float
    var objects: [Int: ThreeMFObject] = [:]
    var colours: [Int: [Point?]] = [:]
    var build: [ThreeMFBuildItem] = []
    var sawBuild = false
}

private struct ThreeMFProperty {
    var pid: Int
    var index: Int
}

private final class ThreeMFBudget {
    var vertices = ThreeMFLimits.vertices
    var triangles = ThreeMFLimits.triangleDefinitions
    var objects = ThreeMFLimits.objects
}

// MARK: - Model XML parser

private final class ThreeMFModelParser: NSObject, XMLParserDelegate {
    private let isRoot: Bool
    private let path: String
    private let budget: ThreeMFBudget
    private var stack: [String] = []
    private var prefixes: [String: String] = [:]
    private var currentObject: ThreeMFObject?
    private var currentObjectID: Int?
    private var collectingColours: [Point?]?
    private var collectingColourID: Int?
    private var elementCount = 0
    private var sawModel = false
    private var failure: Error?
    private var reportedFailure = false
    private(set) var model: ThreeMFModel

    private static let supportedNamespaces: Set<String> = [
        "http://schemas.microsoft.com/3dmanufacturing/core/2015/02",
        "http://schemas.microsoft.com/3dmanufacturing/production/2015/06",
        "http://schemas.microsoft.com/3dmanufacturing/material/2015/02",
    ]

    init(isRoot: Bool, path: String, budget: ThreeMFBudget) {
        self.isRoot = isRoot
        self.path = path
        self.budget = budget
        self.model = ThreeMFModel(path: path, unitScale: 1)
    }

    func parse(_ data: Data) throws -> ThreeMFModel {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        let ok = parser.parse()
        if let failure { throw failure }
        guard ok else { throw MeshError.malformed }
        guard sawModel else { throw MeshError.malformed }
        if isRoot {
            guard model.sawBuild, !model.build.isEmpty else { throw MeshError.malformed }
        }
        return model
    }

    private func fail(_ error: Error, _ parser: XMLParser) {
        if failure == nil { failure = error }
        parser.abortParsing()
    }

    private func tick(_ parser: XMLParser) -> Bool {
        elementCount += 1
        if elementCount > ThreeMFLimits.elements { fail(MeshError.oversized, parser); return false }
        if elementCount % 1024 == 0 {
            do { try Task.checkCancellation() } catch { fail(error, parser); return false }
        }
        return true
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = ThreeMFName.local(elementName)
        guard tick(parser) else { return }
        stack.append(local)
        let depth = stack.count
        do {
            if depth == 1 && local == "model" {
                sawModel = true
                for (key, value) in attributeDict {
                    if key == "xmlns" { prefixes[""] = value }
                    else if key.hasPrefix("xmlns:") { prefixes[String(key.dropFirst(6))] = value }
                }
                let unit = (ThreeMFName.attribute(attributeDict, "unit") ?? "millimeter").lowercased()
                switch unit {
                case "micron": model.unitScale = 0.001
                case "millimeter": model.unitScale = 1
                case "centimeter": model.unitScale = 10
                case "inch": model.unitScale = 25.4
                case "foot": model.unitScale = 304.8
                case "meter": model.unitScale = 1000
                default: throw MeshError.malformed
                }
                if let required = ThreeMFName.attribute(attributeDict, "requiredextensions") {
                    for token in required.split(whereSeparator: \.isWhitespace) {
                        let name = String(token)
                        let uri = prefixes[name] ?? (name.contains("://") ? name : nil)
                        guard let uri, Self.supportedNamespaces.contains(uri) else { throw MeshError.unsupported }
                    }
                }
            } else if depth == 3 && stack[1] == "resources" && local == "object" {
                guard let id = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "id")), id > 0 else { throw MeshError.malformed }
                guard model.objects[id] == nil, currentObject == nil else { throw MeshError.malformed }
                guard budget.objects > 0 else { throw MeshError.oversized }
                budget.objects -= 1
                var object = ThreeMFObject(id: id, name: ThreeMFName.attribute(attributeDict, "name"))
                object.type = ThreeMFName.attribute(attributeDict, "type") ?? "model"
                if let pidText = ThreeMFName.attribute(attributeDict, "pid") {
                    guard let pid = ThreeMFName.integer(pidText) else { throw MeshError.malformed }
                    object.pid = pid
                }
                if let pindexText = ThreeMFName.attribute(attributeDict, "pindex") {
                    guard let pindex = ThreeMFName.integer(pindexText) else { throw MeshError.malformed }
                    object.pindex = pindex
                }
                if object.pindex != nil && object.pid == nil { throw MeshError.malformed }
                currentObject = object
                currentObjectID = id
            } else if depth == 6, var object = currentObject, stack[1] == "resources", stack[2] == "object", stack[3] == "mesh" {
                if local == "vertex" && stack[4] == "vertices" {
                    guard budget.vertices > 0 else { throw MeshError.oversized }
                    guard let x = ThreeMFName.number(ThreeMFName.attribute(attributeDict, "x")),
                          let y = ThreeMFName.number(ThreeMFName.attribute(attributeDict, "y")),
                          let z = ThreeMFName.number(ThreeMFName.attribute(attributeDict, "z")) else { throw MeshError.malformed }
                    budget.vertices -= 1
                    object.vertices.append(Point(x, y, z))
                    currentObject = object
                } else if local == "triangle" && stack[4] == "triangles" {
                    guard budget.triangles > 0 else { throw MeshError.oversized }
                    guard let v1 = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "v1")),
                          let v2 = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "v2")),
                          let v3 = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "v3")),
                          v1 < Int(Int32.max), v2 < Int(Int32.max), v3 < Int(Int32.max) else { throw MeshError.malformed }
                    var triangle = ThreeMFTriangle(v1: Int32(v1), v2: Int32(v2), v3: Int32(v3), paint: nil)
                    if let pidText = ThreeMFName.attribute(attributeDict, "pid") {
                        guard let pid = ThreeMFName.integer(pidText), pid < Int(Int32.max) else { throw MeshError.malformed }
                        triangle.pid = Int32(pid)
                    }
                    if let p1Text = ThreeMFName.attribute(attributeDict, "p1") {
                        guard let p1 = ThreeMFName.integer(p1Text), p1 < Int(Int32.max) else { throw MeshError.malformed }
                        triangle.p1 = Int32(p1)
                    }
                    let paint = ThreeMFName.attribute(attributeDict, "paint_color") ?? ThreeMFName.attribute(attributeDict, "mmu_segmentation")
                    if let paint, !paint.isEmpty { triangle.paint = paint }
                    budget.triangles -= 1
                    object.triangles.append(triangle)
                    currentObject = object
                }
            } else if depth == 5, var object = currentObject, local == "component", stack[3] == "components" {
                guard let id = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "objectid")), id > 0 else { throw MeshError.malformed }
                let transform = try ThreeMFTransform.parse(ThreeMFName.attribute(attributeDict, "transform"))
                let componentPath = ThreeMFName.attribute(attributeDict, "path")
                if componentPath != nil && !isRoot { throw MeshError.malformed }
                object.components.append(ThreeMFComponent(objectID: id, transform: transform, path: componentPath))
                currentObject = object
            } else if depth == 3 && stack[1] == "resources" && local == "basematerials" {
                guard let id = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "id")), id > 0 else { throw MeshError.malformed }
                guard model.colours[id] == nil, collectingColours == nil else { throw MeshError.malformed }
                collectingColours = []
                collectingColourID = id
            } else if depth == 4, collectingColours != nil, local == "base", stack[2] == "basematerials" {
                collectingColours?.append(tmColor(ThreeMFName.attribute(attributeDict, "displaycolor")))
            } else if depth == 3 && stack[1] == "resources" && local == "colorgroup" {
                guard let id = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "id")), id > 0 else { throw MeshError.malformed }
                guard model.colours[id] == nil, collectingColours == nil else { throw MeshError.malformed }
                collectingColours = []
                collectingColourID = id
            } else if depth == 4, collectingColours != nil, local == "color", stack[2] == "colorgroup" {
                collectingColours?.append(tmColor(ThreeMFName.attribute(attributeDict, "color")))
            } else if depth == 2 && local == "build" {
                model.sawBuild = true
            } else if depth == 3 && local == "item", stack[1] == "build" {
                guard let id = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "objectid")), id > 0 else { throw MeshError.malformed }
                guard model.build.count < ThreeMFLimits.buildItems else { throw MeshError.oversized }
                let transform = try ThreeMFTransform.parse(ThreeMFName.attribute(attributeDict, "transform"))
                let printable = (ThreeMFName.attribute(attributeDict, "printable") ?? "1") != "0"
                model.build.append(ThreeMFBuildItem(objectID: id, transform: transform, path: ThreeMFName.attribute(attributeDict, "path"), printable: printable))
            }
        } catch {
            fail(error, parser)
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = ThreeMFName.local(elementName)
        if local == "object", let object = currentObject {
            for triangle in object.triangles {
                let count = object.vertices.count
                guard Int(triangle.v1) < count, Int(triangle.v2) < count, Int(triangle.v3) < count else { fail(MeshError.malformed, parser); return }
            }
            model.objects[object.id] = object
            currentObject = nil
            currentObjectID = nil
        } else if local == "basematerials" || local == "colorgroup", let id = collectingColourID {
            model.colours[id] = collectingColours ?? []
            collectingColours = nil
            collectingColourID = nil
        }
        if !stack.isEmpty { stack.removeLast() }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if failure == nil { failure = MeshError.malformed }
    }
}

/// Parses `#RRGGBB[AA]` sRGB values. Alpha is ignored (the preview is opaque).
private func tmColor(_ text: String?) -> Point? {
    guard var value = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
    if value.hasPrefix("#") { value.removeFirst() }
    guard value.count == 6 || value.count == 8, let number = UInt32(value, radix: 16) else { return nil }
    if value.count == 6 {
        return Point(Float((number >> 16) & 0xFF) / 255, Float((number >> 8) & 0xFF) / 255, Float(number & 0xFF) / 255)
    }
    return Point(Float((number >> 24) & 0xFF) / 255, Float((number >> 16) & 0xFF) / 255, Float((number >> 8) & 0xFF) / 255)
}

// MARK: - Relationships

private final class ThreeMFRelsParser: NSObject, XMLParserDelegate {
    var target: String?

    func parse(_ data: Data) -> String? {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        _ = parser.parse()
        return target
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard ThreeMFName.local(elementName) == "Relationship", target == nil else { return }
        guard let type = ThreeMFName.insensitiveAttribute(attributeDict, "Type") else { return }
        guard type == "http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel" || type.hasSuffix("/3dmodel") else { return }
        if let target = ThreeMFName.insensitiveAttribute(attributeDict, "Target") { self.target = target }
    }
}

// MARK: - Slicer project colour hints

private struct ThreeMFVolumeRange {
    var first: Int
    var last: Int
    var extruder: Int?
}

private struct ThreeMFSettings {
    var filamentColours: [Point] = []
    var objectExtruders: [Int: Int] = [:]
    var partExtruders: [Int: Int] = [:]
    var volumeExtruders: [Int: [ThreeMFVolumeRange]] = [:]
    var objectVolumeExtruders: [Int: Int] = [:]
}

/// Bambu Studio / OrcaSlicer `Metadata/model_settings.config`.
private final class ThreeMFModelSettingsParser: NSObject, XMLParserDelegate {
    private var stack: [String] = []
    private var currentObject: Int?
    private var currentPart: Int?
    var objectExtruders: [Int: Int] = [:]
    var partExtruders: [Int: Int] = [:]

    func parse(_ data: Data) {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = self
        _ = parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = ThreeMFName.local(elementName)
        stack.append(local)
        if local == "object" {
            currentObject = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "id"))
            currentPart = nil
        } else if local == "part" {
            currentPart = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "id"))
        } else if local == "metadata", ThreeMFName.attribute(attributeDict, "key") == "extruder",
                  let value = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "value")), value > 0 {
            if let part = currentPart { partExtruders[part] = value }
            else if let object = currentObject { objectExtruders[object] = value }
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = ThreeMFName.local(elementName)
        if local == "part" { currentPart = nil }
        else if local == "object" { currentObject = nil; currentPart = nil }
        if !stack.isEmpty { stack.removeLast() }
    }
}

/// PrusaSlicer `Metadata/Slic3r_PE_model.config`: per-object and per-volume extruder ranges.
private final class ThreeMFPrusaModelConfigParser: NSObject, XMLParserDelegate {
    private var currentObject: Int?
    private var currentVolume: ThreeMFVolumeRange?
    private var currentVolumeObject: Int?
    var objectExtruders: [Int: Int] = [:]
    var volumeExtruders: [Int: [ThreeMFVolumeRange]] = [:]

    func parse(_ data: Data) {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.delegate = self
        _ = parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let local = ThreeMFName.local(elementName)
        if local == "object" {
            currentObject = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "id"))
        } else if local == "volume", let currentObject {
            guard let first = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "firstid")),
                  let last = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "lastid")), last >= first else { return }
            currentVolume = ThreeMFVolumeRange(first: first, last: last, extruder: nil)
            currentVolumeObject = currentObject
        } else if local == "metadata", let key = ThreeMFName.attribute(attributeDict, "key"),
                  key == "extruder", let value = ThreeMFName.integer(ThreeMFName.attribute(attributeDict, "value")), value > 0 {
            if var volume = currentVolume {
                volume.extruder = value
                currentVolume = volume
            } else if let object = currentObject {
                objectExtruders[object] = value
            }
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let local = ThreeMFName.local(elementName)
        if local == "volume", let volume = currentVolume, let object = currentVolumeObject {
            volumeExtruders[object, default: []].append(volume)
            currentVolume = nil
            currentVolumeObject = nil
        } else if local == "object" {
            currentObject = nil
        }
    }
}

private enum ThreeMFSettingsReader {
    /// Bambu Studio / OrcaSlicer `Metadata/project_settings.config` JSON.
    static func filamentColours(fromJSON data: Data) -> [Point] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = root["filament_colour"] else { return [] }
        return colours(from: raw)
    }

    static func colours(from raw: Any) -> [Point] {
        if let list = raw as? [Any] { return list.compactMap { tmColor($0 as? String) } }
        if let text = raw as? String {
            return text.split(separator: ";", omittingEmptySubsequences: true).compactMap { tmColor(String($0)) }
        }
        return []
    }

    /// PrusaSlicer `Metadata/Slic3r_PE.config` text: `; filament_colour = #FF0000;#00FF00;...`.
    static func pruneConfig(_ data: Data) -> (filament: [Point], extruder: [Point]) {
        guard let text = String(data: data, encoding: .utf8) else { return ([], []) }
        var filament: [Point] = []
        var extruder: [Point] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix(";") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if key == "filament_colour" { filament = colours(from: value) }
            else if key == "extruder_colour" { extruder = colours(from: value) }
        }
        return (filament, extruder)
    }
}

// MARK: - Triangle paint bit stream (TriangleSelector)

/// Decodes the hex paint streams used by BambuStudio `paint_color` and PrusaSlicer
/// `slic3rpe:mmu_segmentation`. Characters are nibbles read from the right end; bits inside a
/// nibble are read least-significant first. Returns the chosen 1-based filament state (0 = none),
/// or nil for an invalid stream.
enum ThreeMFPaint {
    static func state(from text: String) -> Int? {
        guard !text.isEmpty, text.utf8.count <= 1_000_000 else { return nil }
        if text.utf8.count == 1 {
            guard let value = hexValue(text.utf8.first ?? 0), value & 0b11 == 0, (value & 0b1100) != 0b1100 else {
                return decode(text)
            }
            return value >> 2
        }
        return decode(text)
    }

    private static func decode(_ text: String) -> Int? {
        var nibbles: [Int] = []
        nibbles.reserveCapacity(text.count)
        for byte in Array(text.utf8.reversed()) {
            guard let value = hexValue(byte) else { return nil }
            nibbles.append(value)
        }
        var index = 0
        var counts: [Int: Int] = [:]
        var order: [Int] = []
        var nodes = 0

        func readNode(_ depth: Int) -> Bool {
            if depth > 64 || nodes > 8192 { return false }
            guard index < nibbles.count else { return false }
            let code = nibbles[index]; index += 1
            let sides = code & 0b11
            if sides == 0 {
                let state: Int
                if code & 0b1100 == 0b1100 {
                    var steps = 0
                    while true {
                        guard index < nibbles.count, steps <= 100_000 else { return false }
                        let next = nibbles[index]; index += 1
                        if next == 0b1111 { steps += 1 } else { state = next + 15 * steps + 3; break }
                    }
                } else {
                    state = code >> 2
                }
                if counts[state] == nil { order.append(state) }
                counts[state, default: 0] += 1
                return true
            }
            let special = code >> 2
            if special > 2 { return false }
            if sides == 3 && special != 0 { return false }
            nodes += 1
            for _ in 0...sides { if !readNode(depth + 1) { return false } }
            return true
        }

        guard readNode(0), index == nibbles.count, !order.isEmpty else { return nil }
        var best = order[0]
        var bestCount = counts[best] ?? 0
        for state in order.dropFirst() {
            let count = counts[state] ?? 0
            if count > bestCount { best = state; bestCount = count }
        }
        return best
    }

    private static func hexValue(_ byte: UInt8) -> Int? {
        switch byte {
        case 48...57: return Int(byte - 48)
        case 65...70: return Int(byte - 55)
        default: return nil
        }
    }
}

// MARK: - Reader

private final class ThreeMFReader {
    private let archive: ThreeMFArchive
    private let budget = ThreeMFBudget()
    private var models: [String: ThreeMFModel] = [:]
    private var rootPath = ""
    private var root: ThreeMFModel?
    private var settings = ThreeMFSettings()
    private var output = Triangles()
    private var visits = 0
    private var visiting = Set<String>()

    init(data: Data) throws {
        archive = try ThreeMFArchive(data: data)
    }

    func decode() throws -> Triangles {
        tmTrace("reader start")
        rootPath = try findRootModelPath()
        tmTrace("root path \(rootPath)")
        do {
            let model = try loadModel(rootPath, isRoot: true)
            tmTrace("root parsed objects=\(model.objects.count) build=\(model.build.count)")
            root = model
            loadSettings()
            tmTrace("settings colours=\(settings.filamentColours.count)")
            try flatten()
            tmTrace("flattened \(output.positions.count / 3) triangles")
        } catch { tmTrace("FAILED \(error)"); throw error }
        guard !output.positions.isEmpty else { tmTrace("no triangles"); throw MeshError.malformed }
        return output
    }

    private func findRootModelPath() throws -> String {
        if let rels = archive.optionalData("_rels/.rels"), let target = ThreeMFRelsParser().parse(rels),
           let key = ThreeMFArchive.pathKey(target), archive.contains(target) {
            return key
        }
        let fallback = "3D/3dmodel.model"
        if archive.contains(fallback) { return ThreeMFArchive.pathKey(fallback)! }
        throw MeshError.malformed
    }

    private func loadModel(_ path: String, isRoot: Bool) throws -> ThreeMFModel {
        if let cached = models[path] { return cached }
        let data = try archive.read(path)
        let parser = ThreeMFModelParser(isRoot: isRoot, path: path, budget: budget)
        let model = try parser.parse(data)
        models[path] = model
        try Task.checkCancellation()
        return model
    }

    private func model(at path: String) throws -> ThreeMFModel {
        guard let key = ThreeMFArchive.pathKey(path), archive.contains(path) else { throw MeshError.malformed }
        return try loadModel(key, isRoot: key == rootPath)
    }

    private func loadSettings() {
        if let json = archive.optionalData("Metadata/project_settings.config") {
            settings.filamentColours = ThreeMFSettingsReader.filamentColours(fromJSON: json)
        }
        if settings.filamentColours.isEmpty, let text = archive.optionalData("Metadata/Slic3r_PE.config") {
            let colours = ThreeMFSettingsReader.pruneConfig(text)
            settings.filamentColours = colours.filament.isEmpty ? colours.extruder : colours.filament
        }
        if let data = archive.optionalData("Metadata/model_settings.config") {
            let parser = ThreeMFModelSettingsParser()
            parser.parse(data)
            settings.objectExtruders = parser.objectExtruders
            settings.partExtruders = parser.partExtruders
        }
        if let data = archive.optionalData("Metadata/Slic3r_PE_model.config") {
            let parser = ThreeMFPrusaModelConfigParser()
            parser.parse(data)
            settings.volumeExtruders = parser.volumeExtruders
            settings.objectVolumeExtruders = parser.objectExtruders
        }
    }

    private func flatten() throws {
        guard let root else { throw MeshError.malformed }
        for item in root.build {
            try Task.checkCancellation()
            let model: ThreeMFModel
            if let path = item.path {
                guard let key = ThreeMFArchive.pathKey(path), archive.contains(path) else { throw MeshError.malformed }
                model = try loadModel(key, isRoot: key == rootPath)
            } else {
                model = root
            }
            guard model.objects[item.objectID] != nil else { throw MeshError.malformed }
            let transform = ThreeMFTransform.scale(model.unitScale) * item.transform
            try visit(model: model, objectID: item.objectID, transform: transform, inherited: nil, inheritedExtruder: nil, depth: 0)
        }
    }

    private func visit(model: ThreeMFModel, objectID: Int, transform: ThreeMFTransform,
                       inherited: ThreeMFProperty?, inheritedExtruder: Int?, depth: Int) throws {
        guard depth <= ThreeMFLimits.objectDepth else { throw MeshError.oversized }
        visits += 1
        guard visits <= ThreeMFLimits.visits else { throw MeshError.oversized }
        try Task.checkCancellation()
        guard let object = model.objects[objectID] else { throw MeshError.malformed }
        let key = model.path + "#" + String(objectID)
        guard visiting.insert(key).inserted else { throw MeshError.malformed }
        defer { visiting.remove(key) }

        let effectiveExtruder = settings.partExtruders[objectID] ?? settings.objectExtruders[objectID] ?? inheritedExtruder
        var effectiveDefault = inherited
        if let pid = object.pid {
            effectiveDefault = ThreeMFProperty(pid: pid, index: object.pindex ?? 0)
        }

        if !object.triangles.isEmpty {
            let vertices = object.vertices
            let flip = transform.determinant < 0
            let colours = model.colours
            let volumeRanges = settings.volumeExtruders[objectID]
            let objectVolumeExtruder = settings.objectVolumeExtruders[objectID]
            for (index, triangle) in object.triangles.enumerated() {
                if index & 1023 == 0 { try Task.checkCancellation() }
                let a = transform.applying(vertices[Int(triangle.v1)])
                let b = transform.applying(vertices[Int(triangle.v2)])
                let c = transform.applying(vertices[Int(triangle.v3)])
                let colour = triangleColour(triangle, index: index, object: object,
                                            modelColours: colours, defaultProperty: effectiveDefault,
                                            extruder: effectiveExtruder, volumeRanges: volumeRanges,
                                            objectVolumeExtruder: objectVolumeExtruder)
                if flip { try output.add(a, c, b, color: colour) } else { try output.add(a, b, c, color: colour) }
            }
        }

        for component in object.components {
            try Task.checkCancellation()
            let child: ThreeMFModel
            if let path = component.path {
                guard let key = ThreeMFArchive.pathKey(path), archive.contains(path) else { throw MeshError.malformed }
                child = try loadModel(key, isRoot: key == rootPath)
            } else {
                child = model
            }
            guard child.objects[component.objectID] != nil else { throw MeshError.malformed }
            let next = transform * component.transform * ThreeMFTransform.scale(child.unitScale)
            try visit(model: child, objectID: component.objectID, transform: next,
                      inherited: effectiveDefault, inheritedExtruder: effectiveExtruder, depth: depth + 1)
        }
    }

    private func triangleColour(_ triangle: ThreeMFTriangle, index: Int, object: ThreeMFObject,
                                modelColours: [Int: [Point?]], defaultProperty: ThreeMFProperty?,
                                extruder: Int?, volumeRanges: [ThreeMFVolumeRange]?,
                                objectVolumeExtruder: Int?) -> Point? {
        // 1. Explicit triangle-level Core property.
        if triangle.pid >= 0 || triangle.p1 >= 0 {
            let pid = triangle.pid >= 0 ? Int(triangle.pid) : defaultProperty?.pid
            let pindex = triangle.p1 >= 0 ? Int(triangle.p1) : (defaultProperty?.index ?? 0)
            if let pid, let group = modelColours[pid], pindex >= 0, pindex < group.count, let colour = group[pindex] {
                return colour
            }
        }
        // 2. Slicer paint streams (BambuStudio / OrcaSlicer / PrusaSlicer): 1-based filament id.
        if let paint = triangle.paint, let state = ThreeMFPaint.state(from: paint), state >= 1,
           state <= settings.filamentColours.count {
            return settings.filamentColours[state - 1]
        }
        // 3. Object-level (or component-inherited) Core property.
        if let defaultProperty, let group = modelColours[defaultProperty.pid],
           defaultProperty.index >= 0, defaultProperty.index < group.count, let colour = group[defaultProperty.index] {
            return colour
        }
        // 4. PrusaSlicer per-volume extruder for this triangle range.
        if let volumeRanges {
            for range in volumeRanges where index >= range.first && index <= range.last {
                if let ex = range.extruder, ex >= 1, ex <= settings.filamentColours.count {
                    return settings.filamentColours[ex - 1]
                }
                break
            }
        }
        // 5. Per-object / per-part extruder from slicer project config.
        if let extruder, extruder >= 1, extruder <= settings.filamentColours.count {
            return settings.filamentColours[extruder - 1]
        }
        if let objectVolumeExtruder, objectVolumeExtruder >= 1, objectVolumeExtruder <= settings.filamentColours.count {
            return settings.filamentColours[objectVolumeExtruder - 1]
        }
        return nil
    }
}
