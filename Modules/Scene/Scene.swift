import AppKit
import SceneKit

private typealias NodeCallback = @convention(c) (UnsafeMutableRawPointer?, Int32, Int32, UnsafePointer<Float>?) -> Void
private typealias MeshCallback = @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<Float>?,
    UnsafePointer<Float>?, UnsafePointer<Float>?, UInt32, UnsafePointer<UInt32>?, UInt32,
    UnsafePointer<Float>?, UnsafePointer<UInt8>?, UInt32) -> Void
private typealias AnimationCallback = @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<Float>?, UInt32, Float) -> Void
private typealias SkinCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<Int32>?, UnsafePointer<Float>?,
    UInt32, UnsafePointer<UInt16>?, UnsafePointer<Float>?, UInt32) -> Void

@_silgen_name("orbit_scene_read")
private func readScene(_ bytes: UnsafeRawPointer?, _ size: Int, _ format: UnsafePointer<CChar>,
                       _ context: UnsafeMutableRawPointer?, _ node: NodeCallback, _ mesh: MeshCallback,
                       _ animation: AnimationCallback?, _ skin: SkinCallback?) -> Int32

private final class SceneBuilder {
    let root = SCNNode()
    var nodes: [SCNNode] = []
    var invalid = false
    var lastMesh: SCNNode?
    var pendingSkins: [(SCNNode, [Int], [NSValue], Data, Data, Int)] = []

    func addSkin(_ bones: UnsafePointer<Int32>, _ matrices: UnsafePointer<Float>, _ boneCount: Int,
                 _ indices: UnsafePointer<UInt16>, _ weights: UnsafePointer<Float>, _ vertexCount: Int) {
        guard let lastMesh, boneCount > 0, vertexCount > 0 else { return }
        let ids = (0..<boneCount).map { Int(bones[$0]) }
        let transforms = (0..<boneCount).map { i -> NSValue in
            let m = matrices.advanced(by: i * 16)
            return NSValue(scnMatrix4: SCNMatrix4(
                m11: CGFloat(m[0]), m12: CGFloat(m[1]), m13: CGFloat(m[2]), m14: CGFloat(m[3]),
                m21: CGFloat(m[4]), m22: CGFloat(m[5]), m23: CGFloat(m[6]), m24: CGFloat(m[7]),
                m31: CGFloat(m[8]), m32: CGFloat(m[9]), m33: CGFloat(m[10]), m34: CGFloat(m[11]),
                m41: CGFloat(m[12]), m42: CGFloat(m[13]), m43: CGFloat(m[14]), m44: CGFloat(m[15])))
        }
        pendingSkins.append((lastMesh, ids, transforms, Data(bytes: indices, count: vertexCount * 8),
                             Data(bytes: weights, count: vertexCount * 16), vertexCount))
    }

    func finishSkins() {
        for (node, ids, transforms, indices, weights, count) in pendingSkins {
            guard let geometry = node.geometry, ids.allSatisfy({ nodes.indices.contains($0) }) else {
                invalid = true
                continue
            }
            let indexSource = SCNGeometrySource(data: indices, semantic: .boneIndices, vectorCount: count,
                usesFloatComponents: false, componentsPerVector: 4, bytesPerComponent: 2, dataOffset: 0, dataStride: 8)
            let weightSource = SCNGeometrySource(data: weights, semantic: .boneWeights, vectorCount: count,
                usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16)
            node.skinner = SCNSkinner(baseGeometry: geometry, bones: ids.map { nodes[$0] },
                boneInverseBindTransforms: transforms, boneWeights: weightSource, boneIndices: indexSource)
        }
    }

    func animateNode(_ id: Int, _ values: UnsafePointer<Float>, _ count: Int, _ duration: Float) {
        guard nodes.indices.contains(id), count > 1, duration.isFinite, duration > 0 else { return }
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = (0..<count).map { index -> NSValue in
            let m = values.advanced(by: index * 16)
            let matrix = SCNMatrix4(m11: CGFloat(m[0]), m12: CGFloat(m[1]), m13: CGFloat(m[2]), m14: CGFloat(m[3]),
                                    m21: CGFloat(m[4]), m22: CGFloat(m[5]), m23: CGFloat(m[6]), m24: CGFloat(m[7]),
                                    m31: CGFloat(m[8]), m32: CGFloat(m[9]), m33: CGFloat(m[10]), m34: CGFloat(m[11]),
                                    m41: CGFloat(m[12]), m42: CGFloat(m[13]), m43: CGFloat(m[14]), m44: CGFloat(m[15]))
            return NSValue(scnMatrix4: matrix)
        }
        animation.duration = CFTimeInterval(duration)
        animation.calculationMode = .linear
        animation.repeatCount = .infinity
        nodes[id].addAnimation(animation, forKey: "scene")
    }

