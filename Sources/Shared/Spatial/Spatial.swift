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
        var sources = [source(positions, .vertex), source(normals, .normal)]
        let material = matte()
        if hasColors {
            // SceneKit interprets vertex colors as linear RGB: convert the stored sRGB values.
            sources.append(source(colors.map(linearized), .color))
            material.diffuse.contents = NSColor.white
        }
        let geometry = SCNGeometry(sources: sources, elements: [faces])
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }
}

private func linearized(_ color: Point) -> Point {
    func channel(_ value: Float) -> Float {
        let clamped = min(max(value, 0), 1)
        return clamped <= 0.04045 ? clamped / 12.92 : powf((clamped + 0.055) / 1.055, 2.4)
    }
    return Point(channel(color.x), channel(color.y), channel(color.z))
}

private func matte() -> SCNMaterial {
    let material = SCNMaterial()
    material.diffuse.contents = NSColor(srgbRed: 0.91, green: 0.89, blue: 0.84, alpha: 1)
    material.lightingModel = .blinn
    material.specular.contents = NSColor(white: 0.12, alpha: 1)
    material.isDoubleSided = true
    return material
}

enum LoadingStage: Int, Sendable {
    case reading = 1, preparing, generating, exporting, building, framing

    var title: String {
        switch self {
        case .reading: "正在读取文件"
        case .preparing: "正在准备引擎"
        case .generating: "正在生成模型"
        case .exporting: "正在提取网格"
        case .building: "正在构建场景"
        case .framing: "正在调整视角"
        }
    }
}

typealias LoadingReport = @Sendable (LoadingStage) -> Void

/// A soft studio gradient for image based lighting, so metallic surfaces have something to reflect.
private let studioEnvironment: CGImage = {
    let width = 64, height = 32
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
    let colors = [CGColor(red: 0.30, green: 0.29, blue: 0.28, alpha: 1),
                  CGColor(red: 0.78, green: 0.78, blue: 0.80, alpha: 1),
                  CGColor(red: 1, green: 1, blue: 1, alpha: 1)] as CFArray
    let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.5, 1])!
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
    return context.makeImage()!
}()

struct ModelInfo {
    let dimensions: [CGFloat]
    let triangles: Int
    let bytes: Int?
    let millimeters: Bool

    init(model: SCNNode, url: URL) {
        // Capture source axes before the preview normalizes and rotates the model.
        let (low, high) = model.boundingBox
        dimensions = [high.x - low.x, high.y - low.y, high.z - low.z]
        var count = 0
        model.enumerateChildNodes { node, _ in
            for element in node.geometry?.elements ?? [] {
                if element.primitiveType == .triangles || element.primitiveType == .triangleStrip {
                    count += element.primitiveCount
                }
            }
        }
        triangles = count
        bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        millimeters = ["3mf", "step", "stp", "igs", "iges", "sculta"].contains(url.pathExtension.lowercased())
    }
}

struct SpatialScene {
    let info: ModelInfo?
    let content: SCNNode
    let scene = SCNScene()
    let camera = SCNNode()

    enum Purpose { case preview, thumbnail }

    init(url: URL, purpose: Purpose = .preview, report: @escaping LoadingReport = { _ in }) throws {
        guard let module = Module.resolve(url.pathExtension) else { throw MeshError.unsupported }
        let decoder: any SpatialDecoder
        switch module {
        case .mesh: decoder = MeshDecoder()
        case .sculta: decoder = ScultaDecoder(report: report)
        case .cad: decoder = CADDecoder()
        case .manufacturing: decoder = ThreeMFDecoder()
        case .gltf: decoder = GLTFDecoder(animate: purpose == .preview)
        case .scene: decoder = SceneDecoder(animate: purpose == .preview)
        case .cloud: decoder = PointCloudDecoder()
        case .toolpath: decoder = GCodeDecoder()
        default: throw MeshError.unsupported
        }
        try Task.checkCancellation()
        if module != .sculta { report(.generating) }
        let model = try decoder.geometry(at: url)
        try Task.checkCancellation()
        report(.framing)
        content = model
        info = purpose == .preview ? ModelInfo(model: model, url: url) : nil
        let (center, rawRadius) = model.boundingSphere
        let radius = CGFloat(rawRadius)
        guard radius.isFinite, radius > 0, (1 / radius).isFinite,
              [center.x,center.y,center.z].allSatisfy({ ($0 / radius).isFinite }) else { throw MeshError.malformed }
        model.pivot = SCNMatrix4MakeTranslation(center.x, center.y, center.z)
        model.scale = SCNVector3(1/radius,1/radius,1/radius)
        if module == .sculta || module == .cad || module == .manufacturing || url.pathExtension.lowercased() == "stl" { model.eulerAngles.x = -.pi / 2 }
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
        if module == .gltf {
            // Physically based materials need reflections; lights authored in the file replace the default pair.
            var fileLights = false
            model.enumerateChildNodes { node, _ in if node.light != nil { fileLights = true } }
            scene.lightingEnvironment.contents = studioEnvironment
            scene.lightingEnvironment.intensity = 0.9
            light(.ambient, fileLights ? 40 : 120, SCNVector3(0,1,0))
            if !fileLights {
                light(.directional, 620, SCNVector3(-2,4,3))
                light(.directional, 300, SCNVector3(3,2,-3))
            }
        } else {
            light(.ambient, 340, SCNVector3(0,1,0))
            light(.directional, 760, SCNVector3(-2,4,3))
            light(.directional, 420, SCNVector3(3,2,-3))
        }
    }
}
