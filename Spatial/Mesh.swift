import Foundation
import simd

// Optional metadata shared across the host and module's Objective-C boundary.
@objc(OrbitResourceListing) protocol ResourceListing {
    var loadedResources: [String] { get }
}

enum MeshError: LocalizedError {
    case malformed, oversized, unsupported, unsupportedExtension
    var errorDescription: String? {
        switch self {
        case .malformed: "模型没有有效的三角面，或文件已损坏。"
        case .oversized: "模型超出本地预览的资源限制。"
        case .unsupported: "当前未安装此格式的解析器。"
        case .unsupportedExtension: "此模型使用了当前不支持的扩展。"
        }
    }
}

typealias Point = SIMD3<Float>

struct Triangles {
    private(set) var positions = [Point]()
    private(set) var normals = [Point]()
    /// sRGB vertex colors, one per vertex. Meaningful only when `hasColors` is true.
    private(set) var colors = [Point]()
    var hasColors: Bool { !colors.isEmpty }
    static let limit = 1_000_000
    /// The previous single-material appearance, used for triangles without an assigned color.
    static let defaultColor = Point(0.91, 0.89, 0.84)

    /// Adds one triangle. Pass a 0...1 sRGB color to opt into per-triangle colors.
    mutating func add(_ a: Point, _ b: Point, _ c: Point, color: Point? = nil) throws {
        guard positions.count < Self.limit * 3 else { throw MeshError.oversized }
        let cross = simd_cross(b - a, c - a)
        let length = simd_length(cross)
        guard length.isFinite else { throw MeshError.malformed }
        guard length > 0 else { return }
        let n = cross / length
        if color != nil || hasColors {
            if colors.isEmpty {
                colors = Array(repeating: Self.defaultColor, count: positions.count)
            }
            let value = color ?? Self.defaultColor
            colors.append(value); colors.append(value); colors.append(value)
        }
        positions.append(a); positions.append(b); positions.append(c)
        normals.append(n); normals.append(n); normals.append(n)
    }

    static func decode(_ data: Data, format: String) throws -> Self {
        var result = Self()
        if format == "stl", data.count >= 84 {
            let count = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 80, as: UInt32.self).littleEndian) }
            if data.count == 84 + count * 50 {
                guard count <= limit else { throw MeshError.oversized }
                try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                    func point(_ offset: Int) -> Point {
                        func value(_ i: Int) -> Float {
                            Float(bitPattern: bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self).littleEndian)
                        }
                        return Point(value(offset), value(offset + 4), value(offset + 8))
                    }
                    for i in 0..<count {
                        if i % 4096 == 0 { try Task.checkCancellation() }
                        let start = 96 + 50 * i
                        try result.add(point(start), point(start + 12), point(start + 24))
                    }
                }
                guard !result.positions.isEmpty else { throw MeshError.malformed }
                return result
            }
        }
        guard let text = String(data: data, encoding: .utf8) else { throw MeshError.malformed }
        var remaining = text[...]
        func next() throws -> [Substring] {
            while !remaining.isEmpty {
                let end = remaining.firstIndex(where: \.isNewline) ?? remaining.endIndex
                let line = remaining[..<end]
                remaining = remaining[end...].dropFirst()
                guard line.utf8.count < 65536 else { throw MeshError.oversized }
                try Task.checkCancellation()
                let fields = line.prefix { $0 != "#" }.split(maxSplits: 4096, whereSeparator: \.isWhitespace)
                if !fields.isEmpty { return fields }
            }
            return []
        }
        func point(_ fields: [Substring], _ index: Int) throws -> Point {
            guard fields.count >= index + 3, let x = Float(fields[index]),
                  let y = Float(fields[index+1]), let z = Float(fields[index+2]),
                  x.isFinite, y.isFinite, z.isFinite else { throw MeshError.malformed }
            return Point(x,y,z)
        }
        switch format {
        case "stl":
            var vertices = [Point]()
            while true {
                let fields = try next()
                if fields.isEmpty { break }
                if fields[0].lowercased() == "vertex" {
                    vertices.append(try point(fields, 1))
                    if vertices.count == 3 {
                        try result.add(vertices[0],vertices[1],vertices[2])
                        vertices.removeAll(keepingCapacity: true)
                    }
                }
            }
            guard vertices.isEmpty else { throw MeshError.malformed }
        case "obj":
            var vertices = [Point]()
            while true {
                let fields = try next()
                if fields.isEmpty { break }
                if fields[0] == "v" {
                    guard vertices.count < limit * 3 else { throw MeshError.oversized }
                    vertices.append(try point(fields, 1))
                } else if fields[0] == "f" {
                    guard (4...4096).contains(fields.count) else { throw MeshError.malformed }
                    func vertex(_ i: Int) throws -> Point {
                        guard let raw = Int(fields[i].prefix { $0 != "/" }), raw != 0 else { throw MeshError.malformed }
                        let index = raw < 0 ? vertices.count + raw : raw - 1
                        guard vertices.indices.contains(index) else { throw MeshError.malformed }
                        return vertices[index]
                    }
                    for i in 2..<(fields.count - 1) { try result.add(vertex(1),vertex(i),vertex(i+1)) }
                }
            }
        case "off", "ply":
            var header = try next()
            if format == "ply" {
                guard header.first == "ply", try next().prefix(2).elementsEqual(["format","ascii"]) else {
                    throw MeshError.malformed
                }
                var counts = [Substring]()
                var axes = [Substring]()
                while true {
                    let row = try next()
                    guard let key = row.first else { throw MeshError.malformed }
                    if key == "end_header" { break }
                    if key == "element" {
                        guard row.count == 3, counts.count < 2,
                              row[1] == (counts.isEmpty ? "vertex" : "face") else { throw MeshError.malformed }
                        counts.append(row[2])
                    } else if key == "property", counts.count == 1, axes.count < 3, let axis = row.last {
                        axes.append(axis)
                    }
                }
                guard axes == ["x","y","z"] else { throw MeshError.malformed }
                header = counts
            } else {
                guard header.first == "OFF" else { throw MeshError.malformed }
                header.removeFirst()
                if header.isEmpty { header = try next() }
            }
            guard header.count >= 2, let n = Int(header[0]), let f = Int(header[1]),
                  (3...limit*3).contains(n), (1...limit).contains(f) else { throw MeshError.malformed }
            var vertices = [Point]()
            for _ in 0..<n { vertices.append(try point(next(), 0)) }
            for _ in 0..<f {
                let fields = try next()
                guard let first = fields.first, let count = Int(first), (3...4095).contains(count),
                      fields.count > count else { throw MeshError.malformed }
                func vertex(_ i: Int) throws -> Point {
                    guard let index = Int(fields[i]), vertices.indices.contains(index) else { throw MeshError.malformed }
                    return vertices[index]
                }
                for i in 2..<count { try result.add(vertex(1),vertex(i),vertex(i+1)) }
            }
        default: throw MeshError.unsupported
        }
        guard !result.positions.isEmpty else { throw MeshError.malformed }
        return result
    }
}
