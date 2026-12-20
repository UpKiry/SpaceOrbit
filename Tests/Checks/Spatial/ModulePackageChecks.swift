import Foundation

extension Checks {
    static func checkPackage(in temporary: URL) throws {
        let name = "libOrbitCAD.dylib"
        let bytes = Data("sample".utf8)
        // One uncompressed DEFLATE block.
        let blob = Data([1, 6, 0, 249, 255]) + bytes
        let archive = try PropertyListSerialization.data(fromPropertyList: [name: blob], format: .binary, options: 0)
        let item = ModulePackage.Entry(size: bytes.count, sha256: ModulePackage.digest(bytes))
        let package = ModulePackage(team: "test", url: "", sha256: ModulePackage.digest(archive),
                                 arch: "arm64", size: archive.count, abi: 2, files: [name: item])
        let target = temporary.appendingPathComponent("module")
        var damaged = archive
        damaged[0] ^= 1
        do { try package.install(damaged, at: target); fatalError("Accepted damaged archive") }
        catch ModulePackage.Failure.invalid {}
        precondition(!FileManager.default.fileExists(atPath: target.path))
        try package.install(archive, at: target)
        try package.verify(target)
        try Data("broken".utf8).write(to: target.appendingPathComponent(name))
        do { try package.verify(target); fatalError("Accepted modified library") }
        catch ModulePackage.Failure.invalid {}
        print("OK module integrity")
    }
}
