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
    enum LengthUnit: String {
        case millimeters = "mm"
        case meters = "m"
    }

    let lengthUnit: LengthUnit?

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
        switch url.pathExtension.lowercased() {
        case "3mf", "step", "stp", "igs", "iges", "sculta", "gcode", "gco":
            lengthUnit = .millimeters
        case "gltf", "glb":
            lengthUnit = .meters
        default:
            lengthUnit = nil
        }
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
        guard OrbitPreferences.isEnabled(module.rawValue) else {
            throw NSError(domain: "dev.spaceorbit.modules", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "\(module.rawValue) 模块已停用。请在 SpaceOrbit 的扩展管理中启用。"
            ])
        }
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

import simd

/// Stored only in the preview extension's own defaults domain.
struct MeshDisplayPreferences {
    var defaults: UserDefaults = .standard
    private let modeKey = "mesh.displayMode"
    private let widthKey = "mesh.lineWidth"

    var mode: Int {
        get {
            let value = defaults.integer(forKey: modeKey)
            return (0...3).contains(value) ? value : 0
        }
        nonmutating set { defaults.set(newValue, forKey: modeKey) }
    }

    var width: Double {
        get {
            let value = defaults.double(forKey: widthKey)
            return (1...3).contains(value) ? value : 1
        }
        nonmutating set { defaults.set(newValue, forKey: widthKey) }
    }
}

/// The local right and up axes orient both the camera and the text on a cube face.
enum ViewOrientation {
    typealias Vector = SIMD3<Float>

    static func basis(_ normal: Vector) -> simd_float3x3 {
        let up = abs(normal.y) == 1 ? Vector(0, 0, -normal.y) : Vector(0, 1, 0)
        let right = simd_normalize(simd_cross(up, normal))
        return simd_float3x3(columns: (right, simd_cross(normal, right), normal))
    }

    static let duration = 0.26

    static func turn(from start: simd_quatf, to end: simd_quatf, elapsed: Double) -> simd_quatf {
        let t = Float(min(1, max(0, elapsed / duration)))
        return simd_slerp(start, end, t * (2 - t))
    }

    // The silhouette of a rounded box is the projection of its inner box expanded by a disk.
    // Include the exact tangent directions so that the straight sides meet the arcs smoothly.
    static func outline(_ rotation: simd_quatf) -> [SIMD2<Float>] {
        let axes = simd_float3x3(rotation).columns
        var angles: [Float] = []
        for axis in [axes.0, axes.1, axes.2] where hypot(axis.x, axis.y) > 0.00001 {
            let angle = atan2(axis.y, axis.x) + Float.pi / 2
            angles.append(angle)
            angles.append(angle + .pi)
        }
        angles = angles.map { $0 > .pi ? $0 - 2 * .pi : $0 }.sorted()
        angles.append(angles[0] + 2 * .pi)
        var points: [SIMD2<Float>] = []
        for (a, b) in zip(angles, angles.dropFirst()) where b - a > 0.00001 {
            let mid = (a + b) / 2
            let n = rotation.inverse.act(Vector(cos(mid), sin(mid), 0))
            let vertex = rotation.act(Vector(n.x < 0 ? -1 : 1, n.y < 0 ? -1 : 1, n.z < 0 ? -1 : 1))
            let center = SIMD2(vertex.x, vertex.y) * 0.74
            let steps = Int(ceil((b - a) * 7))
            for i in 0...steps {
                let angle = a + (b - a) * Float(i) / Float(steps)
                points.append(center + SIMD2(cos(angle), sin(angle)) * 0.26)
            }
        }
        return points
    }

    static func target(normal: Vector, u: Float, v: Float) -> Vector {
        let axes = basis(normal).columns
        func band(_ value: Float) -> Float { abs(value) < 0.64 ? 0 : (value.sign == .minus ? -1 : 1) }
        return normal + axes.0 * band(u) + axes.1 * band(v)
    }
}

/// Keeps the authored geometry intact while displaying derived edge geometry.
@MainActor final class MeshDisplayController {
    private struct Point: Hashable, Comparable {
        let x, y, z: Float
        static func < (a: Self, b: Self) -> Bool {
            if a.x != b.x { return a.x < b.x }
            if a.y != b.y { return a.y < b.y }
            return a.z < b.z
        }
    }
    private struct Edge: Hashable {
        let a, b: Point
        init(_ a: Point, _ b: Point) {
            if a < b { self.a = a; self.b = b } else { self.a = b; self.b = a }
        }
    }
    private struct Adjacent {
        let a, b: UInt32
        let normal: SIMD3<Float>
        let slot: Int
        var sharp = false
        var count = 1
    }
    private struct Entry {
        let node: SCNNode
        let original: SCNGeometry
        var wire: SCNGeometry?
        var sharp: SCNGeometry?
        var prepared = false
        var overlay: SCNNode?
        var strokes: [SCNNode] = []
    }
    private var lineWidth = 1.0
    private var currentMode = 0
    private var entries: [Entry] = []
    private var work: Task<Void, Never>?
    private var generation = 0
    init(content: SCNNode) {
        if let geometry = content.geometry {
            entries.append(Entry(node: content, original: geometry))
        }
        content.enumerateChildNodes { node, _ in
            if let geometry = node.geometry {
                entries.append(Entry(node: node, original: geometry))
            }
        }
    }

