import Foundation
import JavaScriptCore
import SceneKit

/// Self-contained Sculta-Pipe scenes. The engine has no host imports.
struct ScultaDecoder: SpatialDecoder {
    var report: LoadingReport = { _ in }

    // Immutable vertex buffers can be shared, but each request needs its own SceneKit nodes.
    private final class CachedMesh {
        let mesh: Triangles
        init(_ mesh: Triangles) { self.mesh = mesh }
    }
    private static let cache: NSCache<NSString, CachedMesh> = {
        let cache = NSCache<NSString, CachedMesh>()
        cache.countLimit = 4
        cache.totalCostLimit = 24 << 20
        return cache
    }()

    static let sourceLimit = 1 << 20
    static let engineDigest = "ecc2059dc9b40a2a5a0be4de0147a12227dbd45405714ecfccac6bb23f4513d3"

    func geometry(at url: URL) throws -> SCNNode {
        try validateModel(url)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let source = try file.read(upToCount: Self.sourceLimit + 1) ?? Data()
        report(.preparing)
        #if ORBIT_CHECKS
        guard let path = ProcessInfo.processInfo.environment["SCULTA_WASM"] else { throw MeshError.unsupported }
        let engine = URL(fileURLWithPath: path)
        #else
        guard let package = ModulePackage.current(.sculta),
              let directory = package.directory(for: .sculta) else { throw MeshError.unsupported }
        try package.verify(directory)
        let engine = directory.appendingPathComponent("sculta.wasm")
        #endif
        let mesh = try Self.decode(source, engine: Data(contentsOf: engine), report: report)
        try Task.checkCancellation()
        report(.building)
        let root = SCNNode()
        root.addChildNode(mesh.node())
        return root
    }

    static func decode(_ source: Data, engine: Data, report: LoadingReport = { _ in }) throws -> Triangles {
        guard source.count <= sourceLimit else { throw MeshError.oversized }
        guard !source.isEmpty, !source.contains(0), String(data: source, encoding: .utf8) != nil else {
            throw MeshError.malformed
        }
        try Task.checkCancellation()
        guard ModulePackage.digest(engine) == engineDigest else { throw MeshError.unsupported }
        let key = ModulePackage.digest(source) as NSString
        if let hit = cache.object(forKey: key) { return hit.mesh }
        guard let context = JSContext() else { throw MeshError.unsupported }
        try Task.checkCancellation()
        let ctx = context.jsGlobalContextRef
        func bind(_ data: Data, as key: NSString) throws {
            guard let array = JSObjectMakeTypedArray(ctx, kJSTypedArrayTypeUint8Array, data.count, nil),
                  let value = JSValue(jsValueRef: array, in: context),
                  let bytes = JSObjectGetTypedArrayBytesPtr(ctx, array, nil) else { throw MeshError.oversized }
            data.copyBytes(to: bytes.assumingMemoryBound(to: UInt8.self), count: data.count)
            context.setObject(value, forKeyedSubscript: key)
        }
        try bind(engine, as: "engine")
        try bind(source, as: "source")
        report(.generating)
        // Only constant glue is evaluated as JavaScript. Discard the entire VM after each file.
        guard context.evaluateScript("""
            const api = new WebAssembly.Instance(new WebAssembly.Module(engine)).exports;
            const session = api.sculta_session_new();
            function input(bytes) {
                const ptr = api.sculta_alloc(bytes.length);
                new Uint8Array(api.memory.buffer, ptr, bytes.length).set(bytes);
                return [ptr, bytes.length];
            }
            api.sculta_session_eval(session, ...input(source), 0, 1);
            api.sculta_result_is_err() === 0
            """)?.toBool() == true else { throw MeshError.malformed }
        try Task.checkCancellation()
        report(.exporting)
        guard let size = context.evaluateScript("""
            api.sculta_session_export_scene_format(session, ...input([115,116,108])); // stl
            api.sculta_result_is_err() ? 0 : api.sculta_result_len()
            """)?.toInt32(), size > 84 else { throw MeshError.malformed }
        guard size <= 84 + 50 * Triangles.limit else { throw MeshError.oversized }
        try Task.checkCancellation()
        // Copy out a zero-offset view before releasing the JS context.
        guard let result = context.evaluateScript("""
            new Uint8Array(api.memory.buffer, api.sculta_result_ptr(), api.sculta_result_len()).slice()
            """), result.isObject,
              JSObjectGetTypedArrayByteLength(ctx, result.jsValueRef, nil) == Int(size),
              let bytes = JSObjectGetTypedArrayBytesPtr(ctx, result.jsValueRef, nil) else { throw MeshError.malformed }
        let data = withExtendedLifetime(result) { Data(bytes: bytes, count: Int(size)) }
        let mesh = try Triangles.decode(data, format: "stl")
        try Task.checkCancellation()
        let cost = (mesh.positions.capacity + mesh.normals.capacity) * MemoryLayout<Point>.stride
        if cost <= 12 << 20 {
            cache.setObject(CachedMesh(mesh), forKey: key, cost: cost)
        }
        return mesh
    }
}
