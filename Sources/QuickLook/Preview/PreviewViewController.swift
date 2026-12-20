import Quartz
import simd
import SceneKit

final class PreviewViewController: NSViewController, QLPreviewingController {
    private let cube = ViewCube()
    private let mode = NSPopUpButton(frame: .zero, pullsDown: false)
    private let info = NSTextField(labelWithString: "")
    private let layerSlider = NSSlider(value: 1, minValue: 1, maxValue: 1, target: nil, action: nil)
    private let layerLabel = NSTextField(labelWithString: "")
    private var toolpath: SCNNode?
    private var surfaces: [(node: SCNNode, solid: SCNGeometry)] = []
    private var overlays: [SCNNode] = []
    private let canvas = OrbitCanvas(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    private let status = NSTextField(wrappingLabelWithString: "")
    private let bar = NSProgressIndicator()
    private lazy var chooseResources = NSButton(title: "授权模型所在文件夹…", target: self, action: #selector(selectResources))
    private let resources = NSPopUpButton(frame: .zero, pullsDown: true)
    private var resourceModel: URL?
    private var resourcePanel: NSOpenPanel?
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
        canvas.delegate = cube
        cube.canvas = canvas
        cube.toolTip = "单击切换视角，双击恢复默认方向"
        mode.addItems(withTitles: ["实体", "线框", "叠加边线"])
        for (item, icon) in zip(mode.itemArray, ["cube.fill", "cube", "square.3.layers.3d"]) {
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        }
        mode.target = self
        mode.action = #selector(selectDisplayMode)
        info.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        info.maximumNumberOfLines = 2
        info.lineBreakMode = .byTruncatingTail
        info.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        resources.controlSize = .small
        resources.lineBreakMode = .byTruncatingMiddle
        resources.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        clearControls()

        chooseResources.isHidden = true
        status.alignment = .center
        status.isHidden = true
        bar.style = .bar
        bar.isIndeterminate = false
        bar.maxValue = Double(LoadingStage.framing.rawValue + 1)
        bar.isHidden = true

        let brand = NSTextField(labelWithString: "SpaceOrbit")
        brand.font = .systemFont(ofSize: 12, weight: .medium)
        brand.textColor = .secondaryLabelColor
        for item in [resources, chooseResources, status, bar, brand, mode, info, cube, layerSlider, layerLabel] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(item)
        }
        layerSlider.target = self
        layerSlider.action = #selector(selectLayer)
        layerSlider.isHidden = true
        layerLabel.isHidden = true
        let width = bar.widthAnchor.constraint(equalToConstant: 240)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            layerLabel.leadingAnchor.constraint(equalTo: mode.leadingAnchor),
            layerLabel.topAnchor.constraint(equalTo: mode.bottomAnchor, constant: 8),
            layerSlider.leadingAnchor.constraint(equalTo: mode.leadingAnchor),
            layerSlider.topAnchor.constraint(equalTo: layerLabel.bottomAnchor, constant: 3),
            layerSlider.widthAnchor.constraint(equalToConstant: 160),
            chooseResources.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 12),
            chooseResources.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            status.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            status.bottomAnchor.constraint(equalTo: container.centerYAnchor, constant: -6),
            status.widthAnchor.constraint(equalTo: container.widthAnchor, multiplier: 0.9),
            bar.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            bar.topAnchor.constraint(equalTo: container.centerYAnchor, constant: 6),
            bar.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, multiplier: 0.7), width,
            mode.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            mode.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            cube.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            cube.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            cube.widthAnchor.constraint(equalToConstant: 78),
            cube.heightAnchor.constraint(equalToConstant: 78),
            resources.leadingAnchor.constraint(equalTo: brand.leadingAnchor),
            resources.trailingAnchor.constraint(lessThanOrEqualTo: cube.leadingAnchor, constant: -6),
            resources.bottomAnchor.constraint(equalTo: info.topAnchor, constant: -5),
            info.leadingAnchor.constraint(equalTo: brand.leadingAnchor),
            info.trailingAnchor.constraint(lessThanOrEqualTo: cube.leadingAnchor, constant: -6),
            info.bottomAnchor.constraint(equalTo: brand.topAnchor, constant: -4),
            brand.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            brand.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14)
        ])
        view = container
        preferredContentSize = container.frame.size
    }

    @objc private func selectLayer() {
        guard let toolpath else { return }
        let count = Int(layerSlider.doubleValue.rounded())
        layerLabel.stringValue = "显示到第 \(count) 层"
        for (index, node) in toolpath.childNodes.enumerated() { node.isHidden = index >= count }
        canvas.setNeedsDisplay(canvas.bounds)
    }

    private func clearControls() {
        toolpath = nil
        layerSlider.isHidden = true
        layerLabel.isHidden = true
        mode.selectItem(at: 0)
        mode.isHidden = true
        cube.isHidden = true
        resources.isHidden = true
        resources.removeAllItems()
        info.stringValue = ""
        info.isHidden = true
        surfaces.removeAll()
        overlays.removeAll()
    }

    @objc private func selectDisplayMode() {
        overlays.forEach { $0.removeFromParentNode() }
        overlays.removeAll()
        let index = mode.indexOfSelectedItem
        for (node, solid) in surfaces {
            node.geometry = solid
            guard index != 0 else { continue }
            // Reuse the original buffers, excluding vertex colors from the line pass.
            let lines = SCNGeometry(sources: solid.sources(for: .vertex), elements: solid.elements)
            let ink = SCNMaterial()
            ink.lightingModel = .constant
            ink.diffuse.contents = index == 1 ? NSColor.labelColor : NSColor(white: 0.13, alpha: 1)
            ink.fillMode = .lines
            ink.isDoubleSided = true
            lines.materials = [ink]
            if index == 1 {
                node.geometry = lines
            } else {
                ink.writesToDepthBuffer = false
                let overlay = SCNNode(geometry: lines)
                overlay.renderingOrder = 10
                node.addChildNode(overlay)
                overlays.append(overlay)
            }
        }
        canvas.needsDisplay = true
    }

    private func show(_ stage: LoadingStage) {
        status.stringValue = stage.title
        status.isHidden = false
        bar.doubleValue = Double(stage.rawValue)
        bar.isHidden = false
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        request = UUID()
        resourcePanel?.cancel(nil)
        worker?.cancel()
        worker = nil
    }

    func preparePreviewOfFile(at url: URL) async throws {
        loadModel(url)
    }

    private func showResources(for url: URL, files: [String]) {
        guard Module.resolve(url.pathExtension) == .gltf else { return }
        let saved = GLTFFolder.hasGrant(for: url)
        guard saved || !files.isEmpty else { return }
        resourceModel = url
        let menu = NSMenu()
        menu.autoenablesItems = false
        let summary = files.isEmpty ? "管理文件夹授权" : "外部资源（\(files.count)） " + files.prefix(2).joined(separator: "、") + (files.count > 2 ? "…" : "")
        menu.addItem(withTitle: summary, action: nil, keyEquivalent: "")
        let folder = url.deletingLastPathComponent()
        let label = saved ? "已记住授权" : "未保存授权"
        let header = menu.addItem(withTitle: "\(folder.lastPathComponent) · \(label)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        header.toolTip = folder.path
        if saved {
            let revoke = menu.addItem(withTitle: "撤销此文件夹的授权", action: #selector(revokeResources), keyEquivalent: "")
            revoke.target = self
            revoke.toolTip = "同目录的所有模型将不再复用此授权"
        }
        if !files.isEmpty {
            menu.addItem(.separator())
            for file in files {
                let item = menu.addItem(withTitle: file, action: nil, keyEquivalent: "")
                item.isEnabled = false
                item.toolTip = file
            }
        }
        resources.menu = menu
        resources.isHidden = false
    }

    @objc private func revokeResources() {
        guard let model = resourceModel else { return }
        GLTFFolder.revoke(for: model)
        loadModel(model)
    }

    @objc private func locateModelFolder() {
        resourcePanel?.directoryURL = resourceModel?.deletingLastPathComponent()
    }

    @objc private func selectResources() {
        guard let model = resourceModel, resourcePanel == nil else { return }
        let id = request
        let panel = NSOpenPanel()
        resourcePanel = panel
        panel.accessoryView = NSButton(title: "定位到模型目录", target: self, action: #selector(locateModelFolder))
        panel.isAccessoryViewDisclosed = true
        locateModelFolder()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "授权只读访问"
        panel.message = "请选择「\(model.deletingLastPathComponent().lastPathComponent)」。SpaceOrbit 将尝试记住授权，读取模型引用的文件及子目录中的资源。"
        panel.begin { [weak self, weak panel] response in
            guard let self, let panel, self.resourcePanel === panel else { return }
            self.resourcePanel = nil
            guard response == .OK, self.request == id else { return }
            guard let folder = panel.url, GLTFFolder.matches(folder, model: model) else {
                self.status.stringValue = "请选择模型所在的文件夹「\(model.deletingLastPathComponent().lastPathComponent)」。"
                return
            }
            self.loadModel(model, folder: folder)
        }
    }

    private func loadModel(_ url: URL, folder: URL? = nil) {
        _ = view
        resourcePanel?.cancel(nil)
        resourceModel = nil
        chooseResources.isHidden = true
        worker?.cancel()
        worker = nil
        clearControls()
        canvas.defaultCameraController.stopInertia()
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
            let result = Result {
                try GLTFFolder.withAccess(to: url, selected: folder) {
                    try SpatialScene(url: url, report: report)
                }
            }
            guard !Task.isCancelled else { return }
            await self?.finish(result, id: id, url: url)
        }
    }

    private func finish(_ result: Result<SpatialScene, Error>, id: UUID, url: URL) {
        guard request == id, worker != nil else { return }
        worker = nil
        bar.isHidden = true
        switch result {
        case .success(let model):
            status.isHidden = true
            showResources(for: url, files: (model.content as? ResourceListing)?.loadedResources ?? [])
            canvas.scene = model.scene
            canvas.pointOfView = model.camera
            canvas.defaultCameraController.automaticTarget = false
            canvas.defaultCameraController.target = SCNVector3Zero
            var found: [(node: SCNNode, solid: SCNGeometry)] = []
            model.content.enumerateChildNodes { node, _ in
                if let geometry = node.geometry { found.append((node, geometry)) }
            }
            surfaces = found
            if Module.resolve(url.pathExtension) == .toolpath,
               let metadata = GCodeStatistics(node: model.content),
               metadata.layers > 0 {
                let layers = metadata.layers
                toolpath = model.content
                layerSlider.minValue = 1
                layerSlider.maxValue = Double(max(2, layers))
                layerSlider.integerValue = layers
                layerSlider.isEnabled = layers > 1
                layerSlider.isHidden = false
                layerLabel.isHidden = false
                selectLayer()
                let time = "\(Int(metadata.seconds / 60)) 分钟"
                let length = "\((metadata.filamentMM / 1000).formatted()) m"
                info.stringValue = "估计时间 \(time)  ·  耗材 \(length)"
                info.isHidden = false
            } else if let data = model.info {
                let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))
                var parts: [String] = []
                for (axis, value) in zip(["X", "Y", "Z"], data.dimensions) {
                    let number = Double(value).formatted(format)
                    parts.append("\(axis) \(number)")
                }
                let size = parts.joined(separator: " × ")
                let unit = data.millimeters ? " mm" : "（原始单位）"
                let file = data.bytes.map { "  ·  " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
                info.stringValue = size + unit + "\n" + data.triangles.formatted() + " 个三角面" + file
                info.isHidden = false
            }
            cube.isHidden = false
            mode.isHidden = false
        case .failure(let error):
            showResources(for: url, files: [])
            if error is GLTFResourceAccessDenied {
                resourceModel = url
                chooseResources.isHidden = false
            }
            status.stringValue = error.localizedDescription
        }
    }
}