    deinit { work?.cancel() }

    func apply(_ mode: Int) {
        currentMode = mode
        generation += 1
        let current = generation
        work?.cancel()
        work = nil
        for i in entries.indices {
            for stroke in entries[i].strokes { stroke.removeFromParentNode() }
            entries[i].strokes.removeAll()
            entries[i].overlay?.removeFromParentNode()
            entries[i].overlay = nil
            entries[i].node.geometry = entries[i].original
            if mode == 2 || mode == 3 {
                if entries[i].wire == nil {
                    let wire = entries[i].original.copy() as! SCNGeometry
                    entries[i].wire = wire
                }
                if let wire = entries[i].wire {
                    let original = entries[i].original
                    if mode == 3 {
                        let line = SCNMaterial()
                        line.fillMode = .lines
                        line.isDoubleSided = true
                        line.lightingModel = .constant
                        line.diffuse.contents = NSColor.black
                        line.emission.contents = NSColor.labelColor
                        wire.materials = [line]
                        entries[i].node.geometry = wire
                    } else {
                        wire.materials = Self.contrastLines(original)
                        let overlay = SCNNode(geometry: wire)
                        overlay.castsShadow = false
                        overlay.renderingOrder = 1
                        entries[i].node.addChildNode(overlay)
                        entries[i].overlay = overlay
                    }
                    updateWidth(at: i)
                }
            } else if mode == 1, entries[i].prepared {
                showSharp(at: i)
            }
        }
        guard mode == 1 else { return }
        let pending = entries.indices.filter { !entries[$0].prepared }.map { ($0, entries[$0].original) }
        guard !pending.isEmpty else { return }
        work = Task.detached(priority: .userInitiated) { [weak self] in
            for (index, geometry) in pending {
                if Task.isCancelled { return }
                let sharp = Self.makeSharpEdges(geometry)
                if Task.isCancelled { return }
                await MainActor.run { [weak self] in
                    guard let self, self.generation == current else { return }
                    self.entries[index].sharp = sharp
                    self.entries[index].prepared = true
                    self.showSharp(at: index)
                }
            }
        }
    }

    private func showSharp(at index: Int) {
        guard let geometry = entries[index].sharp else { return }
        let overlay = SCNNode(geometry: geometry)
        overlay.castsShadow = false
        entries[index].node.addChildNode(overlay)
        entries[index].overlay = overlay
        updateWidth(at: index)
    }

    func setLineWidth(_ width: Double) {
        lineWidth = min(3, max(1, width))
        guard currentMode != 0 else { return }
        for index in entries.indices { updateWidth(at: index) }
    }

