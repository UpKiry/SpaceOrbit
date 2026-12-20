import Foundation

public typealias ThreeMFEmit = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<Float>?, UnsafePointer<UInt8>?, Int32) -> Bool

private enum ThreeMFBridge {
    private static let batch = 4096

    static func emit(_ mesh: Triangles, context: UnsafeMutableRawPointer, emit: ThreeMFEmit) -> Bool {
        let count = mesh.positions.count / 3
        var start = 0
        while start < count {
            let n = min(batch, count - start)
            var positions = [Float]()
            positions.reserveCapacity(n * 9)
            var colors = [UInt8]()
            colors.reserveCapacity(n * 4)
            for t in start..<(start + n) {
                for vertex in 0..<3 {
                    let p = mesh.positions[t * 3 + vertex]
                    positions.append(p.x); positions.append(p.y); positions.append(p.z)
                }
                let c = mesh.hasColors ? mesh.colors[t * 3] : .zero
                func byte(_ value: Float) -> UInt8 {
                    UInt8(Int((min(max(value, 0), 1) * 255).rounded()))
                }
                colors.append(byte(c.x)); colors.append(byte(c.y)); colors.append(byte(c.z))
                colors.append(mesh.hasColors ? 255 : 0)
            }
            let ok = positions.withUnsafeBufferPointer { p in
                colors.withUnsafeBufferPointer { c in
                    emit(context, p.baseAddress, c.baseAddress, Int32(n))
                }
            }
            if !ok { return false }
            start += n
        }
        return emit(context, nil, nil, 0)
    }
}

@_cdecl("orbit_threemf_v1")
public func orbitThreeMF(_ data: UnsafeRawPointer?, _ size: Int, _ context: UnsafeMutableRawPointer, _ emit: ThreeMFEmit) -> Int32 {
    guard let data, size > 0 else { return 1 }
    if !emit(context, nil, nil, 0) { return 2 }
    do {
        let mesh = try ThreeMFReader(data: Data(bytes: data, count: size)).decode()
        return ThreeMFBridge.emit(mesh, context: context, emit: emit) ? 0 : 2
    } catch let error as MeshError {
        switch error {
        case .malformed: return 1
        case .oversized: return 3
        case .unsupported: return 4
        case .unsupportedExtension: return 4
        }
    } catch is CancellationError {
        return 2
    } catch {
        return 1
    }
}
