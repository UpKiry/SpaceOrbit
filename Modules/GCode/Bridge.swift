import Foundation
import SceneKit
import AppKit

@_cdecl("orbit_gcode_v1")
public func orbitGCode(_ bytes: UnsafeRawPointer?, _ size: Int, _ output: UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Int32 {
    guard let bytes, size > 0, size <= 64 * 1024 * 1024,
          let text = String(data: Data(bytes: bytes, count: size), encoding: .utf8) else { return 1 }
    let root = SCNNode()
    var position = SCNVector3Zero
    var offset = SCNVector3Zero
    var extrusion: CGFloat = 0
    var absolute = true, absoluteE = true
    var unit: CGFloat = 1
    var feed: CGFloat = 1200
    var motion = 1
    var plane = 17
    var seconds: Double = 0, used: Double = 0
    var layers: [(CGFloat, [SCNVector3], [SCNVector3])] = []
    var segments = 0
    var lines = 0
    // Read ASCII words directly so both G1 X10 and G1X10 work. Parenthesized
    // comments, semicolon comments, checksums and optional N line numbers are ignored.
    func words(_ line: Substring) -> [(UInt8, CGFloat)] {
        let bytes = Array(line.utf8)
        var result: [(UInt8, CGFloat)] = []
        var i = 0
        func digit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }
        while i < bytes.count {
            let c = bytes[i]
            if c == 59 || c == 42 { break }
            if c == 40 {
                i += 1
                while i < bytes.count && bytes[i] != 41 { i += 1 }
                if i < bytes.count { i += 1 }
                continue
            }
            guard (65...90).contains(c) || (97...122).contains(c) else { i += 1; continue }
            let key = c >= 97 ? c - 32 : c
            i += 1
            let start = i
            if i < bytes.count && (bytes[i] == 43 || bytes[i] == 45) { i += 1 }
            var digits = 0
            while i < bytes.count && digit(bytes[i]) { i += 1; digits += 1 }
            if i < bytes.count && bytes[i] == 46 {
                i += 1
                while i < bytes.count && digit(bytes[i]) { i += 1; digits += 1 }
            }
            // Feed rates sometimes use scientific notation. E in a compact
            // movement remains the extrusion word.
            if key == 70 && i + 2 < bytes.count && bytes[i] == 101
                && (bytes[i+1] == 43 || bytes[i+1] == 45) && digit(bytes[i+2]) {
                i += 2
                while i < bytes.count && digit(bytes[i]) { i += 1 }
            }
            if digits > 0, let value = Double(String(decoding: bytes[start..<i], as: UTF8.self)) {
                result.append((key, CGFloat(value)))
            }
        }
        return result
    }
    func appendSegment(_ next: SCNVector3, extruding: Bool) -> Bool {
        let dx = next.x-position.x, dy = next.y-position.y, dz = next.z-position.z
        let distance = sqrt(dx*dx + dy*dy + dz*dz)
        if distance > 0 {
            segments += 1
            guard segments <= 1_000_000 else { return false }
            seconds += Double(distance / feed * 60)
            guard seconds.isFinite, seconds < 1e12 else { return false }
            let z = extruding ? next.z : (layers.last?.0 ?? next.z)
            if layers.last?.0 != z { layers.append((z, [], [])) }
            guard layers.count <= 10000 else { return false }
            if extruding {
                layers[layers.count-1].1.append(contentsOf: [position, next])
            } else {
                layers[layers.count-1].2.append(contentsOf: [position, next])
            }
        }
        position = next
        return true
    }
    for line in text.split(whereSeparator: \.isNewline) {
        lines += 1
        guard line.utf8.count <= 65536 else { return 3 }
        if lines % 4096 == 0 && Task<Never, Never>.isCancelled { return 2 }
        let tokens = words(line)
        guard tokens.allSatisfy({ $0.1.isFinite && abs($0.1) < 1e7 }) else { return 3 }
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            var command: (UInt8, CGFloat)?
            if token.0 == 71 || token.0 == 77 {
                command = token
                index += 1
            } else if token.0 == 78 {
                index += 1
                continue
            }
            var args: [UInt8: CGFloat] = [:]
            while index < tokens.count && tokens[index].0 != 71 && tokens[index].0 != 77 {
                args[tokens[index].0] = tokens[index].1
                index += 1
            }
            if let (letter, code) = command {
                guard code.rounded() == code else { continue }
                if letter == 77 {
                    if code == 82 { absoluteE = true }
                    if code == 83 { absoluteE = false }
                    continue
                }
                switch Int(code) {
                case 20: unit = 25.4; continue
                case 21: unit = 1; continue
                case 17, 18, 19: plane = Int(code); continue
                case 90: absolute = true; continue
                case 91: absolute = false; continue
                case 92:
                    if let e = args[69] { extrusion = e * unit }
                    if let x = args[88] { offset.x = position.x - x * unit }
                    if let y = args[89] { offset.y = position.y - y * unit }
                    if let z = args[90] { offset.z = position.z - z * unit }
                    guard [offset.x, offset.y, offset.z, extrusion].allSatisfy({ abs($0) < 1e7 }) else { return 3 }
                    continue
                case 0...3: motion = Int(code)
                default: continue
                }
            }
            guard !args.isEmpty else { continue }
            func coordinate(_ key: UInt8, _ old: CGFloat, _ origin: CGFloat) -> CGFloat {
                guard let value = args[key] else { return old }
                return absolute ? value * unit + origin : old + value * unit
            }
            let next = SCNVector3(coordinate(88, position.x, offset.x), coordinate(89, position.y, offset.y),
                                  coordinate(90, position.z, offset.z))
            guard [next.x, next.y, next.z].allSatisfy({ $0.isFinite && abs($0) < 1e7 }) else { return 3 }
            let nextE = args[69].map { absoluteE ? $0 * unit : extrusion + $0 * unit } ?? extrusion
            guard nextE.isFinite, abs(nextE) < 1e7 else { return 3 }
            let delta = nextE - extrusion
            if let f = args[70] {
                guard f * unit >= 0.001 else { return 3 }
                feed = f * unit
            }
            let hasArcWords = args[73] != nil || args[74] != nil || args[82] != nil
            let hasMove = args[88] != nil || args[89] != nil || args[90] != nil
            if (motion == 2 || motion == 3) && (hasMove || hasArcWords) {
                guard plane == 17 else { return 4 }
                let start = position
                var cx: CGFloat = 0, cy: CGFloat = 0
                if args[73] != nil || args[74] != nil {
                    cx = start.x + (args[73] ?? 0) * unit
                    cy = start.y + (args[74] ?? 0) * unit
                } else if let r = args[82] {
                    let radius = abs(r * unit)
                    let dx = next.x - start.x, dy = next.y - start.y
                    let chord = sqrt(dx*dx + dy*dy)
                    guard chord > 0, radius >= chord / 2 else { return 1 }
                    let h = sqrt(max(0, radius*radius - chord*chord/4))
                    let sign: CGFloat = ((motion == 3) == (r >= 0)) ? 1 : -1
                    cx = (start.x + next.x)/2 - sign * dy/chord * h
                    cy = (start.y + next.y)/2 + sign * dx/chord * h
                } else { return 1 }
                let radius = hypot(start.x-cx, start.y-cy)
                guard radius > 0, radius < 1e7 else { return 1 }
                let endRadius = hypot(next.x-cx, next.y-cy)
                guard abs(radius-endRadius) <= max(0.05, radius * 0.001) else { return 1 }
                let angle = atan2(start.y-cy, start.x-cx)
                var sweep = atan2(next.y-cy, next.x-cx) - angle
                if motion == 3 { if sweep <= 0 { sweep += 2 * .pi } }
                else { if sweep >= 0 { sweep -= 2 * .pi } }
                let parts = max(1, Int(ceil(abs(sweep) / (.pi / 36))))
                for part in 1...parts {
                    let t = CGFloat(part) / CGFloat(parts)
                    let point = part == parts ? next : SCNVector3(cx + radius * cos(angle + sweep*t),
                        cy + radius * sin(angle + sweep*t), start.z + (next.z-start.z)*t)
                    guard [point.x, point.y, point.z].allSatisfy({ $0.isFinite && abs($0) < 1e7 }),
                          appendSegment(point, extruding: delta > 0) else { return 3 }
                }
            } else {
                guard appendSegment(next, extruding: delta > 0) else { return 3 }
            }
            if delta > 0 { used += Double(delta) }
            extrusion = nextE
        }
    }
    guard segments > 0 else { return 1 }
    for (index, layer) in layers.enumerated() {
        let group = SCNNode()
        group.name = "layer-\(index)"
        for (points, color) in [(layer.1, NSColor.systemOrange), (layer.2, NSColor.systemGray)] where !points.isEmpty {
            let source = SCNGeometrySource(vertices: points)
            let element = SCNGeometryElement(data: nil, primitiveType: .line, primitiveCount: points.count / 2, bytesPerIndex: 0)
            let geometry = SCNGeometry(sources: [source], elements: [element])
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = color
            geometry.materials = [material]
            group.addChildNode(SCNNode(geometry: geometry))
        }
        root.addChildNode(group)
    }
    root.name = "gcode|\(layers.count)|\(seconds)|\(used)"
    // Printing coordinates use Z as the vertical axis.
    root.eulerAngles.x = -.pi / 2
    output.pointee = Unmanaged.passRetained(root).toOpaque()
    return 0
}
