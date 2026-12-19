import Foundation
import SceneKit

/// Checks for CAD original colors read through OCCT XCAF.
/// Reads fixture files that live in Tests/ and inspects the SceneKit geometry sources,
/// including the linearized vertex color source produced by `Triangles.node()`.
enum CADColorChecks {
    struct Point { let x: Float; let y: Float; let z: Float }

    static func run(in directory: URL) throws {
        try assemblyColors()
        try faceColors()
        try assemblyFaceColors()
        try colorlessModels()
        print("OK cad colors")
    }

    private static func geometry(_ file: String) throws -> SCNGeometry {
        let url = URL(fileURLWithPath: "Tests/" + file)
        let model = try SpatialScene(url: url)
        let node = model.scene.rootNode.childNodes[0]
        guard let geometry = node.childNodes[0].geometry else { throw MeshError.malformed }
        return geometry
    }

    private static func vectors(_ source: SCNGeometrySource) -> [Point] {
        let count = source.vectorCount
        let stride = source.dataStride
        let offset = source.dataOffset
        return source.data.withUnsafeBytes { bytes in
            (0..<count).map { i in
                let base = offset + i * stride
                return Point(x: bytes.loadUnaligned(fromByteOffset: base, as: Float.self),
                             y: bytes.loadUnaligned(fromByteOffset: base + 4, as: Float.self),
                             z: bytes.loadUnaligned(fromByteOffset: base + 8, as: Float.self))
            }
        }
    }

    /// `Triangles.node()` writes linear vertex colors so SceneKit displays the sRGB values correctly.
    private static func srgb(_ linear: Point) -> Point {
        func channel(_ value: Float) -> Float {
            let clamped = min(max(value, 0), 1)
            return clamped <= 0.0031308 ? clamped * 12.92 : 1.055 * powf(clamped, 1 / 2.4) - 0.055
        }
        return Point(x: channel(linear.x), y: channel(linear.y), z: channel(linear.z))
    }

    private static func close(_ value: Float, _ expected: Float, tolerance: Float = 0.02) -> Bool {
        abs(value - expected) <= tolerance
    }

    private static func matches(_ color: Point, _ r: Float, _ g: Float, _ b: Float) -> Bool {
        close(color.x, r) && close(color.y, g) && close(color.z, b)
    }

    private static func require(_ condition: Bool, _ message: String,
                                file: StaticString = #file, line: UInt = #line) {
        precondition(condition, message, file: file, line: line)
    }

    /// Two instances of the same Block share one prototype (yellow) but have red and blue
    /// instance colors and different translations. A green part color and an uncolored part
    /// complete the assembly.
    private static func assemblyColors() throws {
        let geometry = try geometry("ColoredAssembly.step")
        let positions = vectors(geometry.sources(for: .vertex)[0])
        let colorSources = geometry.sources(for: .color)
        require(colorSources.count == 1, "assembly must have a vertex color source")
        let colorSource = colorSources[0]
        require(colorSource.vectorCount == positions.count, "one color per vertex")
        let colors = vectors(colorSource).map(srgb)
        let triangles = positions.count / 3
        require(triangles == 48, "four boxes -> 48 triangles, got \(triangles)")
        require(geometry.elements[0].primitiveCount == 48, "element triangle count")

        var counts = ["red": 0, "blue": 0, "green": 0, "plain": 0]
        var bounds = (minX: Float.infinity, maxX: -Float.infinity,
                      minY: Float.infinity, maxY: -Float.infinity,
                      minZ: Float.infinity, maxZ: -Float.infinity)
        for i in 0..<triangles {
            let a = positions[i * 3], b = positions[i * 3 + 1], c = positions[i * 3 + 2]
            let cx = (a.x + b.x + c.x) / 3, cy = (a.y + b.y + c.y) / 3
            let expected: (String, Point)
            if cx > 15 { expected = ("blue", Point(x: 0.1, y: 0.2, z: 0.9)) }
            else if cy > 15 { expected = ("green", Point(x: 0, y: 0.7, z: 0.2)) }
            else if cy < -15 { expected = ("plain", Point(x: 0.91, y: 0.89, z: 0.84)) }
            else { expected = ("red", Point(x: 0.9, y: 0.1, z: 0.1)) }
            counts[expected.0, default: 0] += 1
            for k in 0..<3 {
                let color = colors[i * 3 + k]
                require(matches(color, expected.1.x, expected.1.y, expected.1.z),
                        "\(expected.0) triangle has sRGB \(color)",
                        line: UInt(100 + i))
                let p = positions[i * 3 + k]
                bounds.minX = min(bounds.minX, p.x); bounds.maxX = max(bounds.maxX, p.x)
                bounds.minY = min(bounds.minY, p.y); bounds.maxY = max(bounds.maxY, p.y)
                bounds.minZ = min(bounds.minZ, p.z); bounds.maxZ = max(bounds.maxZ, p.z)
            }
            if expected.0 == "red" {
                require(a.x >= -0.01 && a.x <= 10.01 && b.x <= 10.01 && c.x <= 10.01,
                        "red Block keeps its own location")
            }
            if expected.0 == "blue" {
                require(a.x >= 19.99 && b.x >= 19.99 && c.x >= 19.99,
                        "blue Block is translated by 20 in X")
            }
        }
        require(counts["red"] == 12 && counts["blue"] == 12 && counts["green"] == 12 && counts["plain"] == 12,
                "each box contributes 12 triangles: \(counts)")
        require(close(bounds.minX, 0, tolerance: 0.01) && close(bounds.maxX, 30) &&
                close(bounds.minY, -20) && close(bounds.maxY, 26) &&
                close(bounds.minZ, 0, tolerance: 0.01) && close(bounds.maxZ, 12),
                "assembly bounding box \(bounds)")
    }

