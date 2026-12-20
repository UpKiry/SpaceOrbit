import Foundation
import SceneKit

private typealias ImportScene = @convention(c) (UnsafeRawPointer?, Int, UnsafePointer<CChar>, Bool,
                                                UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32

struct SceneDecoder: SpatialDecoder {
    var animate = true
    private static let lock = NSLock()
    private static var cached: ImportScene?

    private static func importer() throws -> ImportScene {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let directory: URL
        #if ORBIT_CHECKS
        directory = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("Frameworks")
        #else
        guard let package = ModulePackage.current(.scene),
              let selected = package.directory(for: .scene),
              FileManager.default.fileExists(atPath: selected.path) else { throw MeshError.unsupported }
        try package.verify(selected)
        directory = selected
        #endif
        guard let handle = dlopen(directory.appendingPathComponent("libOrbitScene.dylib").path, RTLD_NOW | RTLD_LOCAL),
              let symbol = dlsym(handle, "orbit_scene_v1") else { throw MeshError.unsupported }
        let function = unsafeBitCast(symbol, to: ImportScene.self)
        cached = function
        return function
    }

    func geometry(at url: URL) throws -> SCNNode {
        let ext = url.pathExtension.lowercased()
        guard ["fbx", "dae", "3ds"].contains(ext) else { throw MeshError.unsupported }
        try validateModel(url)
        guard let file = try? FileHandle(forReadingFrom: url) else { throw MeshError.malformed }
        defer { try? file.close() }
        let limit = 64 * 1024 * 1024
        guard let data = try file.read(upToCount: limit + 1), !data.isEmpty else { throw MeshError.malformed }
        guard data.count <= limit else { throw MeshError.oversized }
        let load = try Self.importer()
        var result: UnsafeMutableRawPointer?
        let status = ext.withCString { format in
            data.withUnsafeBytes { bytes in load(bytes.baseAddress, bytes.count, format, animate, &result) }
        }
        switch status {
        case 0:
            guard let result else { throw MeshError.malformed }
            return Unmanaged<SCNNode>.fromOpaque(result).takeRetainedValue()
        case 2: throw CancellationError()
        case 3: throw MeshError.oversized
        case 4: throw MeshError.unsupported
        default: throw MeshError.malformed
        }
    }
}
