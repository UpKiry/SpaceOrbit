import CoreGraphics
import Foundation
import QuartzCore
import SceneKit
import simd

/// glTF 2.0 module checks: routing, hierarchy, materials, animation, skins, morphs, external buffers and limits.
enum GLTFChecks {
    /// One triangle in a base64 buffer, so a malformed variant only changes the field under test.
    private static func asset(version: String = "2.0", required: String = "", node: String = "\"mesh\":0",
                              primitive: String = "\"attributes\":{\"POSITION\":0},\"indices\":1",
                              position: String = "\"bufferView\":0,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\"",
                              indices: [UInt16] = [0, 1, 2]) -> String {
        var buffer = Data()
        for value in [Float(0), 0, 0, 1, 0, 0, 0, 1, 0] {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { buffer.append(contentsOf: $0) }
        }
        for value in indices { withUnsafeBytes(of: value.littleEndian) { buffer.append(contentsOf: $0) } }
        return """
        {"asset":{"version":"\(version)"},\(required)"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"name":"Tri",\(node)}],
        "meshes":[{"primitives":[{"material":0,\(primitive)}]}],
        "materials":[{"pbrMetallicRoughness":{"metallicFactor":0,"roughnessFactor":1}}],
        "accessors":[{\(position)},{"bufferView":1,"componentType":5123,"count":\(indices.count),"type":"SCALAR"}],
        "bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":\(indices.count * 2)}],
        "buffers":[{"byteLength":\(buffer.count),"uri":"data:application/octet-stream;base64,\(buffer.base64EncodedString())"}]}
        """
    }

    /// Wraps JSON in a binary container, with the header fields the malformed cases change.
    private static func container(_ json: String, magic: String = "glTF", version: UInt32 = 2, length: UInt32? = nil) -> Data {
        var text = Data(json.utf8)
        while text.count % 4 != 0 { text.append(0x20) }
        var data = Data(magic.utf8)
        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append(version)
        append(length ?? UInt32(20 + text.count))
        append(UInt32(text.count))
        append(0x4E4F534A)
        return data + text
    }

    private static func rejects(_ name: String, _ bytes: Data, _ expected: MeshError, in directory: URL) throws {
        let url = directory.appendingPathComponent(name)
        try bytes.write(to: url)
        do {
            _ = try SpatialScene(url: url)
            preconditionFailure("\(name) was accepted")
        } catch let error as MeshError {
            precondition(String(describing: error) == String(describing: expected), "\(name) threw \(error)")
        }
    }

    /// The image behind a material property, or nil when it holds something else.
    private static func image(_ property: SCNMaterialProperty) -> CGImage? {
        guard let contents = property.contents, CFGetTypeID(contents as AnyObject) == CGImage.typeID else { return nil }
        return unsafeBitCast(contents as AnyObject, to: CGImage.self)
    }

