import AppKit
import SceneKit

@_silgen_name("orbit_cloud_read")
private func readCloud(_ data: UnsafePointer<CChar>, _ size: Int,
                       _ output: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>,
                       _ count: UnsafeMutablePointer<Int>) -> Int32

/// Status 0 succeeds, 1 malformed, 3 oversized, 4 unsupported.
@_cdecl("orbit_pointcloud_v1")
public func orbitPointCloud(_ data: UnsafeRawPointer?, _ size: Int,
                            _ output: UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32 {
    guard let data, size > 0 else { return 1 }
    var points: UnsafeMutablePointer<Float>?
    var count = 0
    let status = readCloud(data.assumingMemoryBound(to: CChar.self), size, &points, &count)
    guard status == 0, let points else { return status }
    defer { free(points) }
    guard count > 0 && count <= 1_000_000 else { return 1 }

    func geometry(stride step: Int, radius: CGFloat) -> SCNGeometry {
        let n = (count + step - 1) / step
        var positions = [SIMD3<Float>]()
        var colors = [SIMD3<Float>]()
        positions.reserveCapacity(n)
        colors.reserveCapacity(n)
        func linear(_ v: Float) -> Float {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        for i in Swift.stride(from: 0, to: count, by: step) {
            let p = points + i * 6
            // LAS and PCD use Z as up. SceneKit uses Y.
            positions.append(SIMD3(p[0], p[2], -p[1]))
            colors.append(SIMD3(linear(p[3]), linear(p[4]), linear(p[5])))
        }
        func source(_ values: [SIMD3<Float>], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: values.withUnsafeBytes { Data($0) }, semantic: semantic,
                              vectorCount: values.count, usesFloatComponents: true, componentsPerVector: 3,
                              bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride)
        }
        let indices = (0..<n).map(UInt32.init)
        let element = SCNGeometryElement(data: indices.withUnsafeBytes { Data($0) }, primitiveType: .point,
                                         primitiveCount: n, bytesPerIndex: 4)
        element.pointSize = radius
        element.minimumPointScreenSpaceRadius = 1
        element.maximumPointScreenSpaceRadius = 5
        let g = SCNGeometry(sources: [source(positions, .vertex), source(colors, .color)], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = NSColor.white
        g.materials = [material]
        return g
    }
    let full = geometry(stride: 1, radius: 2)
    // SceneKit chooses the lower density as the model occupies less screen space.
    if count >= 64 {
        let medium = geometry(stride: 4, radius: 3)
        let far = geometry(stride: 16, radius: 4)
        full.levelsOfDetail = [
            SCNLevelOfDetail(geometry: medium, screenSpaceRadius: 160),
            SCNLevelOfDetail(geometry: far, screenSpaceRadius: 64)
        ]
    }
    output.pointee = Unmanaged.passRetained(SCNNode(geometry: full)).toOpaque()
    return 0
}
