import Foundation
import SceneKit

private typealias ImportPointCloud = @convention(c) (UnsafeRawPointer?, Int, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32

struct PointCloudDecoder: SpatialDecoder {
    private static let lock = NSLock()
    private static var cached: ImportPointCloud?

    private static func importer() throws -> ImportPointCloud {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let directory: URL
        #if ORBIT_CHECKS
        directory = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("Frameworks")
        #else
        guard let package = ModulePackage.current(.cloud),
              let selected = package.directory(for: .cloud),
              FileManager.default.fileExists(atPath: selected.path) else { throw MeshError.unsupported }
        try package.verify(selected)
        directory = selected
        #endif
        let path = directory.appendingPathComponent("libOrbitPointCloud.dylib")
        guard let handle = dlopen(path.path, RTLD_NOW | RTLD_LOCAL),
              let symbol = dlsym(handle, "orbit_pointcloud_v1") else { throw MeshError.unsupported }
        let function = unsafeBitCast(symbol, to: ImportPointCloud.self)
        cached = function
        return function
    }

    func geometry(at url: URL) throws -> SCNNode {
        guard ["las", "laz", "pcd"].contains(url.pathExtension.lowercased()) else { throw MeshError.unsupported }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize, size > 0 else { throw MeshError.malformed }
        guard size <= 512 * 1024 * 1024 else { throw MeshError.oversized }
        try Task.checkCancellation()
        guard let file = try? FileHandle(forReadingFrom: url) else { throw MeshError.malformed }
        defer { try? file.close() }
        guard let data = try file.read(upToCount: 512 * 1024 * 1024 + 1), !data.isEmpty else { throw MeshError.malformed }
        guard data.count <= 512 * 1024 * 1024 else { throw MeshError.oversized }
        let load = try Self.importer()
        var output: UnsafeMutableRawPointer?
        let status = data.withUnsafeBytes { load($0.baseAddress, $0.count, &output) }
        switch status {
        case 0:
            guard let output else { throw MeshError.malformed }
            return Unmanaged<SCNNode>.fromOpaque(output).takeRetainedValue()
        case 3: throw MeshError.oversized
        case 4: throw MeshError.unsupported
        default: throw MeshError.malformed
        }
    }
}
