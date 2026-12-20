import Darwin
import Foundation

/// A required glTF extension this module cannot decode.
enum GLTFError: Error { case unsupportedExtension, accessDenied }

struct JSON {
    let value: Any

    subscript(_ key: String) -> JSON? {
        guard let object = value as? [String: Any], let item = object[key], !(item is NSNull) else { return nil }
        return JSON(value: item)
    }
    var list: [JSON]? { (value as? [Any]).map { $0.map(JSON.init) } }
    var string: String? { value as? String }
    var double: Double? {
        guard let number = value as? NSNumber else { return nil }
        let result = number.doubleValue
        return result.isFinite ? result : nil
    }
    var int: Int? {
        guard let result = double, result == result.rounded(), result.magnitude < 9e15 else { return nil }
        return Int(result)
    }
    var bool: Bool? { (value as? NSNumber)?.boolValue }

    func numbers(_ key: String, _ count: Int) -> [Double]? {
        self[key]?.numbers(count)
    }
    /// This value as an array of exactly `count` finite numbers.
    func numbers(_ count: Int) -> [Double]? {
        guard let list, list.count == count else { return nil }
        let values = list.compactMap(\.double)
        return values.count == count ? values : nil
    }
    func ints(_ key: String) -> [Int]? {
        self[key]?.ints
    }
    /// This value as an array of integers, or nil when any element is not one.
    var ints: [Int]? {
        guard let list else { return nil }
        let values = list.compactMap(\.int)
        return values.count == list.count ? values : nil
    }
}

/// Buffers, buffer views and accessors of one glTF asset, with every offset checked against the file.
struct GLTFReader {
    struct View { let data: Data; let offset: Int; let length: Int; let stride: Int }
    struct Accessor { let view: View?; let offset: Int; let count: Int; let components: Int; let type: Int; let normalized: Bool; let sparse: JSON? }

