import AppKit
import SceneKit
import ModelIO
import SceneKit.ModelIO

protocol SpatialDecoder {
    func geometry(at url: URL) throws -> SCNNode
}

struct MeshDecoder: SpatialDecoder {
    func geometry(at url: URL) throws -> SCNNode {
        let ext = url.pathExtension.lowercased()
        try validateModel(url)
        let root = SCNNode()
        if ext == "obj" || ext == "ply" {
            guard MDLAsset.canImportFileExtension(ext) else { throw MeshError.unsupported }
            let asset = MDLAsset(url: url)
            let meshes = asset.childObjects(of: MDLMesh.self) as? [MDLMesh] ?? []
            var remaining = Triangles.limit * 3
            for mesh in meshes {
                try Task.checkCancellation()
                guard mesh.vertexCount <= remaining else { throw MeshError.oversized }
                remaining -= mesh.vertexCount
                if mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeNormal) == nil {
                    mesh.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.85)
                }
                let geometry = SCNGeometry(mdlMesh: mesh)
                if geometry.materials.isEmpty || mesh.submeshes?.compactMap({ ($0 as? MDLSubmesh)?.material }).isEmpty == true {
                    geometry.materials = [matte()]
                }
                geometry.materials.forEach { $0.isDoubleSided = true }
                root.addChildNode(SCNNode(geometry: geometry))
            }
        }
        // If Model I/O cannot reopen the URL, parse the granted file directly.
        if root.childNodes.isEmpty {
            let mesh = try Triangles.decode(Data(contentsOf: url), format: ext)
            root.addChildNode(mesh.node())
        }
        return root
    }
}

func validateModel(_ url: URL) throws {
    let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard info.isRegularFile == true, let bytes = info.fileSize, bytes > 0 else { throw MeshError.malformed }
    guard bytes <= 64 * 1024 * 1024 else { throw MeshError.oversized }
}

extension Triangles {
    func node() -> SCNNode {
        func source(_ points: [Point], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: points.withUnsafeBytes { Data($0) }, semantic: semantic,
                              vectorCount: points.count, usesFloatComponents: true, componentsPerVector: 3,
                              bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<Point>.stride)
        }
        // The decoder already writes three consecutive vertices per face.
        let faces = SCNGeometryElement(data: nil, primitiveType: .triangles,
                                       primitiveCount: positions.count / 3, bytesPerIndex: 0)
        let geometry = SCNGeometry(sources: [source(positions, .vertex), source(normals, .normal)],
                                   elements: [faces])
        geometry.materials = [matte()]
        return SCNNode(geometry: geometry)
    }
}

private func matte() -> SCNMaterial {
    let material = SCNMaterial()
    material.diffuse.contents = NSColor(srgbRed: 0.91, green: 0.89, blue: 0.84, alpha: 1)
    material.lightingModel = .blinn
    material.specular.contents = NSColor(white: 0.12, alpha: 1)
    material.isDoubleSided = true
    return material
}

struct SpatialScene {
    let scene = SCNScene()
    let camera = SCNNode()

    enum Purpose { case preview, thumbnail }

    init(url: URL, purpose: Purpose = .preview) throws {
        guard let module = Module.resolve(url.pathExtension), module.bundled else { throw MeshError.unsupported }
        let decoder: any SpatialDecoder
        switch module {
        case .mesh: decoder = MeshDecoder()
        case .cad: decoder = CADDecoder()
        default: throw MeshError.unsupported
        }
        let model = try decoder.geometry(at: url)
        try Task.checkCancellation()
        let (center, rawRadius) = model.boundingSphere
        let radius = CGFloat(rawRadius)
        guard radius.isFinite, radius > 0, (1 / radius).isFinite,
              [center.x,center.y,center.z].allSatisfy({ ($0 / radius).isFinite }) else { throw MeshError.malformed }
        model.pivot = SCNMatrix4MakeTranslation(center.x, center.y, center.z)
        model.scale = SCNVector3(1/radius,1/radius,1/radius)
        if module == .cad || url.pathExtension.lowercased() == "stl" { model.eulerAngles.x = -.pi / 2 }
        scene.rootNode.addChildNode(model)
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 38
        camera.camera?.zNear = 0.01
        camera.camera?.zFar = 100
        if purpose == .preview {
            camera.camera?.screenSpaceAmbientOcclusionIntensity = 1.2
            camera.camera?.screenSpaceAmbientOcclusionRadius = 0.08
        }
        camera.position = SCNVector3(2.2,1.6,2.7)
        camera.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(camera)
        func light(_ type: SCNLight.LightType, _ intensity: CGFloat, _ position: SCNVector3) {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = type
            node.light?.intensity = intensity
            node.position = position
            node.look(at: SCNVector3Zero)
            scene.rootNode.addChildNode(node)
        }
        light(.ambient, 340, SCNVector3(0,1,0))
        light(.directional, 760, SCNVector3(-2,4,3))
        light(.directional, 420, SCNVector3(3,2,-3))
    }
}
