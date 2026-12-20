import CryptoKit
import Foundation
import SceneKit

struct GLTFResourceAccessDenied: LocalizedError {
    var errorDescription: String? {
        "快速查看无权读取外部资源。请授权模型所在文件夹，以读取缓冲文件和贴图。"
    }
}

/// Called only by the interactive preview. Bookmarks stay in its own sandbox.
enum GLTFFolder {
    static func matches(_ folder: URL, model: URL) -> Bool {
        folder.isFileURL && folder.standardizedFileURL.path == model.deletingLastPathComponent().standardizedFileURL.path
    }

    static func key(for model: URL) -> String {
        let path = model.deletingLastPathComponent().standardizedFileURL.path
        return "glTF.folder." + Data(SHA256.hash(data: Data(path.utf8))).base64EncodedString()
    }

    static func hasGrant(for model: URL) -> Bool {
        UserDefaults.standard.data(forKey: key(for: model)) != nil
    }

    static func revoke(for model: URL) {
        UserDefaults.standard.removeObject(forKey: key(for: model))
    }

    static func withAccess<T>(to model: URL, selected: URL?, read: () throws -> T) rethrows -> T {
        guard Module.resolve(model.pathExtension) == .gltf else { return try read() }
        let defaults = UserDefaults.standard
        let key = key(for: model)
        var stale = false
        let folder: URL
        if let selected {
            guard matches(selected, model: model) else { return try read() }
            folder = selected
        } else {
            guard let data = defaults.data(forKey: key) else { return try read() }
            guard let saved = try? URL(resolvingBookmarkData: data,
                                       options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                       relativeTo: nil, bookmarkDataIsStale: &stale),
                  matches(saved, model: model) else {
                defaults.removeObject(forKey: key)
                return try read()
            }
            folder = saved
        }
        let active = folder.startAccessingSecurityScopedResource()
        defer { if active { folder.stopAccessingSecurityScopedResource() } }
        if selected != nil || (active && stale) {
            if let data = try? folder.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                                   includingResourceValuesForKeys: nil, relativeTo: nil) {
                defaults.set(data, forKey: key)
            } else {
                NSLog("SpaceOrbit could not save read-only glTF folder access")
            }
        }
        return try read()
    }
}

private typealias ImportGLTF = @convention(c) (UnsafeRawPointer?, Int, UnsafePointer<CChar>, Bool,
                                               UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32

/// Loads the optional glTF module and takes over the `SCNNode` it builds.
struct GLTFDecoder: SpatialDecoder {
    var animate = true

    private static let lock = NSLock()
    private static var cached: ImportGLTF?

    private static func importer() throws -> ImportGLTF {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let directory: URL
        #if ORBIT_CHECKS
        directory = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("Frameworks")
        #else
        guard let package = ModulePackage.current(.gltf),
              let selected = package.directory(for: .gltf),
              FileManager.default.fileExists(atPath: selected.path) else { throw MeshError.unsupported }
        try package.verify(selected)
        directory = selected
        #endif
        let path = directory.appendingPathComponent("libOrbitGLTF.dylib")
        guard let handle = dlopen(path.path, RTLD_NOW | RTLD_LOCAL),
              let symbol = dlsym(handle, "orbit_gltf_v2") else { throw MeshError.unsupported }
        let function = unsafeBitCast(symbol, to: ImportGLTF.self)
        cached = function
        NSLog("SpaceOrbit glTF v2 loaded")
        return function
    }

    func geometry(at url: URL) throws -> SCNNode {
        let suffix = url.pathExtension.lowercased()
        guard suffix == "gltf" || suffix == "glb" else { throw MeshError.unsupported }
        try validateModel(url)
        guard let file = try? FileHandle(forReadingFrom: url) else { throw MeshError.malformed }
        defer { try? file.close() }
        let limit = 64 * 1024 * 1024
        guard let data = try file.read(upToCount: limit + 1), !data.isEmpty else { throw MeshError.malformed }
        guard data.count <= limit else { throw MeshError.oversized }
        let load = try Self.importer()
        // The module keeps the bytes only for the duration of this call.
        let output = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 1)
        output.initialize(to: nil)
        defer { output.deallocate() }
        // Use the open file's canonical path (e.g. /private/var for /var).
        // Never resolve links supplied by a resource URI.
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let source = fcntl(file.fileDescriptor, F_GETPATH, &path) == 0 ? String(cString: path) : url.path
        let status = source.withCString { modelPath in
            data.withUnsafeBytes { bytes in
                load(bytes.baseAddress!, bytes.count, modelPath, animate, output)
            }
        }
        switch status {
        case 0:
            guard let node = output.pointee else { throw MeshError.malformed }
            return Unmanaged<SCNNode>.fromOpaque(node).takeRetainedValue()
        case 2: throw CancellationError()
        case 3: throw MeshError.oversized
        case 4: throw MeshError.unsupported
        case 6: throw GLTFResourceAccessDenied()
        case 5: throw MeshError.unsupportedExtension
        default: throw MeshError.malformed
        }
    }
}