    private func updateWidth(at index: Int) {
        let node = entries[index].node
        guard let lines = currentMode == 3 ? entries[index].wire : entries[index].overlay?.geometry else { return }
        // Metal rasterizes lines at one pixel. Offset four shared-buffer draws in clip space
        // so thickness stays constant during zoom, without rebuilding the edge list.
        if lineWidth > 1 && entries[index].strokes.isEmpty {
            for (x, y) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                let geometry = lines.copy() as! SCNGeometry
                geometry.shaderModifiers = [.geometry: """
                    #pragma arguments
                    float orbitSpread;
                    #pragma body
                    float4 clip = scn_node.modelViewProjectionTransform * _geometry.position;
                    float2 delta = float2(\(x).0, \(y).0) * orbitSpread * scn_frame.inverseResolution * clip.w;
                    _geometry.position += scn_node.inverseModelViewProjectionTransform * float4(delta, 0.0, 0.0);
                    """]
                let stroke = SCNNode(geometry: geometry)
                stroke.castsShadow = false
                stroke.renderingOrder = 1
                entries[index].strokes.append(stroke)
                node.addChildNode(stroke)
            }
        }
        for stroke in entries[index].strokes {
            stroke.isHidden = lineWidth == 1
            stroke.geometry?.setValue(Float(lineWidth - 1), forKey: "orbitSpread")
        }
    }

    // Constant lighting keeps the sampled base color independent of scene lights.
    nonisolated static func contrastLines(_ geometry: SCNGeometry) -> [SCNMaterial] {
        let colored = !geometry.sources(for: .color).isEmpty
        return (geometry.materials.isEmpty ? [SCNMaterial()] : geometry.materials).map { source in
            let line = SCNMaterial()
            line.fillMode = .lines
            line.lightingModel = .constant
            line.isDoubleSided = true
            let base = source.diffuse.contents ?? NSColor.white
            if !colored, let color = (base as? NSColor)?.usingColorSpace(.sRGB) {
                let rgb = linearized(SIMD3<Float>(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent)))
                let y = rgb.x * 0.2126 + rgb.y * 0.7152 + rgb.z * 0.0722
                line.diffuse.contents = y < 0.18 ? NSColor.white : NSColor.black
            } else {
                line.diffuse.contents = base
                line.diffuse.mappingChannel = source.diffuse.mappingChannel
                line.diffuse.contentsTransform = source.diffuse.contentsTransform
                line.diffuse.wrapS = source.diffuse.wrapS
                line.diffuse.wrapT = source.diffuse.wrapT
                // Sample textures and vertex colors locally, including multicolor meshes.
                line.shaderModifiers = [.fragment: """
                    #pragma opaque
                    #pragma body
                    float luminanceValue = dot(float3(_output.color.rgb), float3(0.2126, 0.7152, 0.0722));
                    _output.color.rgb = luminanceValue < 0.18 ? float3(1.0) : float3(0.0);
                    _output.color.a = 1.0;
                    """]
            }
            return line
        }
    }

    nonisolated static func makeSharpEdges(_ geometry: SCNGeometry) -> SCNGeometry? {
        guard let source = geometry.sources(for: .vertex).first,
              source.componentsPerVector >= 3, source.usesFloatComponents,
              [4, 8].contains(source.bytesPerComponent),
              source.vectorCount > 0 else { return nil }
        let data = source.data as NSData
        func point(_ index: UInt32) -> Point? {
            guard Int(index) < source.vectorCount else { return nil }
            let offset = source.dataOffset + Int(index) * source.dataStride
            guard offset >= 0, offset + 3 * source.bytesPerComponent <= data.length else { return nil }
            func component(_ n: Int) -> Float {
                let p = data.bytes.advanced(by: offset + n * source.bytesPerComponent)
                if source.bytesPerComponent == 4 {
                    var value: Float = 0
                    memcpy(&value, p, 4)
                    return value
                }
                var value: Double = 0
                memcpy(&value, p, 8)
                return Float(value)
            }
            let p = Point(x: component(0), y: component(1), z: component(2))
            return p.x.isFinite && p.y.isFinite && p.z.isFinite ? p : nil
        }
        func vector(_ p: Point) -> SIMD3<Float> { SIMD3(p.x, p.y, p.z) }
        var edges: [Edge: Adjacent] = [:]
        for (slot, element) in geometry.elements.enumerated() where element.primitiveType == .triangles {
            let width = element.bytesPerIndex
            // SceneKit can return nil for sequential vertices despite the nonnull SDK declaration.
            let indexData: Data? = width == 0 ? nil : element.data
            let bytes = (indexData ?? Data()) as NSData
            let implicit = bytes.length == 0
            guard implicit ? element.primitiveCount * 3 <= source.vectorCount :
                ([1, 2, 4].contains(width) && element.primitiveCount * 3 * width <= bytes.length) else { continue }
            func index(_ n: Int) -> UInt32 {
                if implicit { return UInt32(n) }
                var value: UInt32 = 0
                memcpy(&value, bytes.bytes.advanced(by: n * width), width)
                return value
            }
            for triangle in 0..<element.primitiveCount {
                if triangle % 4096 == 0 && Task.isCancelled { return nil }
                let ids = (0..<3).map { index(triangle * 3 + $0) }
                guard let a = point(ids[0]), let b = point(ids[1]), let c = point(ids[2]) else { continue }
                let normal = simd_cross(vector(b) - vector(a), vector(c) - vector(a))
                let length = simd_length(normal)
                guard length > 0, length.isFinite else { continue }
                let unit = normal / length
                let points = [a, b, c]
                for j in 0..<3 {
                    let k = (j + 1) % 3
                    let key = Edge(points[j], points[k])
                    if var existing = edges[key] {
                        existing.count += 1
                        if simd_dot(existing.normal, unit) < 0.8660254 { existing.sharp = true }
                        edges[key] = existing
                    } else {
                        edges[key] = Adjacent(a: ids[j], b: ids[k], normal: unit, slot: slot)
                    }
                }
            }
        }
        let materials = contrastLines(geometry)
        var groups = Array(repeating: [UInt32](), count: materials.count)
        for edge in edges.values where edge.sharp || edge.count != 2 {
            groups[edge.slot % materials.count].append(contentsOf: [edge.a, edge.b])
        }
        var elements: [SCNGeometryElement] = []
        var used: [SCNMaterial] = []
        for (slot, indices) in groups.enumerated() where !indices.isEmpty {
            elements.append(SCNGeometryElement(data: indices.withUnsafeBytes { Data($0) }, primitiveType: .line,
                                               primitiveCount: indices.count / 2, bytesPerIndex: 4))
            used.append(materials[slot])
        }
        guard !elements.isEmpty else { return nil }
        let sources = [source] + geometry.sources(for: .color) + geometry.sources(for: .texcoord)
        let result = SCNGeometry(sources: sources, elements: elements)
        result.materials = used
        return result
    }
}
