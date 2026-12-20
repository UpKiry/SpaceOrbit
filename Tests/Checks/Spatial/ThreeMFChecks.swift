import Foundation
import SceneKit

/// Alpha 2: 3MF core, colors, production extension, and slicer-project checks.
enum ThreeMFChecks {
    private static func decode(_ name: String, folder: String = "Fixtures/3MF") throws -> Triangles {
        try ThreeMFDecoder.decode(Data(contentsOf: URL(fileURLWithPath: "Tests/\(folder)/\(name)")))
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

    // Generate the variable-size fixtures in the test's private temporary directory.
    private static func archive(in directory: URL, root: String, parts: [String: String] = [:]) throws -> Data {
        var contents = parts
        contents["3D/3dmodel.model"] = root
        for (name, text) in contents {
            let file = directory.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        let url = directory.appendingPathComponent(UUID().uuidString + ".3mf")
        defer { try? FileManager.default.removeItem(at: url) }
        let zip = Process()
        zip.currentDirectoryURL = directory
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", "-0", url.path] + contents.keys.sorted()
        try zip.run()
        zip.waitUntilExit()
        expect(zip.terminationStatus == 0, "fixture archive creation")
        return try Data(contentsOf: url)
    }

    private static func checkNestedUnits(in directory: URL) throws {
        let mesh = """
        <object id="1"><mesh><vertices>
        <vertex x="0" y="0" z="0"/><vertex x="1" y="0" z="0"/><vertex x="0" y="1" z="0"/>
        </vertices><triangles><triangle v1="0" v2="1" v3="2"/></triangles></mesh></object>
        """
        let root = """
        <model unit="centimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
               xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06">
        <resources>
        \(mesh)
        <basematerials id="9"><base name="red" displaycolor="#FF0000"/></basematerials>
        <object id="2"><components>
          <component objectid="1" transform="1 0 0 0 1 0 0 0 1 1 0 0"/>
          <component objectid="1" p:path="/3D/part.model" transform="1 0 0 0 1 0 0 0 1 2 0 0"/>
        </components></object>
        <object id="3" pid="9" pindex="0"><components>
          <component objectid="2" transform="1 0 0 0 1 0 0 0 1 0 3 0"/>
        </components></object>
        </resources><build>
          <item objectid="3" transform="1 0 0 0 1 0 0 0 1 0 0 4"/>
          <item objectid="1" p:path="/3D/part.model" transform="-1 0 0 0 1 0 0 0 1 5 0 0"/>
        </build></model>
        """
        let part = """
        <model unit="inch" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"><resources>
        <basematerials id="9"><base name="blue" displaycolor="#0000FF"/></basematerials>
        \(mesh)
        </resources></model>
        """
        let data = try archive(in: directory, root: root, parts: ["3D/part.model": part])
        let result = try ThreeMFDecoder.decode(data)
        let expected = [
            Point(10,30,40), Point(20,30,40), Point(10,40,40),
            Point(20,30,40), Point(45.4,30,40), Point(20,55.4,40),
            Point(50,0,0), Point(50,25.4,0), Point(24.6,0,0),
        ]
        expect(result.positions.count == expected.count, "nested component count")
        for (actual, target) in zip(result.positions, expected) {
            expect(simd_distance(actual, target) < 0.001, "nested units: \(actual) expected \(target)")
        }
        expect(result.colors.prefix(6).allSatisfy { $0 == Point(1,0,0) }, "inherited palette belongs to parent")
        let fallback = Point(232, 227, 214) / Float(255)
        expect(result.colors.count == 9 && result.colors.suffix(3).allSatisfy {
            simd_distance($0, fallback) < 0.001
        }, "unpainted external instance keeps the matte fallback")
        expect(result.normals.allSatisfy { $0.z > 0.999 }, "mirrored instance winding")
        let url = directory.appendingPathComponent("nested.3mf")
        try data.write(to: url)
        for purpose in [SpatialScene.Purpose.preview, .thumbnail] {
            let scene = try SpatialScene(url: url, purpose: purpose)
            let geometry = scene.scene.rootNode.childNodes.first?.childNodes.first?.geometry
            expect(geometry?.elements.first?.primitiveCount == 3, "nested scene face count")
            expect(geometry?.sources(for: .color).first?.vectorCount == 9, "nested scene colors")
        }

        let invalid = part.replacingOccurrences(of: "inch", with: "invalid")
        let bad = try archive(in: directory, root: root, parts: ["3D/part.model": invalid])
        do {
            _ = try ThreeMFDecoder.decode(bad)
            preconditionFailure("invalid part unit accepted")
        } catch MeshError.malformed {}
        print("OK 3MF nested units and inherited palette")
    }

    private static func checkFilamentSlots(in directory: URL) throws {
        let xml = """
        <model xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
        <resources><object id="1"><mesh><vertices>
        <vertex x="0" y="0" z="0"/><vertex x="1" y="0" z="0"/><vertex x="0" y="1" z="0"/>
        <vertex x="1" y="1" z="0"/><vertex x="2" y="0" z="0"/>
        </vertices><triangles>
        <triangle v1="0" v2="1" v3="2" paint_color="4"/>
        <triangle v1="2" v2="1" v3="3"/>
        <triangle v1="1" v2="4" v3="3"/>
        </triangles></mesh></object></resources>
        <build><item objectid="1"/><item objectid="1" transform="1 0 0 0 1 0 0 0 1 3 0 0"/></build></model>
        """
        let volumes = """
        <config><object id="1"><metadata key="extruder" value="3"/>
        <volume firstid="0" lastid="0"><metadata key="extruder" value="2"/></volume>
        <volume firstid="2" lastid="2"><metadata key="extruder" value="4"/></volume>
        </object></config>
        """
        for var settings in [
            ["Metadata/project_settings.config": ##"{"filament_colour":["bad","#FF0000","#00FF00","#0000FF"]}"##],
            ["Metadata/Slic3r_PE.config": "; filament_colour = ;#FF0000;#00FF00;#0000FF"],
        ] {
            settings["Metadata/Slic3r_PE_model.config"] = volumes
            let data = try archive(in: directory, root: xml, parts: settings)
            let mesh = try ThreeMFDecoder.decode(data)
            let expected = [Point(1,0,0), Point(0,1,0), Point(0,0,1)]
            expect(mesh.colors.count == 18, "two three-face instances")
            for (i, color) in mesh.colors.enumerated() {
                expect(color == expected[(i / 3) % 3], "filament slot or volume mismatch at vertex \(i)")
            }
        }
        print("OK 3MF missing filament slots and volume ranges")
    }

    private static func checkMeshScaling(in directory: URL) throws {
        func measure(_ count: Int) throws -> Double {
            var vertices = "", triangles = ""
            for i in 0..<(count + 2) {
                vertices += #"<vertex x="\#(i)" y="\#(i % 2)" z="0"/>"#
                if i >= 2 {
                    triangles += #"<triangle v1="\#(i-2)" v2="\#(i-1)" v3="\#(i)"/>"#
                }
            }
            let xml = """
            <model xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
            <resources><object id="1"><mesh><vertices>\(vertices)</vertices>
            <triangles>\(triangles)</triangles></mesh></object></resources>
            <build><item objectid="1"/></build></model>
            """
            let data = try archive(in: directory, root: xml)
            // Compare process CPU time, excluding XML generation, disk I/O and scheduling.
            let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            let mesh = try ThreeMFDecoder.decode(data)
            let elapsed = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start
            expect(mesh.positions.count == count * 3 && mesh.positions.last?.x == Float(count + 1),
                   "large mesh truncated")
            return Double(elapsed) / 1e6
        }
        let small = try measure(8_000)
        let large = try measure(64_000)
        print("3MF 8k / 64k triangles (CPU ms)", small, large)
        // Allow 3x overhead beyond linear growth. Copying every prefix tends toward 64x.
        expect(large < small * 24, "superlinear 3MF mesh parsing")
    }

    static func run(in directory: URL) throws {
        try checkNestedUnits(in: directory)
        try checkFilamentSlots(in: directory)
        try checkMeshScaling(in: directory)
        precondition(Module.resolve("3MF") == .manufacturing && !Module.manufacturing.bundled)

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
        expect(components.colors.isEmpty, "uncoloured components stay on the default material")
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
        print("OK 3MF slicer colours")

        // Multi-plate Bambu project: four objects on two plates with three filaments.
        let multi = try decode("ThreeMFMultiPlate.3mf", folder: "Manual/3MF")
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
        let scene = try SpatialScene(url: URL(fileURLWithPath: "Tests/Fixtures/3MF/ThreeMFUnit.3mf"))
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