    func addNode(_ id: Int, _ parent: Int, _ m: UnsafePointer<Float>) {
        guard id == nodes.count, parent < id, parent >= -1 else { invalid = true; return }
        let node = SCNNode()
        node.transform = SCNMatrix4(m11: CGFloat(m[0]), m12: CGFloat(m[1]), m13: CGFloat(m[2]), m14: CGFloat(m[3]),
                                    m21: CGFloat(m[4]), m22: CGFloat(m[5]), m23: CGFloat(m[6]), m24: CGFloat(m[7]),
                                    m31: CGFloat(m[8]), m32: CGFloat(m[9]), m33: CGFloat(m[10]), m34: CGFloat(m[11]),
                                    m41: CGFloat(m[12]), m42: CGFloat(m[13]), m43: CGFloat(m[14]), m44: CGFloat(m[15]))
        if parent == -1 { root.addChildNode(node) } else { nodes[parent].addChildNode(node) }
        nodes.append(node)
    }

    func addMesh(_ id: Int, _ positions: UnsafePointer<Float>, _ normals: UnsafePointer<Float>?,
                 _ uv: UnsafePointer<Float>?, _ count: Int, _ indices: UnsafePointer<UInt32>,
                 _ indexCount: Int, _ color: UnsafePointer<Float>?, _ texture: UnsafePointer<UInt8>?, _ textureSize: Int) {
        guard nodes.indices.contains(id), count > 0, indexCount > 0, indexCount % 3 == 0 else {
            invalid = true
            return
        }
        func source(_ ptr: UnsafePointer<Float>, _ components: Int, _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: Data(bytes: ptr, count: count * components * MemoryLayout<Float>.size),
                              semantic: semantic, vectorCount: count, usesFloatComponents: true,
                              componentsPerVector: components, bytesPerComponent: 4, dataOffset: 0, dataStride: components * 4)
        }
        var sources = [source(positions, 3, .vertex)]
        if let normals { sources.append(source(normals, 3, .normal)) }
        if let uv { sources.append(source(uv, 2, .texcoord)) }
        let element = SCNGeometryElement(data: Data(bytes: indices, count: indexCount * 4), primitiveType: .triangles,
                                         primitiveCount: indexCount / 3, bytesPerIndex: 4)
        let geometry = SCNGeometry(sources: sources, elements: [element])
        let material = SCNMaterial()
        material.isDoubleSided = true
        material.lightingModel = .blinn
        material.diffuse.contents = NSColor(srgbRed: 0.91, green: 0.89, blue: 0.84, alpha: 1)
        if let color, color[3] > 0, (0..<4).allSatisfy({ color[$0].isFinite }) {
            material.diffuse.contents = NSColor(srgbRed: CGFloat(min(1, max(0, color[0]))),
                green: CGFloat(min(1, max(0, color[1]))), blue: CGFloat(min(1, max(0, color[2]))), alpha: 1)
        }
        if let texture, textureSize > 0,
           let image = NSImage(data: Data(bytes: texture, count: textureSize)),
           let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0,
           rep.pixelsWide <= 8192, rep.pixelsHigh <= 8192,
           rep.pixelsWide * rep.pixelsHigh <= 16 * 1024 * 1024 {
            material.diffuse.contents = image
        }
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        nodes[id].addChildNode(node)
        lastMesh = node
    }
}

@_cdecl("orbit_scene_v1")
public func orbitScene(_ data: UnsafeRawPointer?, _ size: Int, _ format: UnsafePointer<CChar>, _ animate: Bool,
                       _ output: UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32 {
    guard let data, size > 0, size <= 64 * 1024 * 1024 else { return 1 }
    if Task.isCancelled { return 2 }
    let builder = SceneBuilder()
    let context = Unmanaged.passUnretained(builder).toOpaque()
    let status = readScene(data, size, format, context, { context, id, parent, matrix in
        guard let context, let matrix else { return }
        Unmanaged<SceneBuilder>.fromOpaque(context).takeUnretainedValue().addNode(Int(id), Int(parent), matrix)
    }, { context, id, positions, normals, uv, count, indices, indexCount, color, texture, textureSize in
        guard let context, let positions, let indices else { return }
        Unmanaged<SceneBuilder>.fromOpaque(context).takeUnretainedValue().addMesh(
            Int(id), positions, normals, uv, Int(count), indices, Int(indexCount), color, texture, Int(textureSize))
    }, animate ? { context, id, values, count, duration in
        guard let context, let values else { return }
        Unmanaged<SceneBuilder>.fromOpaque(context).takeUnretainedValue().animateNode(Int(id), values, Int(count), duration)
    } : nil, { context, bones, matrices, boneCount, indices, weights, vertexCount in
        guard let context, let bones, let matrices, let indices, let weights else { return }
        Unmanaged<SceneBuilder>.fromOpaque(context).takeUnretainedValue().addSkin(
            bones, matrices, Int(boneCount), indices, weights, Int(vertexCount))
    })
    if Task.isCancelled { return 2 }
    builder.finishSkins()
    guard status == 0, !builder.invalid else { return status == 0 ? 1 : status }
    output.pointee = Unmanaged.passRetained(builder.root).toOpaque()
    return 0
}
