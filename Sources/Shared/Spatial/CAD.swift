import Foundation
import SceneKit

private typealias Emit = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<Float>?, UnsafePointer<UInt8>?, Int32) -> Bool
private typealias ImportCAD = @convention(c) (Int32, UnsafeRawPointer, Int, UnsafeMutableRawPointer, Emit) -> Int32

private final class CADOutput {
    var mesh = Triangles()
    var failure: Error?
}

struct CADDecoder: SpatialDecoder {
    // Retain the library for the process lifetime. OCCT registers global types.
    private static let lock = NSLock()
    private static var cached: ImportCAD?

    private static func importer() throws -> ImportCAD {
        lock.lock()
        defer { lock.unlock() }
        #if ORBIT_CHECKS
        let directory = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("Frameworks")
        #else
        guard let package = ModulePackage.current(.cad), let directory = package.directory(for: .cad),
              FileManager.default.fileExists(atPath: directory.path) else { throw MeshError.unsupported }
        if let cached { return cached }
        try package.verify(directory)
        #endif
        let path = directory.appendingPathComponent("libOrbitCAD.dylib")
        guard let handle = dlopen(path.path, RTLD_NOW | RTLD_LOCAL),
              let symbol = dlsym(handle, "orbit_cad_v2") else { throw MeshError.unsupported }
        let function = unsafeBitCast(symbol, to: ImportCAD.self)
        cached = function
        NSLog("SpaceOrbit CAD v2 loaded")
        return function
    }

    func geometry(at url: URL) throws -> SCNNode {
        let format: Int32
        switch url.pathExtension.lowercased() {
        case "step", "stp": format = 1
        case "iges", "igs": format = 2
        case "brep": format = 3
        default: throw MeshError.unsupported
        }
        try validateModel(url)
        let load = try Self.importer()
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 64 * 1024 * 1024
        guard let data = try file.read(upToCount: limit + 1), !data.isEmpty else { throw MeshError.malformed }
        guard data.count <= limit else { throw MeshError.oversized }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".igs")
        var input = data
        if format == 2 {
            try data.write(to: temporary, options: .withoutOverwriting)
            input = Data(temporary.path.utf8)
        }
        defer { if format == 2 { try? FileManager.default.removeItem(at: temporary) } }
        let output = CADOutput()
        let status = input.withUnsafeBytes { bytes in
            load(format, bytes.baseAddress!, bytes.count, Unmanaged.passUnretained(output).toOpaque()) { context, values, colors, count in
                let result = Unmanaged<CADOutput>.fromOpaque(context).takeUnretainedValue()
                do {
                    try Task.checkCancellation()
                    guard let values else { return true }
                    func point(_ i: Int) -> Point { Point(values[i], values[i+1], values[i+2]) }
                    for i in stride(from: 0, to: Int(count)*9, by: 9) {
                        // One sRGB RGBA byte quadruple per triangle; A=0 means no assigned color.
                        var color: Point?
                        if let colors {
                            let j = i / 9 * 4
                            if colors[j + 3] != 0 {
                                color = Point(Float(colors[j]) / 255, Float(colors[j+1]) / 255, Float(colors[j+2]) / 255)
                            }
                        }
                        try result.mesh.add(point(i), point(i+3), point(i+6), color: color)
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
        guard status == 0, !output.mesh.positions.isEmpty else { throw MeshError.malformed }
        let root = SCNNode()
        root.addChildNode(output.mesh.node())
        return root
    }
}