    /// The 4x4 samples behind a material property, in file order.
    private static func pixels(_ property: SCNMaterialProperty) -> [UInt8] {
        guard let raster = image(property) else { preconditionFailure("texture is not an image") }
        precondition(raster.width == 4 && raster.height == 4, "texture size")
        var bytes = [UInt8](repeating: 0, count: 64)
        let context = CGContext(data: &bytes, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        context.draw(raster, in: CGRect(x: 0, y: 0, width: 4, height: 4))
        return bytes
    }

    private static func players(_ node: SCNNode) -> [CAKeyframeAnimation] {
        node.animationKeys.compactMap { node.animation(forKey: $0) as? CAKeyframeAnimation }
    }

    // Exercise each clip independently without editing the manual GLB.
    private static func showcaseVariants(_ url: URL, in directory: URL) throws -> [SCNNode] {
        let bytes = try Data(contentsOf: url)
        let length = bytes.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 12, as: UInt32.self)) }
        var doc = try JSONSerialization.jsonObject(with: bytes.subdata(in: 20..<(20 + length))) as! [String: Any]
        let clips = doc["animations"] as! [[String: Any]]
        let binary = bytes.dropFirst(28 + length)
        var buffers = doc["buffers"] as! [[String: Any]]
        buffers[0]["uri"] = "data:application/octet-stream;base64," + binary.base64EncodedString()
        doc["buffers"] = buffers
        var meshes = doc["meshes"] as! [[String: Any]]
        meshes[5]["weights"] = [0.25, 0.75]
        doc["meshes"] = meshes
        func load(_ name: String) throws -> SCNNode {
            let file = directory.appendingPathComponent(name + ".gltf")
            try JSONSerialization.data(withJSONObject: doc).write(to: file)
            return try SpatialScene(url: file).content
        }
        doc["animations"] = [clips[1]]
        let second = try load("joint")
        let base = second.childNode(withName: "Morph", recursively: true)!.childNodes[0]
        precondition(base.morpher?.weight(forTargetAt: 0) == 0.25, "mesh default")
        var nodes = doc["nodes"] as! [[String: Any]]
        nodes[8]["weights"] = [0.5, 0.5]
        doc["nodes"] = nodes
        doc["animations"] = [clips[2]]
        let third = try load("weights")
        let overrideNode = third.childNode(withName: "Morph", recursively: true)!.childNodes[0]
        precondition(overrideNode.morpher?.weight(forTargetAt: 0) == 0.5, "node override")

        var views = doc["bufferViews"] as! [[String: Any]]
        var accessors = doc["accessors"] as! [[String: Any]]
        var clip = clips[0]
        var samplers = clip["samplers"] as! [[String: Any]]
        func replaceTimes(_ index: Int, _ times: [Float]) {
            let data = times.withUnsafeBytes { Data($0) }
            buffers.append(["byteLength": data.count, "uri": "data:application/octet-stream;base64," + data.base64EncodedString()])
            views.append(["buffer": buffers.count - 1, "byteLength": data.count])
            accessors.append(["bufferView": views.count - 1, "componentType": 5126, "type": "SCALAR", "count": times.count])
            samplers[index]["input"] = accessors.count - 1
            clip["samplers"] = samplers
            doc["animations"] = [clip]
            doc["buffers"] = buffers
            doc["bufferViews"] = views
            doc["accessors"] = accessors
        }
        replaceTimes(1, [1, 2, 3])
        let offset = try load("offset")
        let tracks = players(offset.childNode(withName: "Spinner", recursively: true)!)
        let position = tracks.first { $0.keyPath == "position" }!
        precondition(position.duration == 4 && position.keyTimes?.map { $0.doubleValue } == [0, 0.25, 0.5, 0.75, 1])
        replaceTimes(0, [0, 1, 2, 3, .greatestFiniteMagnitude])
        let long = try load("long")
        let turn = players(long.childNode(withName: "Spinner", recursively: true)!)
        precondition(turn.first { $0.keyPath == "rotation" }?.values?.count == 4096)
        replaceTimes(0, [0, 1, 2, 3, .infinity])
        try rejects("invalid-time.gltf", JSONSerialization.data(withJSONObject: doc), .malformed, in: directory)
        return [second, third]
    }

    private static func checkShowcase(in directory: URL) throws {
        let showcase = URL(fileURLWithPath: "Tests/Manual/glTF/Showcase.glb")
        let bytes = try Data(contentsOf: showcase).count
        let scene = try SpatialScene(url: showcase)
        let info = scene.info!
        precondition(info.triangles == 84 && info.bytes == bytes && info.lengthUnit == .meters, "Showcase info")
        precondition(info.dimensions.count == 3
                     && zip(info.dimensions, [6.3, 4.85, 2.0]).allSatisfy { abs($0 - $1) < 1e-3 },
                     "Showcase dimensions \(info.dimensions)")
        precondition(scene.scene.lightingEnvironment.contents != nil, "image based lighting")

        let content = scene.scene.rootNode.childNodes[0]
        precondition(content.childNodes.count == 1 && content.childNodes[0].name == "Rig", "content root")
        let rig = content.childNodes[0]
        let names = rig.childNodes.map { $0.name ?? "" }
        precondition(names == ["Cube", "Glass", "Cutout", "Spinner", "Joint0", "Skinned", "Morph", "Lines", "Points", "Camera", "Sun"],
                     "Rig children \(names)")
        let nodes = Dictionary(uniqueKeysWithValues: rig.childNodes.map { ($0.name ?? "", $0) })
        func part(_ name: String) -> SCNNode { nodes[name]!.childNodes[0] }

        // Textured metal cube: geometry sources, material maps and their exact samples.
        let cube = part("Cube").geometry!
        precondition(cube.sources(for: .vertex)[0].vectorCount == 24 && cube.sources(for: .normal)[0].vectorCount == 24
                     && cube.sources(for: .texcoord)[0].vectorCount == 24, "Cube sources")
        precondition(cube.elements[0].primitiveType == .triangles && cube.elements[0].primitiveCount == 12, "Cube faces")
        let metal = cube.materials[0]
        precondition(metal.lightingModel == .physicallyBased, "Cube lighting model")
        precondition(pixels(metal.diffuse).prefix(4).elementsEqual([255, 140, 0, 255]), "diffuse sample")
        precondition(pixels(metal.metalness)[0] == 255 && pixels(metal.roughness)[0] == 77, "metallic-roughness channels")
        precondition(pixels(metal.normal).count == 64 && pixels(metal.ambientOcclusion).count == 64, "normal and occlusion maps")

        // Blended glass and alpha-tested cutout.
        let glass = part("Glass").geometry!.materials[0]
        precondition(glass.blendMode == .alpha && !glass.writesToDepthBuffer && glass.isDoubleSided, "Glass blending")
        let cutout = part("Cutout").geometry!.materials[0]
        precondition(cutout.blendMode == .alpha && !(cutout.shaderModifiers?[.surface] ?? "").isEmpty, "Cutout mask")

        // Animations: stepped keys, dense rotation sampling and morph weights.
        precondition(players(nodes["Cutout"]!).isEmpty && players(part("Morph")).isEmpty, "only the first clip plays")
        let variants = try showcaseVariants(showcase, in: directory)
        let step = players(variants[0].childNode(withName: "Cutout", recursively: true)!)
        precondition(step.count == 1 && step[0].calculationMode == .discrete && step[0].values?.count == 3, "Cutout animation")
        let spin = part("Spinner").geometry!
        precondition(spin.sources(for: .vertex)[0].vectorCount == 12 && !spin.sources(for: .color).isEmpty, "Spinner geometry")
        let turn = players(nodes["Spinner"]!)
        precondition(turn.count == 2, "Spinner animation count")
        let rotation = turn.first { $0.keyPath == "rotation" }!
        let position = turn.first { $0.keyPath == "position" }!
        precondition(rotation.values?.count == 121 && rotation.duration == 4, "Spinner rotation")
        precondition(position.values?.count == 3, "Spinner position")
        precondition(turn.allSatisfy { $0.keyTimes?.first?.doubleValue == 0 && $0.keyTimes?.last?.doubleValue == 1 }, "Spinner key times")
        let joint = nodes["Joint0"]!.childNodes
        precondition(joint.count == 1 && joint[0].name == "Joint1", "Joint0 children")
        let bend = players(variants[0].childNode(withName: "Joint1", recursively: true)!)
        precondition(bend.count == 1 && bend[0].values?.count == 61, "Joint1 animation")

        // Skin: two joints, and the skinned node keeps the identity transform.
        precondition(nodes["Skinned"]!.simdTransform == matrix_identity_float4x4, "Skinned transform")
        let skin = part("Skinned")
        precondition(!skin.geometry!.sources(for: .boneWeights).isEmpty && !skin.geometry!.sources(for: .boneIndices).isEmpty,
                     "Skinned sources")
        precondition(skin.skinner?.bones.count == 2 && skin.skinner?.bones.map { $0.name ?? "" } == ["Joint0", "Joint1"],
                     "Skinned bones")

        // Morph targets and their per-target weight animations.
        let morph = part("Morph")
        precondition(morph.morpher?.targets.count == 2 && morph.morpher?.weight(forTargetAt: 0) == 0
                     && morph.morpher?.weight(forTargetAt: 1) == 0, "Morph targets")
        let weights = players(variants[1].childNode(withName: "Morph", recursively: true)!.childNodes[0])
        precondition(Set(weights.compactMap(\.keyPath)) == ["morpher.weights[0]", "morpher.weights[1]"],
                     "Morph key paths")
        precondition(weights.count == 2 && weights.allSatisfy { $0.values?.count == 4 }, "Morph values")

        // Unlit lines and points, plus the file camera and light.
        let lines = part("Lines").geometry!
        precondition(lines.elements[0].primitiveType == .line && lines.elements[0].primitiveCount == 3, "Lines")
        precondition(lines.materials[0].lightingModel == .constant, "Lines lighting model")
        let points = part("Points").geometry!
        precondition(points.elements[0].primitiveType == .point && points.elements[0].primitiveCount == 8, "Points")
        precondition(nodes["Camera"]!.camera != nil, "file camera")
        precondition(nodes["Sun"]!.light?.type == .directional, "file light")

        // Thumbnails keep no animation.
        let thumbnail = try SpatialScene(url: showcase, purpose: .thumbnail)
        precondition(thumbnail.info == nil, "thumbnail info")
        var animated = thumbnail.scene.rootNode.animationKeys.count
        thumbnail.scene.rootNode.enumerateChildNodes { node, _ in animated += node.animationKeys.count }
        precondition(animated == 0, "thumbnail animations")
    }

    private static func checkPalette() throws {
        let palette = URL(fileURLWithPath: "Tests/Manual/glTF/Palette.gltf")
        let external = try SpatialScene(url: palette)
        precondition((external.content as? ResourceListing)?.loadedResources == ["Palette.bin", "Palette.png"])
        let embedded = try SpatialScene(url: palette.deletingLastPathComponent().appendingPathComponent("PaletteEmbedded.gltf"))
        precondition((embedded.content as? ResourceListing)?.loadedResources == [])
        try checkPaletteGeometry(palette)
        try checkPaletteGeometry(URL(fileURLWithPath: "Tests/Manual/glTF/PaletteEmbedded.gltf"))
    }

    private static func checkPaletteGeometry(_ palette: URL) throws {
        let quad = try SpatialScene(url: palette).scene.rootNode.childNodes[0].childNodes[0].childNodes[0].geometry!
        precondition(quad.sources(for: .vertex)[0].vectorCount == 4 && quad.elements[0].primitiveCount == 2, "Palette geometry")
        let base = quad.materials[0].diffuse
        guard let swatch = image(base) else { preconditionFailure("Palette texture is not an image") }
        precondition(swatch.width == 8 && swatch.height == 8, "Palette texture size")
        precondition(!CATransform3DIsIdentity(base.contentsTransform), "Palette texture transform")
        precondition(base.wrapS == .repeat, "Palette wrap mode")

    }

    private static func checkExternalResources(in directory: URL) throws {
        let palette = URL(fileURLWithPath: "Tests/Manual/glTF/Palette.gltf")
        let assets = directory.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let nested = directory.appendingPathComponent("nested.gltf")
        precondition(GLTFFolder.matches(directory, model: nested))
        precondition(!GLTFFolder.matches(assets, model: nested))
        precondition(!GLTFFolder.matches(directory.deletingLastPathComponent(), model: nested))
        precondition(GLTFFolder.key(for: nested) == GLTFFolder.key(for: directory.appendingPathComponent("other.gltf")))
        precondition(GLTFFolder.key(for: nested) != GLTFFolder.key(for: assets.appendingPathComponent("nested.gltf")))
        var source = try String(contentsOf: palette, encoding: .utf8)
        for file in ["Palette.bin", "Palette.png"] {
            try FileManager.default.copyItem(at: palette.deletingLastPathComponent().appendingPathComponent(file),
                                             to: assets.appendingPathComponent(file))
            source = source.replacingOccurrences(of: file, with: "assets/" + file)
        }
        try Data(source.utf8).write(to: nested)
        try checkPaletteGeometry(nested)
        let scene = try SpatialScene(url: nested)
        precondition((scene.content as? ResourceListing)?.loadedResources == ["assets/Palette.bin", "assets/Palette.png"])
        UserDefaults.standard.set(Data([1]), forKey: GLTFFolder.key(for: nested))
        precondition(GLTFFolder.hasGrant(for: nested))
        GLTFFolder.revoke(for: directory.appendingPathComponent("other.gltf"))
        precondition(!GLTFFolder.hasGrant(for: nested))

        // External resources live next to the asset: a missing buffer fails, a missing texture only drops the map.
        for (folder, files) in [("alone", ["Palette.gltf"]), ("partial", ["Palette.gltf", "Palette.bin"])] {
            let target = directory.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            for file in files {
                try FileManager.default.copyItem(at: palette.deletingLastPathComponent().appendingPathComponent(file),
                                                 to: target.appendingPathComponent(file))
            }
        }
        do {
            _ = try SpatialScene(url: directory.appendingPathComponent("alone/Palette.gltf"))
            preconditionFailure("Bufferless glTF accepted")
        } catch MeshError.malformed {}
        let alone = directory.appendingPathComponent("alone")
        let other = directory.appendingPathComponent("partial")
        try FileManager.default.createSymbolicLink(at: alone.appendingPathComponent("Palette.bin"),
                                                   withDestinationURL: other.appendingPathComponent("Palette.bin"))
        try FileManager.default.createSymbolicLink(at: alone.appendingPathComponent("linked"), withDestinationURL: other)
        let json = try String(contentsOf: palette, encoding: .utf8)
        for (index, path) in ["Palette.bin", "linked/Palette.bin", "%2E%2E/partial/Palette.bin", "%2FPalette.bin"].enumerated() {
            let variant = json.replacingOccurrences(of: "Palette.bin", with: path)
            try rejects("path-\(index).gltf", Data(variant.utf8), .malformed, in: alone)
        }
        let partial = try SpatialScene(url: directory.appendingPathComponent("partial/Palette.gltf"))
        precondition((partial.content as? ResourceListing)?.loadedResources == ["Palette.bin"])
        let textureless = partial.scene.rootNode.childNodes[0].childNodes[0].childNodes[0].geometry!.materials[0].diffuse
        precondition(image(textureless) == nil, "missing image still produced a texture")
    }

    private static func checkInvalid(in directory: URL) throws {
        let valid = asset()
        let generated = directory.appendingPathComponent("valid.gltf")
        try Data(valid.utf8).write(to: generated)
        let validGLB = container(valid)
        let packaged = directory.appendingPathComponent("valid.glb")
        try validGLB.write(to: packaged)
        // The generated fixtures must load, so every rejection below proves the field under test.
        let plain = try SpatialScene(url: generated)
        let packed = try SpatialScene(url: packaged)
        precondition(plain.info?.triangles == 1 && packed.info?.triangles == 1, "generated fixtures")

        try rejects("broken.gltf", Data("{".utf8), .malformed, in: directory)
        try rejects("version.gltf", Data(asset(version: "1.0").utf8), .malformed, in: directory)
        try rejects("accessor.gltf", Data(asset(position: "\"bufferView\":0,\"byteOffset\":64,\"componentType\":5126,\"count\":3,\"type\":\"VEC3\"").utf8),
                     .malformed, in: directory)
        try rejects("index.gltf", Data(asset(indices: [0, 1, 7]).utf8), .malformed, in: directory)
        try rejects("cycle.gltf", Data(asset(node: "\"mesh\":0,\"children\":[0]").utf8), .malformed, in: directory)
        try rejects("magic.glb", container(valid, magic: "GLTF"), .malformed, in: directory)
        try rejects("revision.glb", container(valid, version: 1), .malformed, in: directory)
        try rejects("length.glb", container(valid, length: 21), .malformed, in: directory)
        try rejects("required.gltf", Data(asset(required: "\"extensionsRequired\":[\"KHR_draco_mesh_compression\"],").utf8),
                     .unsupportedExtension, in: directory)
        try rejects("draco.gltf", Data(asset(primitive: "\"attributes\":{\"POSITION\":0},\"extensions\":{\"KHR_draco_mesh_compression\":{}}").utf8),
                     .unsupportedExtension, in: directory)

        let foreign = directory.appendingPathComponent("sample.json")
        try Data(valid.utf8).write(to: foreign)
        do { _ = try GLTFDecoder().geometry(at: foreign); preconditionFailure("Foreign suffix accepted") }
        catch MeshError.unsupported {}

        let huge = directory.appendingPathComponent("huge.glb")
        try validGLB.write(to: huge)
        let file = try FileHandle(forWritingTo: huge)
        try file.truncate(atOffset: 64 * 1024 * 1024 + 1)
        try file.close()
        do { _ = try SpatialScene(url: huge); preconditionFailure("Oversized glTF accepted") }
        catch MeshError.oversized {}
    }

    static func run(in directory: URL) throws {
        precondition(Module.resolve("GLB") == .gltf && Module.resolve("gltf") == .gltf && !Module.gltf.bundled)
        try checkShowcase(in: directory)
        try checkPalette()
        try checkExternalResources(in: directory)
        try checkInvalid(in: directory)
        print("OK glTF module, showcase scene, materials, animation, skin, morph targets, external resources and invalid inputs")
    }
}
