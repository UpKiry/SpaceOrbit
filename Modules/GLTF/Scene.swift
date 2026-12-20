import Foundation
import ImageIO
import QuartzCore
import SceneKit
import simd

/// Keyframe sampling shared by the animation player and the checks.
enum GLTFAnimation {
    /// The channel value at `time`. `output` holds one value per key, or in-tangent, value and out-tangent for CUBICSPLINE.
    static func value(at time: Float, times: [Float], output: [Float], components: Int, interpolation: String, rotation: Bool) -> [Float] {
        func key(_ index: Int) -> [Float] {
            let start = (interpolation == "CUBICSPLINE" ? index * 3 + 1 : index) * components
            return Array(output[start..<(start + components)])
        }
        func normalized(_ value: [Float]) -> [Float] {
            let length = (value.reduce(0) { $0 + $1 * $1 }).squareRoot()
            return length > 0 ? value.map { $0 / length } : value
        }
        guard times.count > 1, time > times[0] else { return key(0) }
        guard time < times[times.count - 1] else { return key(times.count - 1) }
        var low = 0, high = times.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if times[middle] <= time { low = middle } else { high = middle }
        }
        if interpolation == "STEP" { return key(low) }
        let span = times[high] - times[low]
        let t = span > 0 ? (time - times[low]) / span : 0
        let a = key(low), b = key(high)
        if interpolation == "CUBICSPLINE" {
            let m0 = Array(output[(low * 3 + 2) * components..<(low * 3 + 3) * components])
            let m1 = Array(output[(high * 3) * components..<(high * 3 + 1) * components])
            let t2 = t * t, t3 = t2 * t
            let h00 = 2 * t3 - 3 * t2 + 1, h10 = t3 - 2 * t2 + t, h01 = 3 * t2 - 2 * t3, h11 = t3 - t2
            let result = (0..<components).map { h00 * a[$0] + h10 * span * m0[$0] + h01 * b[$0] + h11 * span * m1[$0] }
            return rotation ? normalized(result) : result
        }
        guard rotation else { return (0..<components).map { a[$0] + (b[$0] - a[$0]) * t } }
        var dot = zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
        let target = dot < 0 ? b.map { -$0 } : b
        dot = abs(dot)
        guard dot < 0.9995 else { return normalized((0..<4).map { a[$0] + (target[$0] - a[$0]) * t }) }
        let theta = acos(min(1, dot)), s0 = sin((1 - t) * theta) / sin(theta), s1 = sin(t * theta) / sin(theta)
        return (0..<4).map { a[$0] * s0 + target[$0] * s1 }
    }

    /// Quaternion (x, y, z, w) to the axis and angle SceneKit animates with. The angle may exceed pi to stay continuous.
    static func axisAngle(_ quaternion: [Float]) -> SCNVector4 {
        let length = (quaternion.reduce(0) { $0 + $1 * $1 }).squareRoot()
        guard length > 0 else { return SCNVector4(0, 0, 1, 0) }
        let x = quaternion[0] / length, y = quaternion[1] / length, z = quaternion[2] / length, w = quaternion[3] / length
        let s = (x * x + y * y + z * z).squareRoot()
        guard s > 1e-6 else { return SCNVector4(0, 0, 1, w < 0 ? 2 * Float.pi : 0) }
        return SCNVector4(x / s, y / s, z / s, 2 * atan2(s, w))
    }
}

private final class GLTFRoot: SCNNode, ResourceListing {
    var loadedResources: [String] = []
}

/// Builds the SceneKit scene of one glTF 2.0 asset: hierarchy, meshes, materials, skins, morph targets, lights and animation.
final class GLTFScene {
    private struct Texture {
        let image: Int
        let raster: Raster
        let wrapS: SCNWrapMode, wrapT: SCNWrapMode
        let magnification: SCNFilterMode, minification: SCNFilterMode, mip: SCNFilterMode
        let transform: SCNMatrix4?

        func apply(to property: SCNMaterialProperty) {
            property.wrapS = wrapS
            property.wrapT = wrapT
            property.magnificationFilter = magnification
            property.minificationFilter = minification
            property.mipFilter = mip
            if let transform { property.contentsTransform = transform }
        }
    }
    /// Unpremultiplied RGBA samples in file order, so textures keep their exact data values.
    private struct Raster {
        let width: Int, height: Int
        var bytes: [UInt8]

        init(width: Int, height: Int, bytes: [UInt8]) {
            self.width = width
            self.height = height
            self.bytes = bytes
        }

        init?(_ image: CGImage) {
            let width = image.width, height = image.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            // Only premultiplied bitmap contexts exist, so recover the straight samples.
            for i in stride(from: 0, to: bytes.count, by: 4) {
                let alpha = Int(bytes[i + 3])
                if alpha == 255 { continue }
                for c in 0..<3 { bytes[i + c] = alpha == 0 ? 0 : UInt8(min(255, (Int(bytes[i + c]) * 255 + alpha / 2) / alpha)) }
            }
            self.init(width: width, height: height, bytes: bytes)
        }

        var image: CGImage {
            var premultiplied = bytes
            for i in stride(from: 0, to: premultiplied.count, by: 4) {
                let alpha = Int(premultiplied[i + 3])
                if alpha == 255 { continue }
                for c in 0..<3 { premultiplied[i + c] = UInt8((Int(premultiplied[i + c]) * alpha + 127) / 255) }
            }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                           provider: CGDataProvider(data: Data(premultiplied) as CFData)!, decode: nil, shouldInterpolate: false,
                           intent: .defaultIntent)!
        }