private final class OrbitCanvas: SCNView {
    private var focus: SIMD3<Float> { SIMD3<Float>(defaultCameraController.target) }

    // Keep SceneKit's turntable, pinch, precision scroll and momentum handlers.
    override func scrollWheel(with event: NSEvent) {
        if !event.phase.isEmpty || !event.momentumPhase.isEmpty {
            super.scrollWheel(with: event)
            return
        }
        guard let camera = pointOfView else { return }
        let offset = camera.simdPosition - focus
        let distance = simd_length(offset)
        guard distance > 0 else { return }
        defaultCameraController.stopInertia()
        let ticks = Float(event.scrollingDeltaY) * (event.isDirectionInvertedFromDevice ? -1 : 1)
        let factor = exp(-ticks * (event.hasPreciseScrollingDeltas ? 0.01 : 0.12))
        camera.simdPosition = focus + offset * (min(60, max(0.04, distance * factor)) / distance)
    }

    override func rightMouseDown(with event: NSEvent) { defaultCameraController.stopInertia() }
    override func rightMouseUp(with event: NSEvent) {}

    override func rightMouseDragged(with event: NSEvent) {
        guard let camera = pointOfView, let lens = camera.camera, bounds.height > 0 else { return }
        let scale = 2 * simd_distance(camera.simdPosition, focus) * tan(Float(lens.fieldOfView) * .pi / 360)
        let delta = SIMD3<Float>(-Float(event.deltaX), Float(event.deltaY), 0)
        let shift = camera.simdOrientation.act(delta) * (scale / Float(bounds.height))
        let target = focus + shift
        camera.simdPosition += shift
        defaultCameraController.target = SCNVector3(target)
    }

