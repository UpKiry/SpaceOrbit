import Quartz
import simd
import SceneKit

final class PreviewViewController: NSViewController, QLPreviewingController {
    private let cube = ViewCube()
    private let mode = NSPopUpButton(frame: .zero, pullsDown: false)
    private let info = NSTextField(labelWithString: "")
    private var surfaces: [(node: SCNNode, solid: SCNGeometry)] = []
    private var overlays: [SCNNode] = []
    private let canvas = OrbitCanvas(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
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
        clearControls()

        status.alignment = .center
        status.isHidden = true
        bar.style = .bar
        bar.isIndeterminate = false
        bar.maxValue = Double(LoadingStage.framing.rawValue + 1)
        bar.isHidden = true

        let brand = NSTextField(labelWithString: "SpaceOrbit")
        brand.font = .systemFont(ofSize: 12, weight: .medium)
        brand.textColor = .secondaryLabelColor
        for item in [status, bar, brand, mode, info, cube] as [NSView] {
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
            mode.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            mode.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            cube.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            cube.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            cube.widthAnchor.constraint(equalToConstant: 78),
            cube.heightAnchor.constraint(equalToConstant: 78),
            info.leadingAnchor.constraint(equalTo: brand.leadingAnchor),
            info.trailingAnchor.constraint(lessThanOrEqualTo: cube.leadingAnchor, constant: -6),
            info.bottomAnchor.constraint(equalTo: brand.topAnchor, constant: -4),
            brand.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            brand.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14)
        ])
        view = container
        preferredContentSize = container.frame.size
    }

    private func clearControls() {
        mode.selectItem(at: 0)
        mode.isHidden = true
        cube.isHidden = true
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
        worker?.cancel()
        worker = nil
    }

    func preparePreviewOfFile(at url: URL) async throws {
        _ = view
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
            canvas.defaultCameraController.automaticTarget = false
            canvas.defaultCameraController.target = SCNVector3Zero
            surfaces = model.content.childNodes.compactMap { node in
                node.geometry.map { (node, $0) }
            }
            if let data = model.info {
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
