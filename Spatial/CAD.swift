import Foundation
import SceneKit

private typealias Emit = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<Float>?, Int32) -> Bool
private typealias ImportStep = @convention(c) (UnsafeRawPointer, Int, UnsafeMutableRawPointer, Emit) -> Int32

private final class StepOutput {
    var mesh = Triangles()
    var failure: Error?
}

struct CADDecoder: SpatialDecoder {
    // Retain the library for the process lifetime. OCCT registers global types.
    private static let load: ImportStep? = {
        let bundle = Bundle.main.bundleURL
        let directory = bundle.pathExtension == "appex"
            ? bundle.appendingPathComponent("Contents")
            : Bundle.main.executableURL!.deletingLastPathComponent()
        let path = directory.appendingPathComponent("Frameworks/libOrbitSTEP.dylib")
        guard let handle = dlopen(path.path, RTLD_NOW | RTLD_LOCAL),
              let symbol = dlsym(handle, "orbit_step_v1") else { return nil }
        return unsafeBitCast(symbol, to: ImportStep.self)
    }()

    func geometry(at url: URL) throws -> SCNNode {
        guard ["step", "stp"].contains(url.pathExtension.lowercased()),
              let load = Self.load else { throw MeshError.unsupported }
        try validateModel(url)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 64 * 1024 * 1024
        guard let data = try file.read(upToCount: limit + 1), !data.isEmpty else { throw MeshError.malformed }
        guard data.count <= limit else { throw MeshError.oversized }
        let output = StepOutput()
        let status = data.withUnsafeBytes { bytes in
            load(bytes.baseAddress!, bytes.count, Unmanaged.passUnretained(output).toOpaque()) { context, values, count in
                let result = Unmanaged<StepOutput>.fromOpaque(context).takeUnretainedValue()
                do {
                    try Task.checkCancellation()
                    guard let values else { return true }
                    func point(_ i: Int) -> Point { Point(values[i], values[i+1], values[i+2]) }
                    for i in stride(from: 0, to: Int(count)*9, by: 9) {
                        try result.mesh.add(point(i), point(i+3), point(i+6))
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
