import Foundation
import SceneKit

/// Alpha 2: 3MF core, colors, production extension, and slicer-project checks.
enum ThreeMFChecks {
    private static func decode(_ name: String) throws -> Triangles {
        try ThreeMFDecoder.decode(Data(contentsOf: URL(fileURLWithPath: "Tests/" + name)))
    }

    private static func box(_ triangles: Triangles) -> (min: Point, max: Point) {
        var low = Point(repeating: Float.infinity), high = Point(repeating: -Float.infinity)
        for point in triangles.positions {
            for axis in 0..<3 {
                low[axis] = min(low[axis], point[axis])
                high[axis] = max(high[axis], point[axis])
            }
        }
        return (low, high)
    }

    private static func expect(_ condition: Bool, _ message: String) {
        precondition(condition, message)
    }

    private static func expectMalformed(_ name: String, _ file: StaticString = #file, _ line: UInt = #line) {
        do {
            _ = try decode(name)
            preconditionFailure("\(name) should be rejected", file: file, line: line)
        } catch MeshError.malformed {}
        catch { preconditionFailure("\(name) threw \(error)", file: file, line: line) }
    }

    static func run(in directory: URL) throws {
        precondition(Module.resolve("3MF") == .manufacturing && Module.manufacturing.bundled)

        // base materials default (green) + colorgroup triangle override (yellow)
        let colours = try decode("ThreeMFColors.3mf")
        expect(colours.positions.count == 6 && colours.colors.count == 6, "colour fixture size")
        for i in 0..<3 { expect(colours.colors[i] == Point(0, 1, 0), "object default green") }
        for i in 3..<6 { expect(colours.colors[i] == Point(1, 1, 0), "triangle colorgroup override yellow") }
        print("OK 3MF colors")

        // centimeter units -> millimetres
        let unit = try decode("ThreeMFUnit.3mf")
        expect(unit.positions.count == 3, "unit fixture triangle")
        let unitBox = box(unit)
        expect(abs(unitBox.max.x - 10) < 0.001 && abs(unitBox.max.y - 10) < 0.001, "centimeter conversion")

        // components: one triangle translated and one rotated, then one item transform
        let components = try decode("ThreeMFComponents.3mf")
        expect(components.positions.count == 6, "component triangle count")
        let points = Set(components.positions.map { "\(Int(($0.x * 100).rounded())) \(Int(($0.y * 100).rounded())) \(Int(($0.z * 100).rounded()))" })
        let expected: Set<String> = [
            "100 0 500", "200 0 500", "100 100 500",
            "0 0 500", "0 100 500", "-100 0 500",
        ]
        expect(points == expected, "component transforms and nesting: \(points)")
        expect(!components.hasColors, "uncoloured components stay on the default material")
        print("OK 3MF components and units")

        // Production p:path: one component path through a local object, one direct build item path.
        let production = try decode("ThreeMFProduction.3mf")
        expect(production.positions.count == 6, "production part count")
        let pbox = box(production)
        expect(abs(pbox.max.x - 34) < 0.001 && abs(pbox.max.y - 24) < 0.001 && abs(pbox.max.z) < 0.001,
               "production transforms: \(pbox)")
        expect(production.colors.count == 6, "production material inherited from external part")
        let blue = Point(0x33 / 255.0, 0x66 / 255.0, 0x99 / 255.0)
        for value in production.colors { expect(simd_distance(value, blue) < 0.001, "production colour \(value)") }
        print("OK 3MF production paths")

        // Slicer colours: object extruder -> filament 2 (green); paint_color -> filament 1 (red);
        // slic3rpe:mmu_segmentation -> filament 2 (green); explicit 3MF material (blue) wins.
        let paint = try decode("ThreeMFPaint.3mf")
        expect(paint.positions.count == 12, "paint fixture triangles")
        let red = Point(1, 0, 0), green = Point(0, 1, 0), blueColor = Point(0, 0, 1)
        for i in 0..<3 { expect(simd_distance(paint.colors[i], green) < 0.001, "object extruder colour") }
        for i in 3..<6 { expect(simd_distance(paint.colors[i], red) < 0.001, "Bambu paint_color") }
        for i in 6..<9 { expect(simd_distance(paint.colors[i], green) < 0.001, "Prusa mmu_segmentation") }
        for i in 9..<12 { expect(simd_distance(paint.colors[i], blueColor) < 0.001, "explicit material wins") }
        expect(ThreeMFPaint.state(from: "4") == 1 && ThreeMFPaint.state(from: "8") == 2, "paint nibble")
        print("OK 3MF slicer colours")

        // Multi-plate Bambu project: four objects on two plates with three filaments.
        let multi = try decode("ThreeMFMultiPlate.3mf")
        expect(multi.positions.count == 48 * 3, "multi-plate triangle count")
        expect(multi.colors.count == 48 * 3, "multi-plate colours")
        let multiBox = box(multi)
        expect(abs(multiBox.min.x - 80) < 0.01 && abs(multiBox.max.x - 445.2) < 0.01,
               "two plates are laid out far apart: \(multiBox)")
        expect(abs(multiBox.min.y - 80) < 0.01 && abs(multiBox.max.y - 138) < 0.01 && abs(multiBox.max.z - 20) < 0.01,
               "multi-plate bounds: \(multiBox)")
        var redCount = 0, blueCount = 0, greenCount = 0
        for triangle in 0..<48 {
            let c = multi.colors[triangle * 3]
            if simd_distance(c, Point(1, 0, 0)) < 0.001 { redCount += 1 }
            else if simd_distance(c, Point(0, 0, 1)) < 0.001 { blueCount += 1 }
            else if simd_distance(c, Point(0, 1, 0)) < 0.001 { greenCount += 1 }
            else { expect(false, "unexpected multi-plate colour \(c)") }
        }
        expect(redCount == 24 && blueCount == 12 && greenCount == 12, "filament mapping counts")
        print("OK 3MF multi-plate")

        // Through the routed scene: 3MF is Z-up and must take the same rotation as CAD.
        let scene = try SpatialScene(url: URL(fileURLWithPath: "Tests/ThreeMFUnit.3mf"))
        expect(abs(scene.scene.rootNode.childNodes[0].eulerAngles.x * 180 / .pi + 90) < 0.001, "3MF Z-up rotation")
        print("OK 3MF routing")

        // Malformed archives and limits fail without trapping.
        expectMalformed("ThreeMFNotZip.3mf")
        expectMalformed("ThreeMFBadCycle.3mf")
        expectMalformed("ThreeMFBadIndex.3mf")
        do {
            _ = try decode("ThreeMFExplosion.3mf")
            preconditionFailure("instance explosion accepted")
        } catch MeshError.oversized {}
        print("OK 3MF malformed inputs and limits")
    }
}
