import Foundation
import SceneKit

/// Builds the scene and hands a retained `SCNNode` to the host.
/// Status: 0 ok, 1 malformed, 2 cancelled, 3 oversized, 4 unsupported, 5 unsupported extension, 6 resource access denied.
@_cdecl("orbit_gltf_v2")
public func orbitGLTF(_ data: UnsafeRawPointer?, _ size: Int, _ modelURL: UnsafePointer<CChar>, _ animate: Bool,
                      _ node: UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32 {
    guard let data, size > 0 else { return 1 }
    do {
        let scene = try GLTFScene(data: Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: data), count: size, deallocator: .none),
                                  modelURL: URL(fileURLWithPath: String(cString: modelURL), isDirectory: false), animate: animate)
        node.pointee = Unmanaged.passRetained(try scene.rootNode()).toOpaque()
        return 0
    } catch let error as MeshError {
        switch error {
        case .malformed: return 1
        case .oversized: return 3
        case .unsupported: return 4
        case .unsupportedExtension: return 5
        }
    } catch is CancellationError {
        return 2
    } catch GLTFError.accessDenied {
        return 6
    } catch GLTFError.unsupportedExtension {
        return 5
    } catch {
        return 1
    }
}
