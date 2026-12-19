import Foundation
import SceneKit

private typealias EmitThreeMF = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<Float>?, UnsafePointer<UInt8>?, Int32) -> Bool
private typealias ImportThreeMF = @convention(c) (UnsafeRawPointer, Int, UnsafeMutableRawPointer, EmitThreeMF) -> Int32

private final class ThreeMFOutput {
    var mesh = Triangles()
    var failure: Error?
}

/// Loads the optional 3MF module and converts its sRGB triangles into `Triangles`.
struct ThreeMFDecoder: SpatialDecoder {
    private static let lock = NSLock()
    private static var cached: ImportThreeMF?

    private static func importer() throws -> ImportThreeMF {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let directory: URL
        #if ORBIT_CHECKS
        directory = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("Frameworks")
        #else
        guard let package = ModulePackage.current(.manufacturing),
              let selected = package.directory(for: .manufacturing),
              FileManager.default.fileExists(atPath: selected.path) else { throw MeshError.unsupported }
        try package.verify(selected)
        directory = selected
        #endif
        let path = directory.appendingPathComponent("libOrbitThreeMF.dylib")
        guard let handle = dlopen(path.path, RTLD_NOW | RTLD_LOCAL),
              let symbol = dlsym(handle, "orbit_threemf_v1") else { throw MeshError.unsupported }
        let function = unsafeBitCast(symbol, to: ImportThreeMF.self)
        cached = function
        NSLog("SpaceOrbit 3MF v1 loaded")
        return function
    }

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
        guard !data.isEmpty else { throw MeshError.malformed }
        let load = try importer()
        let output = ThreeMFOutput()
        let status = data.withUnsafeBytes { bytes in
            load(bytes.baseAddress!, bytes.count, Unmanaged.passUnretained(output).toOpaque()) { context, values, colors, count in
                let result = Unmanaged<ThreeMFOutput>.fromOpaque(context).takeUnretainedValue()
                do {
                    try Task.checkCancellation()
                    guard let values else { return true }
                    for i in stride(from: 0, to: Int(count) * 9, by: 9) {
                        var color: Point?
                        if let colors {
                            let j = i / 9 * 4
                            if colors[j + 3] != 0 {
                                color = Point(Float(colors[j]) / 255, Float(colors[j + 1]) / 255, Float(colors[j + 2]) / 255)
                            }
                        }
                        try result.mesh.add(Point(values[i], values[i + 1], values[i + 2]),
                                            Point(values[i + 3], values[i + 4], values[i + 5]),
                                            Point(values[i + 6], values[i + 7], values[i + 8]), color: color)
                    }
                    return true
                } catch {
                    result.failure = error
                    return false
                }
            }
        }
        if let error = output.failure { throw error }
        if status == 3 { throw MeshError.oversized }
        if status == 4 { throw MeshError.unsupported }
        guard status == 0, !output.mesh.positions.isEmpty else { throw MeshError.malformed }
        return output.mesh
    }
}
