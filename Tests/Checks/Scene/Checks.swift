import Foundation
import SceneKit

typealias Read = @convention(c) (UnsafeRawPointer?, Int, UnsafePointer<CChar>, Bool,
                                UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32
let library = CommandLine.arguments[1]
let handle = dlopen(library, RTLD_NOW | RTLD_LOCAL)!
let read = unsafeBitCast(dlsym(handle, "orbit_scene_v1")!, to: Read.self)
let base = URL(fileURLWithPath: CommandLine.arguments[2])
func check(_ relative: String, _ ext: String) -> SCNNode {
    let bytes = try! Data(contentsOf: base.appendingPathComponent(relative))
    var output: UnsafeMutableRawPointer?
    let status = ext.withCString { format in
        bytes.withUnsafeBytes { read($0.baseAddress, $0.count, format, true, &output) }
    }
    precondition(status == 0 && output != nil, "\(relative) status \(status)")
    let root = Unmanaged<SCNNode>.fromOpaque(output!).takeRetainedValue()
    var meshes = 0
    root.enumerateChildNodes { node, _ in if node.geometry != nil || node.skinner != nil { meshes += 1 } }
    precondition(meshes > 0, "\(relative) has no meshes")
    print("\(relative): \(meshes) meshes")
    return root
}
_ = check("FBX/box.fbx", "fbx")
let animated = check("FBX/animation_with_skeleton.fbx", "fbx")
var skins = 0, animations = 0
animated.enumerateChildNodes { node, _ in
    if node.skinner != nil { skins += 1 }
    animations += node.animationKeys.count
}
precondition(skins > 0 && animations > 0, "expected skin and animation, got \(skins), \(animations)")
print("Skeleton: \(skins) skins, \(animations) animations")
_ = check("3DS/RotatingCube.3DS", "3ds")
_ = check("Collada/cube_xmlspecialchars.dae", "dae")
var result: UnsafeMutableRawPointer?
let invalid = Data("invalid".utf8)
let status = "fbx".withCString { format in
    invalid.withUnsafeBytes { read($0.baseAddress, $0.count, format, true, &result) }
}
precondition(status != 0 && result == nil)
print("Invalid input rejected")
