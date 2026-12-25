import Foundation
import SceneKit

@main struct Checks {
    private static func checkViewCube() {
        let x = SIMD3<Float>(1, 0, 0), y = SIMD3<Float>(0, 1, 0), z = SIMD3<Float>(0, 0, 1)
        var directions: [SIMD3<Float>] = []
        for i in -1...1 {
            for j in -1...1 {
                for k in -1...1 {
                    let direction = SIMD3<Float>(Float(i), Float(j), Float(k))
                    if direction != .zero { directions.append(simd_normalize(direction)) }
                }
            }
        }
        precondition(directions.count == 26)
        var picked = Set<SIMD3<Float>>()
        for face in [x, -x, y, -y, z, -z] {
            for u: Float in [-0.8, 0, 0.8] {
                for v: Float in [-0.8, 0, 0.8] {
                    picked.insert(simd_normalize(ViewOrientation.target(normal: face, u: u, v: v)))
                }
            }
        }
        precondition(picked == Set(directions))
        for normal in directions {
            let basis = ViewOrientation.basis(normal)
            let end = simd_quatf(basis)
            precondition(simd_distance(end.act(z), normal) < 0.0001)
            precondition(simd_distance(end.inverse.act(basis.columns.0), x) < 0.0001)
            precondition(simd_distance(end.inverse.act(basis.columns.1), y) < 0.0001)
            let outline = ViewOrientation.outline(end.inverse)
            precondition(outline.count > 32)
            for point in outline {
                precondition(simd_length(point) <= 1.55 && simd_length(point) >= 0.9999)
            }
            for other in directions {
                let start = simd_quatf(ViewOrientation.basis(other))
                let right = start.inverse.act(basis.columns.0), up = start.inverse.act(basis.columns.1)
                // The projected text cannot be mirrored on a front-facing patch.
                let determinant = right.x * up.y - right.y * up.x
                precondition(abs(determinant - simd_dot(other, normal)) < 0.0001)
                let first = ViewOrientation.turn(from: start, to: end, elapsed: 1.0 / 120)
                let final = ViewOrientation.turn(from: start, to: end, elapsed: ViewOrientation.duration)
                if normal != other { precondition(simd_distance(first.act(z), other) > 0.001) }
                precondition(simd_distance(final.act(z), normal) < 0.0001)
                precondition(abs(simd_length(first.act(z * 4)) - 4) < 0.0001)
            }
        }
        print("OK rounded view cube, 26 targets and 676 animated starts and endpoints")
    }