        /// Scales every channel by `factor` (red, green, blue, alpha).
        func multiplied(_ factor: [Double]) -> CGImage {
            guard factor != [1, 1, 1, 1] else { return image }
            var copy = self
            let scale = factor.map(Float.init)
            for i in stride(from: 0, to: copy.bytes.count, by: 4) {
                for c in 0..<4 {
                    copy.bytes[i + c] = UInt8(min(255, max(0, Float(copy.bytes[i + c]) * scale[c]).rounded()))
                }
            }
            return copy.image
        }

        /// A grayscale copy of one channel scaled by `factor`, for the scalar maps SceneKit reads from red.
        func channel(_ index: Int, _ factor: Double) -> CGImage {
            var copy = self
            for i in stride(from: 0, to: copy.bytes.count, by: 4) {
                let value = UInt8(min(255, max(0, Float(copy.bytes[i + index]) * Float(factor)).rounded()))
                copy.bytes[i] = value
                copy.bytes[i + 1] = value
                copy.bytes[i + 2] = value
                copy.bytes[i + 3] = 255
            }
            return copy.image
        }

        /// The same as `channel`, with white meaning zero.
        func inverted(_ index: Int, _ factor: Double) -> CGImage {
            var copy = self
            for i in stride(from: 0, to: copy.bytes.count, by: 4) {
                let value = 255 - UInt8(min(255, max(0, Float(copy.bytes[i + index]) * Float(factor)).rounded()))
                copy.bytes[i] = value
                copy.bytes[i + 1] = value
                copy.bytes[i + 2] = value
                copy.bytes[i + 3] = 255
            }
            return copy.image
        }
    }
    private struct Morph { let node: SCNNode; let count: Int }
    private struct Skinned { let node: SCNNode; let skin: Int; let joints: [Float] }

    static let pixelBudget = 64 << 20
    static let vertexLimit = 3_000_000
    static let morphLimit = 16
    static let keyLimit = 4096
    static let keyBudget = 200_000

    private var reader: GLTFReader
    private let nodeRecords: [JSON]
    private let meshes: [JSON]
    private let animate: Bool
    private var images = [Int: Raster]()
    private var pixelBytes = GLTFScene.pixelBudget
    private var derived = [String: CGImage]()
    private var materials = [Int: SCNMaterial]()
    private var plainMaterials = [Int: SCNMaterial]()
    private var nodes = [Int: SCNNode]()
    private var morphs = [Int: [Morph]]()
    private var skinned = [Skinned]()
    private var visited = Set<Int>()
    private var primitives = 0
    private var triangles = 0
    private var vertices = 0
    private var morphVertices = 0

    init(data: Data, modelURL: URL, animate: Bool) throws {
        reader = try GLTFReader(data: data, modelURL: modelURL)
        nodeRecords = reader.list("nodes")
        meshes = reader.list("meshes")
        self.animate = animate
        guard reader.root["asset"]?["version"]?.string?.hasPrefix("2") == true else { throw MeshError.malformed }
        for name in reader.root["extensionsRequired"]?.list?.compactMap(\.string) ?? [] where !GLTFReader.supported.contains(name) {
            throw GLTFError.unsupportedExtension
        }
    }

    func rootNode() throws -> SCNNode {
        let all = nodeRecords
        let roots: [Int]
        if let scenes = reader.root["scenes"]?.list, !scenes.isEmpty {
            let index = reader.root["scene"]?.int ?? 0
            guard scenes.indices.contains(index), let list = scenes[index]["nodes"]?.ints else { throw MeshError.malformed }
            roots = list
        } else {
            let children = Set(all.flatMap { $0["children"]?.ints ?? [] })
            roots = all.indices.filter { !children.contains($0) }
        }
        let root = GLTFRoot()
        for index in roots {
            guard all.indices.contains(index) else { throw MeshError.malformed }
            root.addChildNode(try node(index, 0))
        }
        guard primitives > 0 else { throw MeshError.malformed }
        for entry in skinned { try skin(entry) }
        if animate {
            try animations()
            root.loadedResources = reader.loadedResources.sorted()
        }
        return root
    }

    private func node(_ index: Int, _ depth: Int) throws -> SCNNode {
        let all = nodeRecords
        guard depth < 256, all.indices.contains(index), visited.insert(index).inserted else { throw MeshError.malformed }
        let item = all[index]
        let node = SCNNode()
        node.name = item["name"]?.string
        let skinIndex = item["skin"]?.int
        // A skinned mesh is placed by its joints alone.
        if skinIndex == nil {
            if let matrix = item["matrix"]?.numbers(16) {
                let m = matrix.map(Float.init)
                guard m.allSatisfy(\.isFinite) else { throw MeshError.malformed }
                node.simdTransform = simd_float4x4(SIMD4<Float>(m[0], m[1], m[2], m[3]), SIMD4<Float>(m[4], m[5], m[6], m[7]),
                                                   SIMD4<Float>(m[8], m[9], m[10], m[11]), SIMD4<Float>(m[12], m[13], m[14], m[15]))
            } else {
                let translation = item["translation"]?.numbers(3) ?? [0, 0, 0]
                let rotation = item["rotation"]?.numbers(4) ?? [0, 0, 0, 1]
                let scale = item["scale"]?.numbers(3) ?? [1, 1, 1]
                let length = (rotation.reduce(0) { $0 + $1 * $1 }).squareRoot()
                guard translation.allSatisfy(\.isFinite), rotation.allSatisfy(\.isFinite), scale.allSatisfy(\.isFinite),
                      length > 1e-8 else { throw MeshError.malformed }
                node.position = SCNVector3(translation[0], translation[1], translation[2])
                node.orientation = SCNQuaternion(rotation[0] / length, rotation[1] / length, rotation[2] / length, rotation[3] / length)
                node.scale = SCNVector3(scale[0], scale[1], scale[2])
            }
        }
        if let camera = item["camera"]?.int { node.camera = try self.camera(camera) }
        if let light = item["extensions"]?["KHR_lights_punctual"]?["light"]?.int { node.light = try self.light(light) }
        if let mesh = item["mesh"]?.int {
            guard meshes.indices.contains(mesh), let list = meshes[mesh]["primitives"]?.list, !list.isEmpty else { throw MeshError.malformed }
            let targetCount = list.first?["targets"]?.list?.count ?? 0
            guard targetCount <= Self.morphLimit else { throw MeshError.oversized }
            let weights: [Double]
            if let field = item["weights"] ?? meshes[mesh]["weights"] {
                guard let values = field.numbers(targetCount) else { throw MeshError.malformed }
                weights = values
            } else {
                weights = Array(repeating: 0, count: targetCount)
            }
            for primitive in list {
                guard (primitive["targets"]?.list?.count ?? 0) == targetCount else { throw MeshError.malformed }
                guard let built = try geometry(primitive, weights, skinIndex != nil) else { continue }
                let child = SCNNode(geometry: built.geometry)
                child.name = node.name
                if let morpher = built.morpher {
                    child.morpher = morpher
                    morphs[index, default: []].append(Morph(node: child, count: morpher.targets.count))
                }
                if let skinIndex { skinned.append(Skinned(node: child, skin: skinIndex, joints: built.joints)) }
                node.addChildNode(child)
            }
        }
        for child in item["children"]?.ints ?? [] {
            node.addChildNode(try self.node(child, depth + 1))
        }
        nodes[index] = node
        return node
    }

    private static func source(_ values: [Float], _ semantic: SCNGeometrySource.Semantic, _ components: Int) -> SCNGeometrySource {
        SCNGeometrySource(data: values.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: values.count / components,
                          usesFloatComponents: true, componentsPerVector: components, bytesPerComponent: 4, dataOffset: 0,
                          dataStride: components * 4)
    }

    /// SceneKit rejects float bone indices, so the four joint slots are rebuilt as 16-bit integers.
    private static func boneIndices(_ values: [Float]) throws -> SCNGeometrySource {
        let compact = try values.map { value -> UInt16 in
            guard let index = UInt16(exactly: value) else { throw MeshError.malformed }
            return index
        }
        return SCNGeometrySource(data: compact.withUnsafeBytes { Data($0) }, semantic: .boneIndices, vectorCount: compact.count / 4,
                                 usesFloatComponents: false, componentsPerVector: 4, bytesPerComponent: 2, dataOffset: 0, dataStride: 8)
    }

    private static func normalized(_ values: [Float]) -> [Float] {
        var result = values
        for i in stride(from: 0, to: result.count, by: 3) {
            let length = simd_length(SIMD3<Float>(result[i], result[i + 1], result[i + 2]))
            if length > 0 {
                result[i] /= length
                result[i + 1] /= length
                result[i + 2] /= length
            } else {
                result[i] = 0
                result[i + 1] = 0
                result[i + 2] = 1
            }
        }
        return result
    }

    private func geometry(_ primitive: JSON, _ weights: [Double], _ skinned: Bool) throws -> (geometry: SCNGeometry, morpher: SCNMorpher?, joints: [Float])? {
        guard let attributes = primitive["attributes"], let positionIndex = attributes["POSITION"]?.int else { throw MeshError.malformed }
        let extensions = primitive["extensions"]
        if extensions?["KHR_draco_mesh_compression"] != nil || extensions?["EXT_meshopt_compression"] != nil {
            throw GLTFError.unsupportedExtension
        }
        let positions = try reader.values(positionIndex, 3)
        let count = positions.count / 3
        guard count >= 1, positions.allSatisfy(\.isFinite) else { throw MeshError.malformed }
        guard vertices + count <= Self.vertexLimit else { throw MeshError.oversized }
        var indexList: [UInt32]
        if let indexIndex = primitive["indices"]?.int {
            let raw = try reader.values(indexIndex, 1)
            guard raw.allSatisfy({ $0 >= 0 && $0 < Float(count) && $0 == $0.rounded() }) else { throw MeshError.malformed }
            indexList = raw.map { UInt32($0) }
        } else {
            indexList = (0..<count).map { UInt32($0) }
        }
        guard indexList.count <= Self.vertexLimit else { throw MeshError.oversized }
        let mode = primitive["mode"]?.int ?? 4
        let type: SCNGeometryPrimitiveType
        var primitiveCount: Int
        switch mode {
        case 0:
            type = .point
            primitiveCount = indexList.count
        case 1:
            guard indexList.count % 2 == 0 else { throw MeshError.malformed }
            type = .line
            primitiveCount = indexList.count / 2
        case 2, 3:
            guard indexList.count >= 2 else { throw MeshError.malformed }
            var expanded = [UInt32]()
            expanded.reserveCapacity(indexList.count * 2)
            for i in 0..<(indexList.count - 1) { expanded += [indexList[i], indexList[i + 1]] }
            if mode == 3 { expanded += [indexList[indexList.count - 1], indexList[0]] }
            indexList = expanded
            type = .line
            primitiveCount = expanded.count / 2
        case 4:
            guard indexList.count >= 3, indexList.count % 3 == 0 else { throw MeshError.malformed }
            type = .triangles
            primitiveCount = indexList.count / 3
        case 5, 6:
            guard indexList.count >= 3 else { throw MeshError.malformed }
            var expanded = [UInt32]()
            expanded.reserveCapacity((indexList.count - 2) * 3)
            for i in 1..<(indexList.count - 1) {
                if mode == 6 { expanded += [indexList[0], indexList[i], indexList[i + 1]] }
                else if i % 2 == 1 { expanded += [indexList[i - 1], indexList[i], indexList[i + 1]] }
                else { expanded += [indexList[i], indexList[i - 1], indexList[i + 1]] }
            }
            indexList = expanded
            type = .triangles
            primitiveCount = expanded.count / 3
        default: throw MeshError.malformed
        }
        if type == .triangles { guard triangles + primitiveCount <= Triangles.limit else { throw MeshError.oversized } }
        try Task.checkCancellation()
        var normalList: [Float]?
        if let normalIndex = attributes["NORMAL"]?.int {
            let normals = try reader.values(normalIndex, 3)
            guard normals.count == positions.count, normals.allSatisfy(\.isFinite) else { throw MeshError.malformed }
            normalList = Self.normalized(normals)
        } else if type == .triangles {
            var normals = [Float](repeating: 0, count: positions.count)
            func point(_ i: Int) -> SIMD3<Float> { SIMD3<Float>(positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2]) }
            for t in stride(from: 0, to: indexList.count, by: 3) {
                let a = Int(indexList[t]), b = Int(indexList[t + 1]), c = Int(indexList[t + 2])
                let normal = simd_cross(point(b) - point(a), point(c) - point(a))
                for i in [a, b, c] {
                    normals[i * 3] += normal.x
                    normals[i * 3 + 1] += normal.y
                    normals[i * 3 + 2] += normal.z
                }
            }
            normalList = Self.normalized(normals)
        }
        var uvList: [Float]?
        if let uvIndex = attributes["TEXCOORD_0"]?.int {
            let uvs = try reader.values(uvIndex, 2)
            guard uvs.count == count * 2, uvs.allSatisfy(\.isFinite) else { throw MeshError.malformed }
            uvList = uvs
        }
        var colorList: [Float]?
        if let colorIndex = attributes["COLOR_0"]?.int {
            let colorAccessor = try reader.accessor(colorIndex)
            guard colorAccessor.components == 3 || colorAccessor.components == 4, colorAccessor.count == count else { throw MeshError.malformed }
            let raw = try reader.values(colorIndex, colorAccessor.components)
            guard raw.allSatisfy(\.isFinite) else { throw MeshError.malformed }
            if colorAccessor.components == 4 {
                colorList = raw
            } else {
                var rgba = [Float]()
                rgba.reserveCapacity(count * 4)
                for i in stride(from: 0, to: raw.count, by: 3) {
                    rgba.append(contentsOf: raw[i..<(i + 3)])
                    rgba.append(1)
                }
                colorList = rgba
            }
        }
        var sources = [Self.source(positions, .vertex, 3)]
        if let normalList { sources.append(Self.source(normalList, .normal, 3)) }
        if let uvList { sources.append(Self.source(uvList, .texcoord, 2)) }
        if let colorList { sources.append(Self.source(colorList, .color, 4)) }
        var joints = [Float]()
        if skinned {
            guard let jointsIndex = attributes["JOINTS_0"]?.int, let weightsIndex = attributes["WEIGHTS_0"]?.int else { throw MeshError.malformed }
            joints = try reader.values(jointsIndex, 4)
            var influences = try reader.values(weightsIndex, 4)
            guard joints.count == count * 4, influences.count == count * 4, joints.allSatisfy(\.isFinite),
                  influences.allSatisfy({ $0.isFinite && $0 >= 0 }) else { throw MeshError.malformed }
            for i in stride(from: 0, to: influences.count, by: 4) {
                let sum = influences[i] + influences[i + 1] + influences[i + 2] + influences[i + 3]
                if sum > 0 {
                    for c in 0..<4 { influences[i + c] /= sum }
                } else {
                    influences[i] = 1
                }
            }
            sources.append(Self.source(influences, .boneWeights, 4))
            sources.append(try Self.boneIndices(joints))
        }
        let element = SCNGeometryElement(data: indexList.withUnsafeBytes { Data($0) }, primitiveType: type,
                                         primitiveCount: primitiveCount, bytesPerIndex: 4)
        let geometry = SCNGeometry(sources: sources, elements: [element])
        geometry.materials = [try material(primitive["material"]?.int, uvList != nil)]
        var morpher: SCNMorpher?
        if let targets = primitive["targets"]?.list, !targets.isEmpty {
            guard targets.count <= Self.morphLimit, morphVertices + count * targets.count <= Self.vertexLimit else { throw MeshError.oversized }
            var geometries = [SCNGeometry]()
            for target in targets {
                var targetSources = [SCNGeometrySource]()
                if let index = target["POSITION"]?.int {
                    let delta = try reader.values(index, 3)
                    guard delta.count == positions.count, delta.allSatisfy(\.isFinite) else { throw MeshError.malformed }
                    targetSources.append(Self.source(zip(positions, delta).map { $0 + $1 }, .vertex, 3))
                } else {
                    targetSources.append(sources[0])
                }
                if let normalList {
                    if let index = target["NORMAL"]?.int {
                        let delta = try reader.values(index, 3)
                        guard delta.count == normalList.count, delta.allSatisfy(\.isFinite) else { throw MeshError.malformed }
                        targetSources.append(Self.source(Self.normalized(zip(normalList, delta).map { $0 + $1 }), .normal, 3))
                    } else {
                        targetSources.append(Self.source(normalList, .normal, 3))
                    }
                }
                geometries.append(SCNGeometry(sources: targetSources, elements: [element]))
            }
            morphVertices += count * targets.count
            morpher = SCNMorpher()
            morpher?.targets = geometries
            for (i, weight) in weights.enumerated() where i < geometries.count {
                morpher?.setWeight(CGFloat(weight.isFinite ? weight : 0), forTargetAt: i)
            }
        }
        primitives += 1
        vertices += count
        if type == .triangles { triangles += primitiveCount }
        return (geometry, morpher, joints)
    }

    private func skin(_ entry: Skinned) throws {
        let list = reader.list("skins")
        guard list.indices.contains(entry.skin), let joints = list[entry.skin]["joints"]?.ints, !joints.isEmpty, joints.count <= 256,
              entry.joints.allSatisfy({ $0 >= 0 && $0 < Float(joints.count) && $0 == $0.rounded() }),
              let geometry = entry.node.geometry, let weights = geometry.sources(for: .boneWeights).first,
              let indices = geometry.sources(for: .boneIndices).first else { throw MeshError.malformed }
        let bones = try joints.map { index -> SCNNode in
            guard let node = nodes[index] else { throw MeshError.malformed }
            return node
        }
        var inverse = [NSValue]()
        if let accessor = list[entry.skin]["inverseBindMatrices"]?.int {
            let values = try reader.values(accessor, 16)
            guard values.count == joints.count * 16, values.allSatisfy(\.isFinite) else { throw MeshError.malformed }
            inverse.reserveCapacity(joints.count)
            for i in stride(from: 0, to: values.count, by: 16) {
                var matrix = SCNMatrix4Identity
                matrix.m11 = CGFloat(values[i + 0])
                matrix.m12 = CGFloat(values[i + 4])
                matrix.m13 = CGFloat(values[i + 8])
                matrix.m14 = CGFloat(values[i + 12])
                matrix.m21 = CGFloat(values[i + 1])
                matrix.m22 = CGFloat(values[i + 5])
                matrix.m23 = CGFloat(values[i + 9])
                matrix.m24 = CGFloat(values[i + 13])
                matrix.m31 = CGFloat(values[i + 2])
                matrix.m32 = CGFloat(values[i + 6])
                matrix.m33 = CGFloat(values[i + 10])
                matrix.m34 = CGFloat(values[i + 14])
                matrix.m41 = CGFloat(values[i + 3])
                matrix.m42 = CGFloat(values[i + 7])
                matrix.m43 = CGFloat(values[i + 11])
                matrix.m44 = CGFloat(values[i + 15])
                inverse.append(NSValue(scnMatrix4: matrix))
            }
        } else {
            inverse = bones.map { NSValue(scnMatrix4: SCNMatrix4Invert($0.worldTransform)) }
        }
        entry.node.skinner = SCNSkinner(baseGeometry: geometry, bones: bones, boneInverseBindTransforms: inverse,
                                         boneWeights: weights, boneIndices: indices)
    }

    private func camera(_ index: Int) throws -> SCNCamera {
        let list = reader.list("cameras")
        guard list.indices.contains(index) else { throw MeshError.malformed }
        let item = list[index]
        let camera = SCNCamera()
        if item["type"]?.string == "orthographic" {
            guard let scale = item["orthographic"]?["ymag"]?.double, let near = item["orthographic"]?["znear"]?.double,
                  let far = item["orthographic"]?["zfar"]?.double, scale.isFinite, scale > 0, near.isFinite, near > 0,
                  far.isFinite, far == 0 || far > near else { throw MeshError.malformed }
            camera.usesOrthographicProjection = true
            camera.orthographicScale = CGFloat(scale)
            camera.zNear = CGFloat(near)
            camera.zFar = CGFloat(far)
        } else {
            guard let fov = item["perspective"]?["yfov"]?.double, let near = item["perspective"]?["znear"]?.double,
                  let far = item["perspective"]?["zfar"]?.double, fov.isFinite, fov > 0, fov < .pi, near.isFinite, near > 0,
                  far.isFinite, far == 0 || far > near else { throw MeshError.malformed }
            camera.fieldOfView = CGFloat(fov * 180 / .pi)
            camera.zNear = CGFloat(near)
            camera.zFar = CGFloat(far)
        }
        return camera
    }

    private func light(_ index: Int) throws -> SCNLight {
        guard let list = reader.root["extensions"]?["KHR_lights_punctual"]?["lights"]?.list, list.indices.contains(index) else {
            throw MeshError.malformed
        }
        let item = list[index]
        let color = item["color"]?.numbers(3) ?? [1, 1, 1]
        let intensity = item["intensity"]?.double ?? 1
        guard color.allSatisfy({ $0.isFinite && $0 >= 0 }), intensity.isFinite, intensity >= 0 else { throw MeshError.malformed }
        let light = SCNLight()
        light.color = NSColor(srgbRed: color[0], green: color[1], blue: color[2], alpha: 1)
        let range = item["range"]?.double ?? 0
        switch item["type"]?.string {
        case "point":
            light.type = .omni
            light.intensity = CGFloat(intensity * 4 * Double.pi)
        case "spot":
            let outer = item["spot"]?["outerConeAngle"]?.double ?? .pi / 4
            let inner = item["spot"]?["innerConeAngle"]?.double ?? 0
            guard outer.isFinite, inner.isFinite, outer > 0, outer <= .pi / 2, inner >= 0, inner <= outer else { throw MeshError.malformed }
            light.type = .spot
            light.intensity = CGFloat(intensity * 2 * Double.pi * (1 - cos(outer)))
            light.spotOuterAngle = CGFloat(outer * 180 / .pi)
            light.spotInnerAngle = CGFloat(inner * 180 / .pi)
        default:
            light.type = .directional
            light.intensity = CGFloat(intensity * 400)
        }
        if range.isFinite, range > 0 { light.attenuationEndDistance = CGFloat(range) }
        return light
    }

    private static func unit(_ value: Double) -> Double? {
        value.isFinite && (0...1).contains(value) ? value : nil
    }

    private static func unit(_ values: [Double]) -> [Double]? {
        values.allSatisfy { $0.isFinite && (0...1).contains($0) } ? values : nil
    }

    private func material(_ index: Int?, _ textured: Bool) throws -> SCNMaterial {
        if let index, let cached = (textured ? materials : plainMaterials)[index] { return cached }
        var item: JSON?
        if let index {
            let list = reader.list("materials")
            guard list.indices.contains(index) else { throw MeshError.malformed }
            item = list[index]
        }
        let extensions = item?["extensions"]
        let pbr = item?["pbrMetallicRoughness"]
        let gloss = extensions?["KHR_materials_pbrSpecularGlossiness"]
        let strength = extensions?["KHR_materials_emissive_strength"]?["emissiveStrength"]?.double ?? 1
        guard let base = Self.unit(pbr?["baseColorFactor"]?.numbers(4) ?? gloss?["diffuseFactor"]?.numbers(4) ?? [1, 1, 1, 1]),
              let metallic = Self.unit(pbr?["metallicFactor"]?.double ?? (gloss != nil ? 0 : 1)),
              let roughness = Self.unit(pbr?["roughnessFactor"]?.double ?? (gloss != nil ? 1 - (gloss?["glossinessFactor"]?.double ?? 1) : 1)),
              let emissive = Self.unit(item?["emissiveFactor"]?.numbers(3) ?? [0, 0, 0]),
              strength.isFinite, strength >= 0 else { throw MeshError.malformed }
        let material = SCNMaterial()
        material.lightingModel = extensions?["KHR_materials_unlit"] != nil ? .constant : .physicallyBased
        func assign(_ property: SCNMaterialProperty, _ info: JSON?, _ role: String, _ factor: Double, _ channel: Int) throws {
            guard textured, let texture = try self.texture(info) else {
                property.contents = CGFloat(factor)
                return
            }
            let key = "\(texture.image)/\(role)/\(factor)"
            property.contents = derived[key] ?? { let image = texture.raster.channel(channel, factor); derived[key] = image; return image }()
            texture.apply(to: property)
        }
        if textured, let color = try texture(pbr?["baseColorTexture"] ?? gloss?["diffuseTexture"]) {
            let key = "\(color.image)/color/\(base)"
            material.diffuse.contents = derived[key] ?? { let image = color.raster.multiplied(base); derived[key] = image; return image }()
            color.apply(to: material.diffuse)
        } else {
            material.diffuse.contents = NSColor(srgbRed: base[0], green: base[1], blue: base[2], alpha: base[3])
        }
        if textured, pbr?["metallicRoughnessTexture"] != nil {
            try assign(material.metalness, pbr?["metallicRoughnessTexture"], "metalness", metallic, 2)
            try assign(material.roughness, pbr?["metallicRoughnessTexture"], "roughness", roughness, 1)
        } else if let shine = textured ? try texture(gloss?["specularGlossinessTexture"]) : nil {
            material.metalness.contents = CGFloat(0)
            let key = "\(shine.image)/gloss/\(roughness)"
            material.roughness.contents = derived[key] ?? { let image = shine.raster.inverted(3, 1 - roughness); derived[key] = image; return image }()
            shine.apply(to: material.roughness)
        } else {
            material.metalness.contents = CGFloat(metallic)
            material.roughness.contents = CGFloat(roughness)
        }
        if let normal = textured ? try texture(item?["normalTexture"]) : nil {
            material.normal.contents = normal.raster.image
            normal.apply(to: material.normal)
            let scale = item?["normalTexture"]?["scale"]?.double ?? 1
            material.normal.intensity = scale.isFinite ? CGFloat(max(0, scale)) : 1
        }
        if let occlusion = textured ? try texture(item?["occlusionTexture"]) : nil {
            material.ambientOcclusion.contents = occlusion.raster.image
            occlusion.apply(to: material.ambientOcclusion)
        }
        if let glow = textured ? try texture(item?["emissiveTexture"]) : nil, emissive.contains(where: { $0 > 0 }) {
            let key = "\(glow.image)/emissive/\(emissive)"
            material.emission.contents = derived[key] ?? { let image = glow.raster.multiplied(emissive + [1]); derived[key] = image; return image }()
            glow.apply(to: material.emission)
        } else {
            material.emission.contents = NSColor(srgbRed: emissive[0], green: emissive[1], blue: emissive[2], alpha: 1)
        }
        material.emission.intensity = CGFloat(strength)
        if let ior = extensions?["KHR_materials_ior"]?["ior"]?.double, ior.isFinite, ior > 0 {
            let setter = NSSelectorFromString("setIndexOfRefraction:")
            if material.responds(to: setter) { material.setValue(CGFloat(ior), forKey: "indexOfRefraction") }
        }
        if let coat = extensions?["KHR_materials_clearcoat"] {
            guard let amount = Self.unit(coat["clearcoatFactor"]?.double ?? 0),
                  let polish = Self.unit(coat["clearcoatRoughnessFactor"]?.double ?? 0) else { throw MeshError.malformed }
            try assign(material.clearCoat, coat["clearcoatTexture"], "clearcoat", amount, 0)
            try assign(material.clearCoatRoughness, coat["clearcoatRoughnessTexture"], "clearcoatRoughness", polish, 0)
            if textured, let normal = try texture(coat["clearcoatNormalTexture"]) {
                material.clearCoatNormal.contents = normal.raster.image
                normal.apply(to: material.clearCoatNormal)
            }
        }
        material.isDoubleSided = item?["doubleSided"]?.bool ?? false
        switch item?["alphaMode"]?.string {
        case "MASK":
            let cutoff = item?["alphaCutoff"]?.double ?? 0.5
            guard cutoff.isFinite, (0...1).contains(cutoff) else { throw MeshError.malformed }
            material.blendMode = .alpha
            material.shaderModifiers = [.surface: "if (_surface.diffuse.a < \(String(format: "%.6f", cutoff))) { discard_fragment(); }"]
        case "BLEND":
            material.blendMode = .alpha
            material.writesToDepthBuffer = false
        default:
            material.blendMode = .replace
        }
        if let index {
            if textured { materials[index] = material } else { plainMaterials[index] = material }
        }
        return material
    }

    private func texture(_ info: JSON?) throws -> Texture? {
        guard let info, let index = info["index"]?.int, (info["texCoord"]?.int ?? 0) == 0 else { return nil }
        let list = reader.list("textures")
        guard list.indices.contains(index) else { return nil }
        let item = list[index]
        let imageIndex = item["source"]?.int ?? item["extensions"]?["EXT_texture_webp"]?["source"]?.int
        guard let imageIndex, let raster = try self.image(imageIndex) else { return nil }
        let sampler = item["sampler"]?.int.flatMap { index in
            reader.list("samplers").indices.contains(index) ? reader.list("samplers")[index] : nil
        }
        let minFilter = sampler?["minFilter"]?.int ?? 9987
        return Texture(image: imageIndex, raster: raster,
                       wrapS: sampler?["wrapS"]?.int == 33071 ? .clamp : sampler?["wrapS"]?.int == 33648 ? .mirror : .repeat,
                       wrapT: sampler?["wrapT"]?.int == 33071 ? .clamp : sampler?["wrapT"]?.int == 33648 ? .mirror : .repeat,
                       magnification: sampler?["magFilter"]?.int == 9728 ? .nearest : .linear,
                       minification: minFilter == 9728 || minFilter == 9984 ? .nearest : .linear,
                       mip: minFilter == 9987 ? .linear : minFilter == 9984 || minFilter == 9985 ? .nearest : .none,
                       transform: info["extensions"]?["KHR_texture_transform"].flatMap(Self.transform))
    }

    private static func transform(_ field: JSON) -> SCNMatrix4? {
        let offset = field["offset"]?.numbers(2) ?? [0, 0]
        let rotation = field["rotation"]?.double ?? 0
        let scale = field["scale"]?.numbers(2) ?? [1, 1]
        guard offset.allSatisfy(\.isFinite), rotation.isFinite, scale.allSatisfy(\.isFinite),
              offset != [0, 0] || rotation != 0 || scale != [1, 1] else { return nil }
        let c = cos(rotation), s = sin(rotation)
        return SCNMatrix4(m11: c * scale[0], m12: -s * scale[1], m13: 0, m14: 0,
                          m21: s * scale[0], m22: c * scale[1], m23: 0, m24: 0,
                          m31: 0, m32: 0, m33: 1, m34: 0,
                          m41: offset[0], m42: offset[1], m43: 0, m44: 1)
    }

    private func image(_ index: Int) throws -> Raster? {
        if let cached = images[index] { return cached }
        let list = reader.list("images")
        guard list.indices.contains(index) else { return nil }
        let item = list[index]
        let data: Data
        if let viewIndex = item["bufferView"]?.int {
            let view = try reader.view(viewIndex)
            guard view.length <= GLTFReader.imageLimit else { throw MeshError.oversized }
            data = view.data.subdata(in: view.offset..<(view.offset + view.length))
        } else if let uri = item["uri"]?.string {
            if uri.hasPrefix("data:") {
                guard let comma = uri.firstIndex(of: ","), uri[..<comma].hasSuffix(";base64"),
                      let decoded = Data(base64Encoded: String(uri[uri.index(after: comma)...]), options: .ignoreUnknownCharacters)
                else { return nil }
                data = decoded
            } else {
                do {
                    data = try reader.external(uri, limit: GLTFReader.imageLimit)
                } catch GLTFError.accessDenied where animate {
                    // Only interactive previews can request folder access.
                    throw GLTFError.accessDenied
                } catch {
                    return nil
                }
            }
        } else {
            return nil
        }
        guard data.count <= GLTFReader.imageLimit, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(width), (1...8192).contains(height) else { return nil }
        guard pixelBytes >= width * height * 4 else { throw MeshError.oversized }
        guard let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil), let raster = Raster(decoded) else { return nil }
        pixelBytes -= width * height * 4
        images[index] = raster
        return raster
    }

    private func animations() throws {
        var total = 0
        guard let animation = reader.list("animations").first else { return }
        let samplers = animation["samplers"]?.list ?? []
        let channels = animation["channels"]?.list ?? []
        // All tracks share the clip clock. Cache shared inputs and bound retained keys.
        var inputs = [Int: [Float]]()
        var remaining = Self.keyBudget
        var duration: Float = 0
        for channel in channels {
            try Task.checkCancellation()
            guard let index = channel["sampler"]?.int, samplers.indices.contains(index),
                  let input = samplers[index]["input"]?.int else { throw MeshError.malformed }
            if inputs[input] != nil { continue }
            let times = try reader.values(input, 1)
            guard times.count <= remaining else { throw MeshError.oversized }
            guard times.allSatisfy({ $0.isFinite && $0 >= 0 }),
                  zip(times, times.dropFirst()).allSatisfy({ $0 < $1 }) else { throw MeshError.malformed }
            inputs[input] = times
            remaining -= times.count
            duration = max(duration, times[times.count - 1])
        }
        guard duration > 0 else { return }
        for channel in channels {
            try Task.checkCancellation()
            guard let samplerIndex = channel["sampler"]?.int, samplers.indices.contains(samplerIndex),
                  let target = channel["target"], let nodeIndex = target["node"]?.int, let path = target["path"]?.string,
                  let input = samplers[samplerIndex]["input"]?.int, let outputIndex = samplers[samplerIndex]["output"]?.int,
                  path == "translation" || path == "rotation" || path == "scale" || path == "weights"
            else { throw MeshError.malformed }
            guard let node = nodes[nodeIndex] else { continue }
            let targets = path == "weights" ? morphs[nodeIndex] ?? [] : []
            let components = path == "rotation" ? 4 : path == "weights" ? targets.map(\.count).max() ?? 0 : 3
            guard components > 0 else { continue }
            guard let times = inputs[input] else { throw MeshError.malformed }
            // Morph weights are one flat scalar per key and target.
            let output = try reader.values(outputIndex, path == "weights" ? 1 : components)
            let interpolation = samplers[samplerIndex]["interpolation"]?.string ?? "LINEAR"
            guard ["LINEAR", "STEP", "CUBICSPLINE"].contains(interpolation),
                  output.count == times.count * components * (interpolation == "CUBICSPLINE" ? 3 : 1),
                  output.allSatisfy(\.isFinite) else { throw MeshError.malformed }
            let start = times[0], end = times[times.count - 1]
            let rotation = path == "rotation"
            let dense = times.count > 1 && (interpolation == "CUBICSPLINE" || (rotation && interpolation != "STEP"))
            // Clamp in Double before converting to Int, even for Float.greatestFiniteMagnitude.
            let intervals = min(Double(Self.keyLimit - 1), ceil(Double(end - start) * 30))
            let count = dense ? Int(intervals) + 1 : times.count
            let padded = count + (start > 0 ? 1 : 0) + (end < duration ? 1 : 0)
            let tracks = max(1, targets.reduce(0) { $0 + $1.count })
            guard padded <= (Self.keyBudget - total) / tracks else { throw MeshError.oversized }
            total += padded * tracks
            var samples = dense ? (0..<count).map { i in
                i == count - 1 ? end : start + (end - start) * (Float(i) / Float(count - 1))
            } : times
            if start > 0 { samples.insert(0, at: 0) }
            if end < duration { samples.append(duration) }
            var frames = [[Float]](), previous: [Float]?
            for time in samples {
                var value = GLTFAnimation.value(at: time, times: times, output: output, components: components,
                                                interpolation: interpolation, rotation: rotation)
                if rotation, let previous, zip(previous, value).reduce(0, { $0 + $1.0 * $1.1 }) < 0 {
                    value = value.map { -$0 }
                }
                guard value.allSatisfy(\.isFinite) else { throw MeshError.malformed }
                previous = value
                frames.append(value)
            }
            let keyTimes = samples.map { NSNumber(value: Double($0) / Double(duration)) }
            let mode: CAAnimationCalculationMode = interpolation == "STEP" ? .discrete : .linear
            if path == "weights" {
                for morph in targets {
                    for i in 0..<morph.count {
                        let player = CAKeyframeAnimation(keyPath: "morpher.weights[\(i)]")
                        player.values = frames.map { NSNumber(value: Double($0[i])) }
                        player.keyTimes = keyTimes
                        player.duration = CFTimeInterval(duration)
                        player.calculationMode = mode
                        player.repeatCount = .infinity
                        morph.node.addAnimation(player, forKey: "gltf.\(total).\(i)")
                    }
                }
            } else {
                let player = CAKeyframeAnimation(keyPath: ["translation": "position", "rotation": "rotation", "scale": "scale"][path]!)
                player.values = frames.map {
                    rotation ? NSValue(scnVector4: GLTFAnimation.axisAngle($0)) : NSValue(scnVector3: SCNVector3($0[0], $0[1], $0[2]))
                }
                player.keyTimes = keyTimes
                player.duration = CFTimeInterval(duration)
                player.calculationMode = mode
                player.repeatCount = .infinity
                node.addAnimation(player, forKey: "gltf.\(total)")
            }
        }
    }
}
