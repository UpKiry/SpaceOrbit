import Quartz
import SceneKit

final class PreviewViewController: NSViewController, QLPreviewingController {
    private let canvas = SCNView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    private let missingModule = NSTextField(labelWithString: "")
    private var request = UUID()
    private var worker: Task<SpatialScene, Error>?

    override func loadView() {
        canvas.backgroundColor = .clear
        // Zero follows the display link, including when the window moves between screens.
        canvas.preferredFramesPerSecond = 0
        canvas.rendersContinuously = false
        canvas.antialiasingMode = .multisampling2X
        canvas.allowsCameraControl = true
        canvas.defaultCameraController.interactionMode = .orbitTurntable
        missingModule.alignment = .center
        missingModule.isHidden = true
        missingModule.translatesAutoresizingMaskIntoConstraints = false
        canvas.addSubview(missingModule)
        NSLayoutConstraint.activate([
            missingModule.centerXAnchor.constraint(equalTo: canvas.centerXAnchor),
            missingModule.centerYAnchor.constraint(equalTo: canvas.centerYAnchor),
            missingModule.widthAnchor.constraint(lessThanOrEqualTo: canvas.widthAnchor, multiplier: 0.9)
        ])
        let backdrop = NSVisualEffectView(frame: canvas.frame)
        backdrop.material = .underWindowBackground
        backdrop.blendingMode = .behindWindow
        canvas.autoresizingMask = [.width, .height]
        backdrop.addSubview(canvas)
        view = backdrop
        preferredContentSize = canvas.frame.size
    }

    func preparePreviewOfFile(at url: URL) async throws {
        _ = view
        worker?.cancel()
        canvas.scene = nil
        let id = UUID()
        request = id
        missingModule.isHidden = true
        if let module = Module.resolve(url.pathExtension), let package = ModulePackage.current(module),
           let directory = package.directory(for: module), !FileManager.default.fileExists(atPath: directory.path) {
            missingModule.stringValue = "\(url.lastPathComponent)\n请在 SpaceOrbit 中安装 \(module.rawValue) 模块。"
            missingModule.isHidden = false
            return
        }
        let task = Task.detached(priority: .userInitiated) { try SpatialScene(url: url) }
        worker = task
        defer { if request == id { worker = nil } }
        let result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        try Task.checkCancellation()
        guard request == id else { throw CancellationError() }
        canvas.scene = result.scene
        canvas.pointOfView = result.camera
        canvas.defaultCameraController.target = SCNVector3Zero
    }
}