    func face(_ direction: SIMD3<Float>) {
        guard let camera = pointOfView else { return }
        defaultCameraController.stopInertia()
        let target = focus
        let distance = simd_distance(camera.simdPosition, target)
        let up = abs(direction.y) == 1 ? SIMD3<Float>(0, 0, -direction.y) : SIMD3<Float>(0, 1, 0)
        camera.simdPosition = target + direction * distance
        camera.simdLook(at: target, up: up, localFront: SIMD3(0, 0, -1))
    }
}

// Orthographic projection of the six world faces. Drawing and picking share the same polygons.
private final class ViewCube: NSView, SCNSceneRendererDelegate {
    typealias Vector = SIMD3<Float>
    weak var canvas: OrbitCanvas?
    private var rotation = simd_quatf(real: 1, imag: .zero)
    private var targets: [(NSBezierPath, Vector)] = []

    nonisolated func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        guard let camera = renderer.pointOfView else { return }
        let sceneID = ObjectIdentifier(scene)
        let orientation = camera.presentation.simdWorldOrientation.inverse
        DispatchQueue.main.async { [weak self] in
            guard let self, self.canvas?.scene.map(ObjectIdentifier.init) == sceneID, self.rotation.vector != orientation.vector else { return }
            self.rotation = orientation
            self.needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        targets.removeAll()
        let x = Vector(1, 0, 0), y = Vector(0, 1, 0), z = Vector(0, 0, 1)
        func project(_ point: Vector) -> CGPoint {
            let p = rotation.act(point)
            return CGPoint(x: bounds.midX + 21 * CGFloat(p.x), y: bounds.midY + 21 * CGFloat(p.y))
        }
        for (normal, title) in [(x,"右"), (-x,"左"), (y,"上"), (-y,"下"), (z,"前"), (-z,"后")] {
            let facing = rotation.act(normal).z
            guard facing > 0.001 else { continue }
            let u = abs(normal.y) == 1 ? x : y
            let v = simd_cross(normal, u)
            let path = NSBezierPath()
            path.move(to: project(normal + u + v))
            path.line(to: project(normal - u + v))
            path.line(to: project(normal - u - v))
            path.line(to: project(normal + u - v))
            path.close()
            targets.append((path, normal))
            NSColor.controlBackgroundColor.withAlphaComponent(0.9).setFill()
            path.fill()
            NSColor.labelColor.withAlphaComponent(normal.y > 0 ? 0.02 : abs(normal.x) > 0 ? 0.16 : 0.08).setFill()
            path.fill()
            NSColor.secondaryLabelColor.setStroke()
            path.lineWidth = 0.7
            path.stroke()
            if facing > 0.36 {
                let label = NSAttributedString(string: title, attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.labelColor
                ])
                let center = project(normal)
                label.draw(at: CGPoint(x: center.x - label.size().width/2, y: center.y - label.size().height/2))
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 {
            canvas?.face(simd_normalize(Vector(2.2, 1.6, 2.7)))
        } else if let face = targets.first(where: { $0.0.contains(point) }) {
            canvas?.face(face.1)
        }
    }
}
