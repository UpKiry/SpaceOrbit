import Foundation
import SceneKit

/// Checks shared by every color-carrying decoder: sRGB storage, linear vertex colors, default fallback.
enum ColorPipelineChecks {
    static func run(in directory: URL) throws {
        func color(of source: SCNGeometrySource, at vertex: Int) -> [Float] {
            let stride = source.dataStride
            precondition(source.bytesPerComponent == 4 && stride % 4 == 0)
            return source.data.withUnsafeBytes { buffer in
                let values = buffer.bindMemory(to: Float.self)
                let base = vertex * stride / 4
                return [values[base], values[base + 1], values[base + 2]]
            }
        }

        var plain = Triangles()
        try plain.add(Point(0, 0, 0), Point(1, 0, 0), Point(0, 1, 0))
        precondition(!plain.hasColors && plain.colors.count == 3)
        precondition(plain.node().geometry!.sources(for: .color).isEmpty)

        var colored = Triangles()
        try colored.add(Point(0, 0, 0), Point(1, 0, 0), Point(0, 1, 0), color: Point(1, 0, 0))
        precondition(colored.hasColors && colored.colors.count == 3)
        let geometry = colored.node().geometry!
        let sources = geometry.sources(for: .color)
        precondition(sources.count == 1 && sources[0].vectorCount == 3)
        precondition(color(of: sources[0], at: 0) == [1, 0, 0])
        precondition(geometry.materials[0].diffuse.contents is NSColor)

        var mixed = Triangles()
        try mixed.add(Point(0, 0, 0), Point(1, 0, 0), Point(0, 1, 0))
        try mixed.add(Point(0, 0, 1), Point(1, 0, 1), Point(0, 1, 1), color: Point(0, 0, 1))
        precondition(mixed.hasColors && mixed.colors.count == 6)
        let mixedSources = mixed.node().geometry!.sources(for: .color)
        precondition(mixedSources.count == 1 && mixedSources[0].vectorCount == 6)
        // The uncolored triangle keeps the previous matte appearance, converted from sRGB to linear.
        let fallback = color(of: mixedSources[0], at: 0)
        precondition(abs(fallback[0] - 0.807346) < 0.001 && abs(fallback[1] - 0.767769) < 0.001
                     && abs(fallback[2] - 0.67386) < 0.001)
        precondition(color(of: mixedSources[0], at: 3) == [0, 0, 1])
        print("OK color pipeline")
    }
}
