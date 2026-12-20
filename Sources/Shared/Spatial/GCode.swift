import Foundation
import SceneKit

private typealias ImportGCode = @convention(c) (UnsafeRawPointer?, Int, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32

struct GCodeDecoder: SpatialDecoder {
    private static let lock = NSLock()
    private static var cached: ImportGCode?

    private static func importer() throws -> ImportGCode {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let directory: URL
        #if ORBIT_CHECKS
        directory = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("Frameworks")
        #else
        guard let package = ModulePackage.current(.toolpath), let selected = package.directory(for: .toolpath) else { throw MeshError.unsupported }
        try package.verify(selected)
        directory = selected
        #endif
        guard let handle = dlopen(directory.appendingPathComponent("libOrbitGCode.dylib").path, RTLD_NOW | RTLD_LOCAL),
              let symbol = dlsym(handle, "orbit_gcode_v1") else { throw MeshError.unsupported }
        let function = unsafeBitCast(symbol, to: ImportGCode.self)
        cached = function
        return function
    }

    func geometry(at url: URL) throws -> SCNNode {
        try validateModel(url)
        let load = try Self.importer()
        let data = try Data(contentsOf: url)
        guard data.count <= 64 * 1024 * 1024 else { throw MeshError.oversized }
        var result: UnsafeMutableRawPointer?
        let status = data.withUnsafeBytes { load($0.baseAddress, $0.count, &result) }
        if status == 3 { throw MeshError.oversized }
        if status == 4 { throw MeshError.unsupportedExtension }
        guard status == 0, let result else { throw MeshError.malformed }
        return Unmanaged<SCNNode>.fromOpaque(result).takeRetainedValue()
    }
}

struct GCodeStatistics {
    let layers: Int
    let seconds: Double
    let filamentMM: Double

    init?(node: SCNNode) {
        let fields = (node.name ?? "").split(separator: "|")
        guard fields.count == 4, fields[0] == "gcode",
              let layers = Int(fields[1]), let seconds = Double(fields[2]),
              let filament = Double(fields[3]), seconds.isFinite, seconds >= 0, seconds < 1e12,
              filament.isFinite, filament >= 0 else { return nil }
        self.layers = layers
        self.seconds = seconds
        self.filamentMM = filament
    }
}
