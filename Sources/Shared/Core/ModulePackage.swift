import Foundation
import CryptoKit
import Compression

/// One signed optional parser package. `OrbitModules` in Info.plist is keyed by `Module.rawValue`.
struct ModulePackage: Decodable {
    struct Entry: Decodable {
        let size: Int
        let sha256: String
    }
    let team, url, sha256, arch: String
    let size, abi: Int
    let files: [String: Entry]

    static func expectedABI(_ module: Module) -> Int? {
        switch module {
        case .cad: 2
        case .manufacturing, .sculta, .scene, .cloud, .toolpath: 1
        case .gltf: 2
        default: nil
        }
    }

    static func libraryName(_ module: Module) -> String? {
        switch module {
        case .sculta: "sculta.wasm"
        case .cad: "libOrbitCAD.dylib"
        case .manufacturing: "libOrbitThreeMF.dylib"
        case .scene: "libOrbitScene.dylib"
        case .cloud: "libOrbitPointCloud.dylib"
        case .toolpath: "libOrbitGCode.dylib"
        case .gltf: "libOrbitGLTF.dylib"
        default: nil
        }
    }

    static func current(_ module: Module) -> ModulePackage? {
        guard let abi = expectedABI(module), let library = libraryName(module),
              let entries = Bundle.main.object(forInfoDictionaryKey: "OrbitModules") as? [String: Any],
              let value = entries[module.rawValue],
              let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0),
              let package = try? PropertyListDecoder().decode(Self.self, from: data),
              package.abi == abi, package.files[library] != nil
        else { return nil }
        return package
    }

    enum Failure: LocalizedError {
        case group, invalid, network
        var errorDescription: String? {
            switch self {
            case .group: "无法访问模块共享目录。"
            case .invalid: "模块与当前版本不匹配或校验失败。"
            case .network: "无法下载模块，请检查下载源。"
            }
        }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func directory(for module: Module) -> URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "OrbitModuleGroup") as? String,
              group.hasPrefix(team + ".") else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("\(module.rawValue)-v\(abi)-\(sha256)", isDirectory: true)
    }

    func verify(_ root: URL) throws {
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              Set(try FileManager.default.contentsOfDirectory(atPath: root.path)) == Set(files.keys)
        else { throw Failure.invalid }
        for (name, entry) in files {
            let path = root.appendingPathComponent(name)
            let info = try path.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == entry.size,
                  try Self.digest(Data(contentsOf: path)) == entry.sha256 else { throw Failure.invalid }
        }
    }

    func install(_ data: Data, at target: URL, quarantine: [String: Any]? = nil) throws {
        let isSculta = Set(files.keys) == ["sculta.wasm"]
        guard data.count == size, size <= 64 << 20, Self.digest(data) == sha256,
              let archive = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Data],
              Set(archive.keys) == Set(files.keys),
              isSculta || files.keys.contains(where: { $0.hasPrefix("libOrbit") && $0.hasSuffix(".dylib") })
        else { throw Failure.invalid }
        let fm = FileManager.default
        let staging = target.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        var remaining = 128 << 20
        for (name, entry) in files {
            guard isSculta || name.hasSuffix(".dylib"), !name.contains("/"), !name.contains("\0"),
                  entry.size > 0, entry.size <= remaining, let blob = archive[name], !blob.isEmpty
            else { throw Failure.invalid }
            remaining -= entry.size
            var bytes = Data(count: entry.size + 1)
            let count = bytes.withUnsafeMutableBytes { dest in
                blob.withUnsafeBytes { src in
                    compression_decode_buffer(dest.baseAddress!.assumingMemoryBound(to: UInt8.self), dest.count,
                                              src.baseAddress!.assumingMemoryBound(to: UInt8.self), src.count,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            guard count == entry.size else { throw Failure.invalid }
            bytes.removeLast()
            var library = staging.appendingPathComponent(name)
            try bytes.write(to: library, options: .withoutOverwriting)
            if let quarantine {
                var metadata = URLResourceValues()
                metadata.quarantineProperties = quarantine
                try library.setResourceValues(metadata)
            }
        }
        try verify(staging)
        try fm.moveItem(at: staging, to: target)
    }
}

/// Read on each request, including when Quick Look reuses an extension process.
/// Keep settings outside verified, version-specific package directories.
enum OrbitPreferences {
    private static func location(_ module: Module, _ key: String) -> URL? {
        ModulePackage.current(module)?.directory(for: module)?
            .deletingLastPathComponent().appendingPathComponent("\(module.rawValue).\(key)")
    }

    static func isEnabled(_ id: String) -> Bool {
        guard let module = Module(rawValue: id), !module.bundled,
              let url = location(module, "disabled") else { return true }
        return !FileManager.default.fileExists(atPath: url.path)
    }

    static func setEnabled(_ enabled: Bool, for id: String) {
        guard let module = Module(rawValue: id), !module.bundled,
              let url = location(module, "disabled") else { return }
        setMarker(!enabled, at: url)
    }

    static var autoplay: Bool {
        get {
            guard let url = location(.gltf, "paused") else { return true }
            return !FileManager.default.fileExists(atPath: url.path)
        }
        set {
            if let url = location(.gltf, "paused") { setMarker(!newValue, at: url) }
        }
    }

    private static func setMarker(_ present: Bool, at url: URL) {
        if present { try? Data().write(to: url, options: .atomic) }
        else { try? FileManager.default.removeItem(at: url) }
    }
}
