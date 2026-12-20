import Foundation
import SceneKit

func decode(_ text: String) -> (Int32, SCNNode?) {
    var pointer: UnsafeMutableRawPointer?
    let data = Data(text.utf8)
    let status = data.withUnsafeBytes { orbitGCode($0.baseAddress, $0.count, &pointer) }
    return (status, pointer.map { Unmanaged<SCNNode>.fromOpaque($0).takeRetainedValue() })
}

let (status, node) = decode("""
G90
M82
G1 X0 Y0 Z0.2 F1200
G1 X10 E1
G1 Z0.4
G1 X20 E2
M83
G1 Y10 E0.5
""")
precondition(status == 0)
precondition(node?.childNodes.count == 2)
precondition(node?.name?.hasSuffix("|2.5") == true)
precondition(decode("; empty").0 == 1)
precondition(decode("G1 X99999999").0 == 3)
precondition(decode("G1 ß1 X1").0 == 0)
precondition(decode("G92 X99999999").0 == 3)
precondition(decode("G1 X1 F1e-300").0 == 3)
precondition(decode("G1 X1 E99999999").0 == 3)
func lines(_ node: SCNNode?) -> Int {
    guard let node else { return 0 }
    var count = 0
    node.enumerateChildNodes { child, _ in
        count += child.geometry?.elements.reduce(0) { $0 + $1.primitiveCount } ?? 0
    }
    return count
}
let compact = decode("N10 G90\nN20 G1X10Y0E1 F1200*23\nN30 X20Y0E2 ; modal")
precondition(compact.0 == 0 && lines(compact.1) == 2)
let arc = decode("G1X10 F1200\nG3X0Y10 I-10 J0 E1")
precondition(arc.0 == 0 && lines(arc.1) > 10)
let radiusArc = decode("G1X10\nG2X0Y10 R10 E1")
precondition(radiusArc.0 == 0 && lines(radiusArc.1) > 10)
let circle = decode("G1X10\nG3I-10J0 E1")
precondition(circle.0 == 0 && lines(circle.1) > 60)
precondition(decode("G18 G2 X10 I5").0 == 4)
precondition(decode("G2 X10 R1").0 == 1)
let reset = decode("G1X10E1\nG92X0E0\nG1X5E1")
precondition(reset.0 == 0 && lines(reset.1) == 2)
precondition(reset.1?.name?.hasSuffix("|2.0") == true)
let inch = decode("G20 G1 X1 E1 F60")
precondition(inch.0 == 0 && inch.1?.name?.hasSuffix("|25.4") == true)
let relative = decode("G91 M83\nG1X1E1\nX2E2")
precondition(relative.0 == 0 && relative.1?.name?.hasSuffix("|3.0") == true)
let comments = decode("G1 (move X999) X1 ; G1 X100\nX2")
precondition(comments.0 == 0 && lines(comments.1) == 2)
precondition(decode("G1 X1 F1e-300").0 == 3)
print("G-code checks passed")