    private static func checkMeshPreferences() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = MeshDisplayPreferences(defaults: defaults)
        precondition(settings.mode == 0 && settings.width == 1)
        settings.width = 2.35
        for mode in [1, 2, 3, 0] {
            settings.mode = mode
            let restored = MeshDisplayPreferences(defaults: UserDefaults(suiteName: suite)!)
            precondition(restored.mode == mode && restored.width == 2.35)
        }
        settings.mode = -1
        settings.width = 99
        precondition(settings.mode == 0 && settings.width == 1)
        print("OK mesh display preferences")
    }

    static func cadSample(_ name: String) -> URL {
        let manual = ["Box.igs", "Box.brep", "ColoredAssembly.step"]
        let folder = manual.contains(name) ? "Manual/CAD" : "Fixtures/CAD"
        return URL(fileURLWithPath: "Tests/\(folder)/\(name)")
    }

    @MainActor static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        if CommandLine.arguments.dropFirst().elementsEqual(["--sculta"]) {
            try checkPackage(in: directory)
            return try ScultaChecks.run(in: directory)
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--3mf"]) {
            try ColorPipelineChecks.run(in: directory)
            return try ThreeMFChecks.run(in: directory)
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--gltf"]) {
            try checkPackage(in: directory)
            return try GLTFChecks.run(in: directory)
        }
        try checkPackage(in: directory)
        checkViewCube()
        checkMeshPreferences()
        // Two coplanar triangles with duplicated vertices share a hidden diagonal.
        let a = SCNVector3(0, 0, 0), b = SCNVector3(1, 0, 0)
        let c = SCNVector3(1, 1, 0), d = SCNVector3(0, 1, 0)
        for indexed in [false, true] {
            let source = SCNGeometrySource(vertices: indexed ? [a,b,c,d] : [a,b,c,a,c,d])
            let faces = indexed ? SCNGeometryElement(indices: [UInt16(0),1,2,0,2,3], primitiveType: .triangles)
                : SCNGeometryElement(data: nil, primitiveType: .triangles, primitiveCount: 2, bytesPerIndex: 0)
            let quad = SCNGeometry(sources: [source], elements: [faces])
            for (base, expected) in [(NSColor.white, NSColor.black), (.lightGray, .black), (.black, .white)] {
                let material = SCNMaterial()
                material.diffuse.contents = base
                quad.materials = [material]
                let sharp = MeshDisplayController.makeSharpEdges(quad)
                precondition(sharp?.firstMaterial?.diffuse.contents as? NSColor == expected)
                precondition(material.diffuse.contents as? NSColor == base)
            }
            precondition(MeshDisplayController.makeSharpEdges(quad)?.elements.first?.primitiveCount == 4)
            let node = SCNNode(geometry: quad)
            let controller = MeshDisplayController(content: node)
            controller.setLineWidth(3)
            precondition(node.childNodes.isEmpty)
            for mode in [2, 3] {
                controller.apply(mode)
                let passes = node.childNodes.filter { $0.geometry?.shaderModifiers?[.geometry] != nil }
                precondition(passes.count == 4)
                controller.setLineWidth(2)
                for pass in passes {
                    precondition(pass.geometry?.value(forKey: "orbitSpread") as? Float == 1)
                    precondition(pass.geometry?.elements.first === faces)
                }
                controller.setLineWidth(-1)
                precondition(passes.allSatisfy { $0.isHidden })
                controller.setLineWidth(100)
                precondition(passes.allSatisfy { !$0.isHidden && $0.geometry?.value(forKey: "orbitSpread") as? Float == 2 })
                controller.apply(0)
                precondition(node.geometry === quad && node.childNodes.isEmpty)
            }
        }
        precondition(OrbitPreferences.isEnabled(Module.mesh.rawValue))
        print("OK indexed and implicit sharp edges")
        for (name, count) in [("Ring.stl", 768), ("Pyramid.obj", 6), ("Diamond.ply", 8), ("Prism.off", 8)] {
            let url = URL(fileURLWithPath: "Tests/Manual/Mesh/" + name)
            for purpose in [SpatialScene.Purpose.preview, .thumbnail] {
                let scene = try SpatialScene(url: url, purpose: purpose)
                let nodes = scene.scene.rootNode.childNodes[0].childNodes
                let faces = nodes.flatMap { $0.geometry?.elements ?? [] }.reduce(0) { $0 + $1.primitiveCount }
                precondition(faces == count, name)
                if purpose == .preview {
                    let info = scene.info!
                    let bytes = try Data(contentsOf: url).count
                    precondition(info.triangles == count && info.bytes == bytes && info.lengthUnit == nil)
                    if name == "Prism.off" { precondition(info.dimensions == [2, 1.5, 4]) }
                } else {
                    precondition(scene.info == nil)
                }
            }
            print("OK", name)
        }
        let vertices = "0 0 0\n1 0 0\n0 1 0\n"
        let ascii = "solid sample\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid sample"
        let off = "OFF\n3 1 0\n" + vertices + "3 0 1 2\n"
        let obj = "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n"
        let ply = "ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n" + vertices + "3 0 1 2\n"
        var binary = Data(count: 134)
        binary[80] = 1
        for offset in [108,124] { binary[offset+2] = 128; binary[offset+3] = 63 }
        for (name, bytes) in [("binary.stl", binary), ("model.STL",Data(ascii.utf8)), ("model.off",Data(off.utf8)), ("model.obj",Data(obj.utf8)), ("model.ply",Data(ply.utf8))] {
            let url = directory.appendingPathComponent(name)
            try bytes.write(to: url)
            do {
                let model = try SpatialScene(url: url)
                let node = model.scene.rootNode.childNodes[0]
                precondition(node.childNodes[0].geometry!.sources(for: .vertex)[0].vectorCount == 3)
                if name == "binary.stl" {
                    precondition(model.info?.dimensions == [1, 1, 0])
                    let faces = node.childNodes[0].geometry!.elements[0]
                    precondition(faces.primitiveCount == 1 && faces.primitiveType == .triangles)
                    precondition(model.camera.camera!.screenSpaceAmbientOcclusionIntensity > 0)
                    let thumbnail = try SpatialScene(url: url, purpose: .thumbnail)
                    precondition(thumbnail.camera.camera!.screenSpaceAmbientOcclusionIntensity == 0)
                }
                print("OK",name)
            } catch { print("FAIL",name,error); throw error }
        }
        for (ext, input) in [("off",off.replacingOccurrences(of:"3 0 1 2",with:"3 0 1 8")),("stl",""),("stl","vertex nan 1 0"),("stl","vertex 0 0 0")] {
            do { _ = try Triangles.decode(Data(input.utf8),format:ext); fatalError("Invalid geometry accepted") }
            catch MeshError.malformed {}
        }
        precondition(Module.resolve("StEP") == .cad && !Module.cad.bundled)
        precondition(Module.resolve("txt") == nil)
        for (ext, sample) in [("step","step"), ("STP","step"), ("IGES","igs"), ("igs","igs"), ("brep","brep")] {
            let box = try Data(contentsOf: cadSample("Box." + sample))
            let url = directory.appendingPathComponent("box." + ext)
            try box.write(to: url)
            for purpose in [SpatialScene.Purpose.preview, .thumbnail] {
                let model = try SpatialScene(url: url, purpose: purpose)
                let node = model.scene.rootNode.childNodes[0]
                precondition(node.childNodes[0].geometry!.elements[0].primitiveCount == 12, ext)
            }
            try Data("broken".utf8).write(to: url)
            do { _ = try SpatialScene(url: url); fatalError("Malformed CAD accepted") }
            catch MeshError.malformed {}
            let file = try FileHandle(forWritingTo: url)
            try file.truncate(atOffset: 64 * 1024 * 1024 + 1)
            try file.close()
            do { _ = try SpatialScene(url: url); fatalError("Oversized CAD accepted") }
            catch MeshError.oversized {}
            print("OK", ext)
        }
        let formats = Module.allCases.flatMap(\.formats)
        precondition(formats.count == Set(formats).count)
        try ColorPipelineChecks.run(in: directory)
        try CADColorChecks.run(in: directory)
        try ThreeMFChecks.run(in: directory)
        try GLTFChecks.run(in: directory)
        print("OK invalid inputs and catalog")
    }
}