    static let bufferLimit = 64 << 20
    static let imageLimit = 16 << 20
    static let elementLimit = 3_000_000
    static let supported = ["KHR_texture_transform", "KHR_materials_emissive_strength", "KHR_materials_unlit",
                            "KHR_mesh_quantization", "KHR_lights_punctual", "EXT_texture_webp",
                            "KHR_materials_pbrSpecularGlossiness", "KHR_materials_ior", "KHR_materials_specular",
                            "KHR_materials_clearcoat", "KHR_materials_transmission", "KHR_materials_volume",
                            "KHR_materials_sheen", "KHR_materials_anisotropy", "KHR_materials_iridescence",
                            "KHR_materials_variants", "KHR_xmp_jsonlite"]
    static let widths = [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4]
    static let components = ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16]

    let root: JSON
    let binary: Data?
    let modelURL: URL
    private var buffers = [Int: Data]()
    private var bufferBytes = 0

    init(data: Data, modelURL: URL) throws {
        let (json, binary) = try Self.split(data)
        root = JSON(value: json)
        self.binary = binary
        self.modelURL = modelURL
    }

    /// Splits a `.glb` container into its JSON and binary chunks, or parses a `.gltf` document.
    private static func split(_ data: Data) throws -> ([String: Any], Data?) {
        var json = data
        var binary: Data?
        if data.count >= 12, data.prefix(4) == Data("glTF".utf8) {
            func word(_ offset: Int) -> Int {
                data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian) }
            }
            guard word(4) == 2, word(8) == data.count else { throw MeshError.malformed }
            var offset = 12
            var found = false
            while offset < data.count {
                guard data.count - offset >= 8 else { throw MeshError.malformed }
                let length = word(offset), type = word(offset + 4)
                guard length % 4 == 0, length <= data.count - offset - 8 else { throw MeshError.malformed }
                let chunk = Data(data[(offset + 8)..<(offset + 8 + length)])
                if type == 0x4E4F534A, !found {
                    json = chunk
                    found = true
                } else if type == 0x004E4942, binary == nil {
                    binary = chunk
                }
                offset += 8 + length
            }
            guard found else { throw MeshError.malformed }
        }
        guard let object = try? JSONSerialization.jsonObject(with: json), let dictionary = object as? [String: Any] else {
            throw MeshError.malformed
        }
        return (dictionary, binary)
    }

    func list(_ key: String) -> [JSON] { root[key]?.list ?? [] }

    mutating func buffer(_ index: Int) throws -> Data {
        if let cached = buffers[index] { return cached }
        let list = self.list("buffers")
        guard list.indices.contains(index), let length = list[index]["byteLength"]?.int,
              (1...Self.bufferLimit).contains(length) else { throw MeshError.malformed }
        guard bufferBytes + length <= 2 * Self.bufferLimit else { throw MeshError.oversized }
        let data: Data
        if let uri = list[index]["uri"]?.string {
            if uri.hasPrefix("data:") {
                guard let comma = uri.firstIndex(of: ","), uri[..<comma].hasSuffix(";base64"),
                      let decoded = Data(base64Encoded: String(uri[uri.index(after: comma)...]), options: .ignoreUnknownCharacters)
                else { throw MeshError.malformed }
                data = decoded
            } else {
                data = try external(uri, limit: Self.bufferLimit)
            }
        } else if index == 0, let binary {
            data = binary
        } else {
            throw MeshError.malformed
        }
        guard data.count >= length else { throw MeshError.malformed }
        bufferBytes += length
        let result = Data(data.prefix(length))
        buffers[index] = result
        return result
    }

    /// A relative file next to the asset. Absolute paths, URLs and parent directories are refused.
    private(set) var loadedResources = Set<String>()

    mutating func external(_ uri: String, limit: Int) throws -> Data {
        guard let name = uri.removingPercentEncoding, !name.isEmpty, !name.hasPrefix("/"),
              !name.contains(":"), !name.utf8.contains(0), !name.split(separator: "/").contains("..")
        else { throw MeshError.malformed }
        // Quick Look may allow the resource without allowing a directory read.
        let parent = modelURL.deletingLastPathComponent()
        let resource = parent.appendingPathComponent(name, isDirectory: false)
        func openResource() -> Int32 {
            resource.withUnsafeFileSystemRepresentation { path in
                path.map { open($0, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC) } ?? -1
            }
        }
        let fd = openResource()
        guard fd >= 0 else {
            if errno == EPERM || errno == EACCES { throw GLTFError.accessDenied }
            throw MeshError.malformed
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0, info.st_size <= limit,
              let data = try file.read(upToCount: limit + 1), data.count == info.st_size
        else { throw MeshError.malformed }
        loadedResources.insert(name)
        return data
    }

    mutating func view(_ index: Int) throws -> View {
        let list = self.list("bufferViews")
        guard list.indices.contains(index) else { throw MeshError.malformed }
        let item = list[index]
        let offset = item["byteOffset"]?.int ?? 0
        let stride = item["byteStride"]?.int ?? 0
        guard let bufferIndex = item["buffer"]?.int, let length = item["byteLength"]?.int, length > 0, offset >= 0,
              (0...255).contains(stride) else { throw MeshError.malformed }
        let data = try buffer(bufferIndex)
        guard offset <= data.count, length <= data.count - offset else { throw MeshError.malformed }
        return View(data: data, offset: offset, length: length, stride: stride)
    }

    mutating func accessor(_ index: Int) throws -> Accessor {
        let list = self.list("accessors")
        guard list.indices.contains(index) else { throw MeshError.malformed }
        let item = list[index]
        let offset = item["byteOffset"]?.int ?? 0
        guard let count = item["count"]?.int, (1...Self.elementLimit).contains(count),
              let type = item["componentType"]?.int, Self.widths[type] != nil,
              let name = item["type"]?.string, let components = Self.components[name], offset >= 0 else { throw MeshError.malformed }
        var view: View?
        if let viewIndex = item["bufferView"]?.int { view = try self.view(viewIndex) }
        let sparse = item["sparse"]
        guard view != nil || sparse != nil else { throw MeshError.malformed }
        return Accessor(view: view, offset: offset, count: count, components: components, type: type,
                        normalized: item["normalized"]?.bool ?? false, sparse: sparse)
    }

    private static func component(_ bytes: UnsafeRawBufferPointer, _ offset: Int, _ type: Int, _ normalized: Bool) -> Float {
        switch type {
        case 5126: return Float(bytes.loadUnaligned(fromByteOffset: offset, as: Float.self))
        case 5120:
            let value = Float(Int8(bitPattern: bytes[offset]))
            return normalized ? max(value / 127, -1) : value
        case 5121:
            let value = Float(bytes[offset])
            return normalized ? value / 255 : value
        case 5122:
            let value = Float(bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self).littleEndian)
            return normalized ? max(value / 32767, -1) : value
        case 5123:
            let value = Float(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self).littleEndian)
            return normalized ? value / 65535 : value
        default: return Float(bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian)
        }
    }

    private func read(_ view: View, _ offset: Int, _ count: Int, _ components: Int, _ type: Int, _ normalized: Bool) throws -> [Float] {
        guard let width = Self.widths[type] else { throw MeshError.malformed }
        let size = components * width
        let stride = view.stride > 0 ? view.stride : size
        guard stride >= size, offset >= 0, offset <= view.length, size <= view.length - offset,
              count - 1 <= (view.length - offset - size) / stride else { throw MeshError.malformed }
        var result = [Float](repeating: 0, count: count * components)
        view.data.withUnsafeBytes { bytes in
            for i in 0..<count {
                let base = view.offset + offset + i * stride
                for c in 0..<components {
                    result[i * components + c] = Self.component(bytes, base + c * width, type, normalized)
                }
            }
        }
        return result
    }

    /// One accessor as floats, with normalization and sparse overrides applied.
    mutating func values(_ index: Int, _ expected: Int) throws -> [Float] {
        let accessor = try accessor(index)
        guard accessor.components == expected else { throw MeshError.malformed }
        var result = try accessor.view.map { try read($0, accessor.offset, accessor.count, expected, accessor.type, accessor.normalized) }
            ?? [Float](repeating: 0, count: accessor.count * expected)
        if let sparse = accessor.sparse {
            guard let count = sparse["count"]?.int, (1...accessor.count).contains(count),
                  let indices = sparse["indices"], let values = sparse["values"],
                  let indexView = try indices["bufferView"]?.int.map({ try view($0) }),
                  let valueView = try values["bufferView"]?.int.map({ try view($0) }),
                  let indexType = indices["componentType"]?.int, [5121, 5123, 5125].contains(indexType) else { throw MeshError.malformed }
            let indexOffset = indices["byteOffset"]?.int ?? 0
            let valueOffset = values["byteOffset"]?.int ?? 0
            let slots = try read(indexView, indexOffset, count, 1, indexType, false)
            let replacements = try read(valueView, valueOffset, count, expected, accessor.type, accessor.normalized)
            for i in 0..<count {
                let slot = Int(slots[i])
                guard slot >= 0, slot < accessor.count else { throw MeshError.malformed }
                for c in 0..<expected { result[slot * expected + c] = replacements[i * expected + c] }
            }
        }
        return result
    }
}
