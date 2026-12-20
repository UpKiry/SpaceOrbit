import Foundation
import SceneKit

enum ScultaChecks {
    static func run(in directory: URL) throws {
        precondition(Module.resolve("SCULTA") == .sculta && !Module.sculta.bundled)
        let folder = URL(fileURLWithPath: ".build/checks-sculta")
        let package = try PropertyListDecoder().decode(ModulePackage.self, from: Data(contentsOf: folder.appendingPathComponent("Sculta.plist")))
        let target = directory.appendingPathComponent("Sculta")
        try package.install(Data(contentsOf: folder.appendingPathComponent("download/Sculta.orbit")), at: target)
        try package.verify(target)
        let engine = try Data(contentsOf: target.appendingPathComponent("sculta.wasm"))
        let source = try Data(contentsOf: URL(fileURLWithPath: "Tests/Manual/Sculta/Parts.sculta"))
        let mesh = try ScultaDecoder.decode(source, engine: engine)
        precondition(mesh.positions.count == 72 && !mesh.hasColors)
        precondition(mesh.positions.map(\.x).max() == 11 && mesh.positions.map(\.x).min() == -2)
        let sample = directory.appendingPathComponent("parts.sculta")
        try source.write(to: sample)
        for purpose in [SpatialScene.Purpose.preview, .thumbnail] {
            let scene = try SpatialScene(url: sample, purpose: purpose)
            if purpose == .preview {
                precondition(scene.info?.lengthUnit == .millimeters && scene.info?.dimensions.first == 13)
                precondition(scene.info?.triangles == 24)
            }
            let model = scene.scene.rootNode.childNodes[0]
            precondition(abs(model.eulerAngles.x + .pi / 2) < 0.001)
            precondition(model.childNodes[0].geometry?.elements.first?.primitiveCount == 24)
        }
        let cached = try ScultaDecoder.decode(source, engine: engine) { _ in
            fatalError("Repeated source evaluated again")
        }
        precondition(cached.positions == mesh.positions)
        let edited = Data("a = box(2,2,2)".utf8)
        try edited.write(to: sample)
        let refreshed = try SpatialScene(url: sample)
        precondition(refreshed.scene.rootNode.childNodes[0].childNodes[0].geometry?.elements.first?.primitiveCount == 12)
        for invalid in [Data(), Data([255]), Data("a = box(".utf8), Data("x = 3".utf8)] {
            do { _ = try ScultaDecoder.decode(invalid, engine: engine); fatalError("Invalid scene accepted") }
            catch MeshError.malformed {}
        }
        do {
            _ = try ScultaDecoder.decode(Data(repeating: 32, count: ScultaDecoder.sourceLimit + 1), engine: engine)
            fatalError("Oversized source accepted")
        } catch MeshError.oversized {}
        do { _ = try ScultaDecoder.decode(source, engine: Data()); fatalError("Wrong engine accepted") }
        catch MeshError.unsupported {}
        print("OK Sculta package, parts, axes, preview, thumbnail, malformed and oversized files")
    }
}
