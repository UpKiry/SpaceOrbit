import Quartz
import SceneKit

final class PreviewViewController: NSViewController, QLPreviewingController {
    private let canvas = SCNView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    private let status = NSTextField(wrappingLabelWithString: "")
    private let bar = NSProgressIndicator()
    private var request = UUID()
    private var worker: Task<Void, Never>?

    override func loadView() {
        // Leave the window material to Quick Look.
        let container = NSView(frame: canvas.frame)
        canvas.backgroundColor = .clear
        canvas.autoresizingMask = [.width, .height]
        canvas.preferredFramesPerSecond = 0
        canvas.rendersContinuously = false
        canvas.antialiasingMode = .multisampling2X
        canvas.allowsCameraControl = true
        canvas.defaultCameraController.interactionMode = .orbitTurntable
        container.addSubview(canvas)

        status.alignment = .center
        status.isHidden = true
        bar.style = .bar
        bar.isIndeterminate = false
        bar.maxValue = Double(LoadingStage.framing.rawValue + 1)
        bar.isHidden = true

        let brand = NSTextField(labelWithString: "SpaceOrbit")
        brand.font = .systemFont(ofSize: 12, weight: .medium)
        brand.textColor = .secondaryLabelColor
        for item in [status, bar, brand] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(item)
        }
        let width = bar.widthAnchor.constraint(equalToConstant: 240)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            status.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            status.bottomAnchor.constraint(equalTo: container.centerYAnchor, constant: -6),
            status.widthAnchor.constraint(equalTo: container.widthAnchor, multiplier: 0.9),
            bar.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            bar.topAnchor.constraint(equalTo: container.centerYAnchor, constant: 6),
            bar.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, multiplier: 0.7), width,
            brand.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            brand.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14)
        ])
        view = container
        preferredContentSize = container.frame.size
    }

    private func show(_ stage: LoadingStage) {
        status.stringValue = stage.title
        status.isHidden = false
        bar.doubleValue = Double(stage.rawValue)
        bar.isHidden = false
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        worker?.cancel()
        worker = nil
    }

    func preparePreviewOfFile(at url: URL) async throws {
        _ = view
        worker?.cancel()
        worker = nil
        canvas.pointOfView = nil
        canvas.scene = nil
        let id = UUID()
        request = id
        show(.reading)
        if let module = Module.resolve(url.pathExtension), let package = ModulePackage.current(module),
           let directory = package.directory(for: module), !FileManager.default.fileExists(atPath: directory.path) {
            status.stringValue = "\(url.lastPathComponent)\n请在 SpaceOrbit 中安装 \(module.rawValue) 模块。"
            bar.isHidden = true
            return
        }

        // Hand Quick Look a ready loading view before starting expensive geometry evaluation.
        let report: LoadingReport = { [weak self] stage in
            Task { @MainActor in
                guard let self, self.request == id, self.worker != nil,
                      Double(stage.rawValue) > self.bar.doubleValue else { return }
                self.show(stage)
            }
        }
        worker = Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try SpatialScene(url: url, report: report) }
            guard !Task.isCancelled else { return }
            await self?.finish(result, id: id)
        }
    }

    private func finish(_ result: Result<SpatialScene, Error>, id: UUID) {
        guard request == id, worker != nil else { return }
        worker = nil
        bar.isHidden = true
        switch result {
        case .success(let model):
            status.isHidden = true
            canvas.scene = model.scene
            canvas.pointOfView = model.camera
            canvas.defaultCameraController.target = SCNVector3Zero
        case .failure(let error):
            status.stringValue = error.localizedDescription
        }
    }
}
