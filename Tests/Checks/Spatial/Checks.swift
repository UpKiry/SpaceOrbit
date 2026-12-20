import Foundation
import SceneKit

@main struct Checks {
    static func cadSample(_ name: String) -> URL {
        let manual = ["Box.igs", "Box.brep", "ColoredAssembly.step"]
        let folder = manual.contains(name) ? "Manual/CAD" : "Fixtures/CAD"
        return URL(fileURLWithPath: "Tests/\(folder)/\(name)")
    }

    static func main() throws {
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
