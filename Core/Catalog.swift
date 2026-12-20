import Foundation

enum Module: String, CaseIterable, Identifiable {
    case mesh = "Mesh", cad = "CAD", sculta = "Sculta", scene = "Scene", gltf = "glTF"
    case manufacturing = "3MF", toolpath = "G-code", cloud = "Point Cloud"

    var id: String { rawValue }
    var formats: [String] {
        switch self {
        case .mesh: ["stl", "obj", "ply", "off"]
        case .cad: ["step", "stp", "iges", "igs", "brep"]
        case .sculta: ["sculta"]
        case .scene: ["fbx", "dae", "3ds"]
        case .gltf: ["gltf", "glb"]
        case .manufacturing: ["3mf"]
        case .toolpath: ["gcode", "gco"]
        case .cloud: ["las", "laz", "pcd"]
        }
    }
    var bundled: Bool { self == .mesh }
    static func resolve(_ suffix: String) -> Module? {
        allCases.first { $0.formats.contains(suffix.lowercased()) }
    }
}