    /// One box has a green part color; its +Z face is red and its -X face is blue.
    private static func faceColors() throws {
        let geometry = try geometry("FaceColor.step")
        let positions = vectors(geometry.sources(for: .vertex)[0])
        let colorSources = geometry.sources(for: .color)
        require(colorSources.count == 1, "face-colored box must have a vertex color source")
        let colors = vectors(colorSources[0]).map(srgb)
        let triangles = positions.count / 3
        require(triangles == 12, "box -> 12 triangles, got \(triangles)")
        var counts = ["top": 0, "left": 0, "green": 0]
        for i in 0..<triangles {
            let vs = (positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2])
            let top = vs.0.z > 29.99 && vs.1.z > 29.99 && vs.2.z > 29.99
            let left = vs.0.x < 0.01 && vs.1.x < 0.01 && vs.2.x < 0.01
            let expected: (String, Point)
            if top { expected = ("top", Point(x: 0.9, y: 0.1, z: 0.1)) }
            else if left { expected = ("left", Point(x: 0.1, y: 0.2, z: 0.9)) }
            else { expected = ("green", Point(x: 0, y: 0.7, z: 0.2)) }
            counts[expected.0, default: 0] += 1
            for k in 0..<3 {
                let color = colors[i * 3 + k]
                require(matches(color, expected.1.x, expected.1.y, expected.1.z),
                        "\(expected.0) triangle has sRGB \(color)")
            }
        }
        require(counts["top"] == 2 && counts["left"] == 2 && counts["green"] == 8,
                "two faces are overridden: \(counts)")
    }

    /// A face-colored part reused by two assembly instances: sub-shape colors follow both
    /// instances and their translations, with the part color for the remaining faces.
    private static func assemblyFaceColors() throws {
        let geometry = try geometry("AssemblyFaceColor.step")
        let positions = vectors(geometry.sources(for: .vertex)[0])
        let colorSources = geometry.sources(for: .color)
        require(colorSources.count == 1, "assembly face colors source")
        let colors = vectors(colorSources[0]).map(srgb)
        let triangles = positions.count / 3
        require(triangles == 24, "two painted boxes -> 24 triangles, got \(triangles)")
        var top = 0, left = 0, green = 0
        for i in 0..<triangles {
            let a = positions[i * 3], b = positions[i * 3 + 1], c = positions[i * 3 + 2]
            let onTop = a.z > 29.99 && b.z > 29.99 && c.z > 29.99
            let onMinX = a.x < 0.01 && b.x < 0.01 && c.x < 0.01
            let onSecondMinX = a.x > 39.99 && a.x < 40.01 && b.x > 39.99 && b.x < 40.01 && c.x > 39.99 && c.x < 40.01
            let fine: (Int, Point)
            if onTop { fine = (0, Point(x: 0.9, y: 0.1, z: 0.1)) }
            else if onMinX || onSecondMinX { fine = (1, Point(x: 0.1, y: 0.2, z: 0.9)) }
            else { fine = (2, Point(x: 0, y: 0.7, z: 0.2)) }
            switch fine.0 { case 0: top += 1; case 1: left += 1; default: green += 1 }
            for k in 0..<3 {
                let color = colors[i * 3 + k]
                require(matches(color, fine.1.x, fine.1.y, fine.1.z), "face color inherited by instance")
            }
        }
        require(top == 4 && left == 4 && green == 16, "face color triangle counts \(top)/\(left)/\(green)")
    }
    /// Uncolored STEP/IGES/BREP keep the original single-material path with no color source.
    private static func colorlessModels() throws {
        for file in ["Box.step", "Box.igs", "Box.brep"] {
            let geometry = try geometry(file)
            require(geometry.sources(for: .color).isEmpty, "\(file) must not have vertex colors")
            require(geometry.sources(for: .vertex)[0].vectorCount == 36, "\(file) vertex count")
            require(geometry.elements[0].primitiveCount == 12, "\(file) must keep 12 triangles")
        }
    }
}
