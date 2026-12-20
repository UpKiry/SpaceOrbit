import SwiftUI
import Quartz
import simd
import SceneKit

final class PreviewViewController: NSViewController, QLPreviewingController {
    private let cube = ViewCube()
    private let selection = DisplaySelection()
    private lazy var mode = NSHostingView(rootView: DisplayModeButton(selection: selection) { [weak self] in
        guard let self else { return }
        self.setModeMenuVisible(!self.selection.menuVisible)
    })
    private lazy var modeMenu = NSHostingView(rootView: DisplayModeMenu(selection: selection))
    private var modeMenuMonitor: Any?
    private let info = NSTextField(labelWithString: "")
    private let layerSlider = NSSlider(value: 1, minValue: 1, maxValue: 1, target: nil, action: nil)
    private let layerLabel = NSTextField(labelWithString: "")
    private let pointSlider = NSSlider(value: 2, minValue: 1, maxValue: 8, target: nil, action: nil)
    private let pointLabel = NSTextField(labelWithString: "点大小")
    private var pointElements: [SCNGeometryElement] = []
    private var playbackBottom: NSLayoutConstraint!
    private let playback = NSVisualEffectView()
    private let playButton = NSButton()
    private let restartButton = NSButton()
    private let loopButton = NSButton()
    private let timeline = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let timeLabel = NSTextField(labelWithString: "")
    private var duration: TimeInterval = 0
    private var playing = false
    private var looping = true
    private var timer: Timer?
    private var lastTick: TimeInterval = 0
    private var toolpath: SCNNode?
    private var display: MeshDisplayController?
    private let canvas = OrbitCanvas(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    private let status = NSTextField(wrappingLabelWithString: "")
    private let statusIcon = NSImageView()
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
        canvas.isPlaying = false
        canvas.antialiasingMode = .multisampling2X
        canvas.allowsCameraControl = true
        canvas.defaultCameraController.interactionMode = .orbitTurntable
        container.addSubview(canvas)
        canvas.delegate = cube
        cube.canvas = canvas
        cube.toolTip = "单击切换视角，双击恢复默认方向"
        selection.onSelect = { [weak self] index in
            guard let self else { return }
            self.setModeMenuVisible(false)
            guard self.selection.index != index else { return }
            self.selection.index = index
            self.display?.apply(index)
            self.canvas.needsDisplay = true
        }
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

        let brand = PreviewBrand()
        brand.imageScaling = .scaleProportionallyUpOrDown
        brand.setAccessibilityLabel("SpaceOrbit")
        statusIcon.imageScaling = .scaleProportionallyUpOrDown
        statusIcon.contentTintColor = .secondaryLabelColor
        statusIcon.isHidden = true
        for item in [resources, chooseResources, status, statusIcon, bar, brand, mode, info, cube, layerSlider, layerLabel, pointSlider, pointLabel, modeMenu] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(item)
        }
        layerSlider.target = self
        layerSlider.action = #selector(selectLayer)
        layerSlider.isHidden = true
        layerLabel.isHidden = true
        pointSlider.setAccessibilityLabel("点大小")
        layerSlider.setAccessibilityLabel("显示层数")
        timeline.setAccessibilityLabel("动画进度")
        pointSlider.target = self
        pointSlider.action = #selector(selectPointSize)
        pointSlider.isHidden = true
        pointLabel.isHidden = true
        playback.material = .hudWindow
        playback.blendingMode = .withinWindow
        playback.wantsLayer = true
        playback.layer?.cornerRadius = 12
        playback.isHidden = true
        container.addSubview(playback)
        playback.translatesAutoresizingMaskIntoConstraints = false
        for button in [playButton, restartButton, loopButton] {
            button.bezelStyle = .texturedRounded
            button.imagePosition = .imageOnly
        }
        restartButton.image = NSImage(systemSymbolName: "backward.end.fill", accessibilityDescription: "回到开头")
        restartButton.toolTip = "回到开头"
        restartButton.target = self
        restartButton.action = #selector(restartAnimation)
        loopButton.image = NSImage(systemSymbolName: "repeat", accessibilityDescription: "循环")
        loopButton.toolTip = "循环播放"
        loopButton.target = self
        loopButton.action = #selector(toggleLoop)
        playButton.target = self
        playButton.action = #selector(togglePlayback)
        timeline.target = self
        timeline.action = #selector(seekAnimation)
        timeLabel.alignment = .center
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        for item in [playButton, restartButton, loopButton, timeline, timeLabel] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            playback.addSubview(item)
        }
        let width = bar.widthAnchor.constraint(equalToConstant: 240)
        width.priority = .defaultHigh
        playbackBottom = playback.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12)
        NSLayoutConstraint.activate([
            playback.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            playbackBottom,
            playback.widthAnchor.constraint(equalToConstant: 260),
            playback.heightAnchor.constraint(equalToConstant: 74),
            playButton.centerYAnchor.constraint(equalTo: playback.topAnchor, constant: 23),
            playButton.trailingAnchor.constraint(equalTo: timeLabel.leadingAnchor, constant: -8),
            restartButton.centerYAnchor.constraint(equalTo: playButton.centerYAnchor),
            restartButton.leadingAnchor.constraint(equalTo: playback.leadingAnchor, constant: 12),
            timeLabel.centerXAnchor.constraint(equalTo: playback.centerXAnchor),
            timeLabel.centerYAnchor.constraint(equalTo: playButton.centerYAnchor),
            loopButton.centerYAnchor.constraint(equalTo: playButton.centerYAnchor),
            loopButton.trailingAnchor.constraint(equalTo: playback.trailingAnchor, constant: -12),
            timeline.leadingAnchor.constraint(equalTo: playback.leadingAnchor, constant: 12),
            timeline.trailingAnchor.constraint(equalTo: playback.trailingAnchor, constant: -12),
            timeline.bottomAnchor.constraint(equalTo: playback.bottomAnchor, constant: -8),
            statusIcon.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            statusIcon.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -12),
            statusIcon.widthAnchor.constraint(equalToConstant: 36),
            statusIcon.heightAnchor.constraint(equalToConstant: 36),
            pointLabel.leadingAnchor.constraint(equalTo: mode.leadingAnchor),
            pointLabel.topAnchor.constraint(equalTo: mode.topAnchor),
            pointSlider.leadingAnchor.constraint(equalTo: pointLabel.leadingAnchor),
            pointSlider.topAnchor.constraint(equalTo: pointLabel.bottomAnchor, constant: 4),
            pointSlider.widthAnchor.constraint(equalToConstant: 140),
            layerLabel.leadingAnchor.constraint(equalTo: mode.leadingAnchor),
            layerLabel.topAnchor.constraint(equalTo: mode.topAnchor),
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
            mode.widthAnchor.constraint(equalToConstant: 129),
            mode.heightAnchor.constraint(equalToConstant: 36),
            modeMenu.leadingAnchor.constraint(equalTo: mode.leadingAnchor),
            modeMenu.topAnchor.constraint(equalTo: mode.bottomAnchor, constant: 7),
            modeMenu.widthAnchor.constraint(equalToConstant: 170),
            modeMenu.heightAnchor.constraint(equalToConstant: 142),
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
            brand.widthAnchor.constraint(equalToConstant: 118),
            brand.heightAnchor.constraint(equalToConstant: 30),
            brand.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14)
        ])
        view = container
        preferredContentSize = container.frame.size
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard !playback.isHidden else { return }
        let offset: CGFloat = max(info.frame.maxX, resources.isHidden ? 0 : resources.frame.maxX) + 12 > playback.frame.minX ? -112 : -12
        if playbackBottom.constant != offset { playbackBottom.constant = offset }
    }

    @objc private func selectLayer() {
        guard let toolpath else { return }
        let count = Int(layerSlider.doubleValue.rounded())
        layerLabel.stringValue = "显示到第 \(count) 层"
        for (index, node) in toolpath.childNodes.enumerated() { node.isHidden = index >= count }
        canvas.setNeedsDisplay(canvas.bounds)
    }

    @objc private func selectPointSize() {
        for element in pointElements {
            element.pointSize = CGFloat(pointSlider.doubleValue)
            element.maximumPointScreenSpaceRadius = CGFloat(pointSlider.doubleValue)
        }
        canvas.needsDisplay = true
    }

    private func updatePlayback() {
        playButton.image = NSImage(systemSymbolName: playing ? "pause.fill" : "play.fill", accessibilityDescription: playing ? "暂停" : "播放")
        playButton.toolTip = playing ? "暂停" : "播放"
        loopButton.contentTintColor = looping ? .controlAccentColor : .secondaryLabelColor
        timeline.doubleValue = canvas.sceneTime
        timeLabel.stringValue = String(format: "%.1f / %.1f s", canvas.sceneTime, duration)
    }

    private func setPlaying(_ value: Bool) {
        playing = value
        timer?.invalidate()
        timer = nil
        if value {
            if canvas.sceneTime >= duration { canvas.sceneTime = 0 }
            lastTick = ProcessInfo.processInfo.systemUptime
            timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tickAnimation() }
            }
        }
        updatePlayback()
    }

    private func tickAnimation() {
        let now = ProcessInfo.processInfo.systemUptime
        let next = canvas.sceneTime + now - lastTick
        lastTick = now
        if next >= duration {
            canvas.sceneTime = looping ? next.truncatingRemainder(dividingBy: duration) : duration
            if !looping { setPlaying(false) }
        } else { canvas.sceneTime = next }
        canvas.needsDisplay = true
        updatePlayback()
    }

    @objc private func togglePlayback() { setPlaying(!playing) }
    @objc private func restartAnimation() {
        canvas.sceneTime = 0
        lastTick = ProcessInfo.processInfo.systemUptime
        canvas.needsDisplay = true
        updatePlayback()
    }
    @objc private func toggleLoop() { looping.toggle(); updatePlayback() }
    @objc private func seekAnimation() {
        canvas.sceneTime = timeline.doubleValue
        lastTick = ProcessInfo.processInfo.systemUptime
        canvas.needsDisplay = true
        updatePlayback()
    }

    private func configureAnimation(_ content: SCNNode, module: Module?) {
        duration = 0
        func configure(_ node: SCNNode) {
            for key in node.animationKeys {
                guard let player = node.animationPlayer(forKey: key) else { continue }
                player.animation.usesSceneTimeBase = true
                player.animation.isRemovedOnCompletion = false
                player.animation.fillsForward = true
                duration = max(duration, player.animation.duration)
            }
        }
        configure(content)
        content.enumerateChildNodes { node, _ in configure(node) }
        guard duration.isFinite, duration > 0 else { duration = 0; return }
        canvas.sceneTime = 0
        timeline.maxValue = duration
        playback.isHidden = false
        setPlaying(module == .gltf ? OrbitPreferences.autoplay : true)
    }

    private func setModeMenuVisible(_ visible: Bool) {
        selection.menuVisible = visible
        modeMenu.isHidden = !visible
        if let modeMenuMonitor {
            NSEvent.removeMonitor(modeMenuMonitor)
            self.modeMenuMonitor = nil
        }
        guard visible else { return }
        modeMenuMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                guard event.keyCode == 53 else { return event } // Escape
                self.setModeMenuVisible(false)
                return nil
            }
            if let window = self.mode.window, event.window === window {
                let location = event.locationInWindow
                if self.mode.bounds.contains(self.mode.convert(location, from: nil))
                    || self.modeMenu.bounds.contains(self.modeMenu.convert(location, from: nil)) {
                    return event
                }
            }
            self.setModeMenuVisible(false)
            return event
        }
    }

    private func clearControls() {
        setModeMenuVisible(false)
        if playing { setPlaying(false) }
        timer?.invalidate()
        timer = nil
        playback.isHidden = true
        toolpath = nil
        layerSlider.isHidden = true
        layerLabel.isHidden = true
        pointSlider.isHidden = true
        pointLabel.isHidden = true
        pointElements.removeAll()
        selection.index = 0
        mode.isHidden = true
        cube.isHidden = true
        resources.isHidden = true
        resources.removeAllItems()
        info.stringValue = ""
        info.isHidden = true
        display = nil
    }

    private func show(_ stage: LoadingStage) {
        statusIcon.image = NSImage(systemSymbolName: "cube.transparent", accessibilityDescription: nil)
        statusIcon.isHidden = false
        status.stringValue = stage.title
        status.isHidden = false
        bar.doubleValue = Double(stage.rawValue)
        bar.isHidden = false
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        setModeMenuVisible(false)
        if playing { setPlaying(false) }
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
            statusIcon.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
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
            statusIcon.isHidden = true
            showResources(for: url, files: (model.content as? ResourceListing)?.loadedResources ?? [])
            canvas.scene = model.scene
            canvas.pointOfView = model.camera
            canvas.defaultCameraController.automaticTarget = false
            canvas.defaultCameraController.target = SCNVector3Zero
            display = MeshDisplayController(content: model.content)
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
                let legend = NSMutableAttributedString(string: "● 挤出    ● 空移\n估计时间 \(time)  ·  耗材 \(length)")
                legend.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: NSRange(location: 0, length: 1))
                legend.addAttribute(.foregroundColor, value: NSColor.systemGray, range: NSRange(location: 8, length: 1))
                info.attributedStringValue = legend
                info.isHidden = false
            } else if let data = model.info {
                let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))
                var parts: [String] = []
                for (axis, value) in zip(["X", "Y", "Z"], data.dimensions) {
                    let number = Double(value).formatted(format)
                    parts.append("\(axis) \(number)\(data.lengthUnit.map { " " + $0.rawValue } ?? "")")
                }
                let size = (data.lengthUnit == nil ? "单位未知 · " : "") + parts.joined(separator: " × ")
                let file = data.bytes.map { "  ·  " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
                info.stringValue = size + "\n" + data.triangles.formatted() + " 个三角面" + file
                info.isHidden = false
            }
            cube.isHidden = false
            let module = Module.resolve(url.pathExtension)
            if module == .gltf || module == .scene { configureAnimation(model.content, module: module) }
            mode.isHidden = module == .cloud || module == .toolpath
            if module == .cloud {
                var count = 0
                func collect(_ node: SCNNode) {
                    guard let geometry = node.geometry else { return }
                    let points = geometry.elements.filter { $0.primitiveType == .point }
                    count += points.reduce(0) { $0 + $1.primitiveCount }
                    pointElements += points
                    for level in geometry.levelsOfDetail ?? [] {
                        pointElements += level.geometry?.elements.filter { $0.primitiveType == .point } ?? []
                    }
                }
                collect(model.content)
                model.content.enumerateChildNodes { node, _ in collect(node) }
                if let data = model.info {
                    let extent = data.dimensions.map { Double($0).formatted(.number.precision(.fractionLength(0...3))) }
                    let file = data.bytes.map { "  ·  " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
                    info.stringValue = "采样范围（单位未知） " + extent.joined(separator: " × ") + "\n采样点数 " + count.formatted() + file
                }
                pointSlider.isHidden = pointElements.isEmpty
                pointLabel.isHidden = pointElements.isEmpty
                if let first = pointElements.first { pointSlider.doubleValue = Double(first.pointSize) }
            }
        case .failure(let error):
            statusIcon.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            statusIcon.isHidden = false
            showResources(for: url, files: [])
            if error is GLTFResourceAccessDenied {
                statusIcon.image = NSImage(systemSymbolName: "folder.badge.questionmark", accessibilityDescription: nil)
                resourceModel = url
                chooseResources.isHidden = false
            }
            status.stringValue = error.localizedDescription
        }
    }
}

/// Menu entries use the same order as MeshDisplayController.apply.
private final class DisplaySelection: ObservableObject {
    static let modes = [
        (title: "本体", asset: "Surface", symbol: "circle.lefthalf.filled"),
        (title: "锐边", asset: "Edges", symbol: "cube"),
        (title: "叠加线框", asset: "Overlay", symbol: "square.on.square"),
        (title: "仅线框", asset: "Wireframe", symbol: "triangle")
    ]

    @Published var index = 0
    @Published var menuVisible = false
    var onSelect: ((Int) -> Void)?
}

private struct DisplayModeButton: View {
    @ObservedObject var selection: DisplaySelection
    let toggle: () -> Void

    var body: some View {
        let current = DisplaySelection.modes[selection.index]
        Button(action: toggle) {
            HStack(spacing: 7) {
                DisplayModeIcon(index: selection.index)
                Text(current.title).fixedSize()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 10)
            .frame(height: 36)
            .contentShape(Rectangle())
            .modifier(DisplayModeSurface())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("显示模式")
        .accessibilityLabel("显示模式")
        .accessibilityValue(selection.menuVisible ? "\(current.title)，已展开" : current.title)
    }
}

private struct DisplayModeMenu: View {
    @ObservedObject var selection: DisplaySelection
    @Environment(\.colorScheme) private var scheme
    @State private var hovered: Int?

    var body: some View {
        VStack(spacing: 1) {
            ForEach(DisplaySelection.modes.indices, id: \.self) { index in
                let mode = DisplaySelection.modes[index]
                let selected = index == selection.index
                Button {
                    selection.onSelect?(index)
                } label: {
                    HStack(spacing: 7) {
                        DisplayModeIcon(index: index)
                        Text(mode.title)
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark")
                                .foregroundStyle(scheme == .dark ? Color(red: 0.86, green: 0.75, blue: 0.98) : .purple)
                                .accessibilityHidden(true)
                        }
                    }
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .padding(.horizontal, 8)
                    .frame(height: 32)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 8).fill(.purple.opacity(scheme == .dark ? 0.26 : 0.14))
                        } else if hovered == index {
                            RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.10))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    if hovering { hovered = index }
                    else if hovered == index { hovered = nil }
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(5)
        .modifier(DisplayModeSurface())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("显示模式选项")
    }
}

private struct DisplayModeIcon: View {
    let index: Int
    @Environment(\.colorScheme) private var scheme

    private static let light = icons(dark: false)
    private static let dark = icons(dark: true)

    var body: some View {
        let icons = scheme == .dark ? Self.dark : Self.light
        let image = icons[index].map { Image(nsImage: $0).renderingMode(.original) }
            ?? Image(systemName: DisplaySelection.modes[index].symbol)
        image
            .resizable()
            .scaledToFit()
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
    }

    private static func icons(dark: Bool) -> [NSImage?] {
        let bundle = Bundle(for: PreviewViewController.self)
        return DisplaySelection.modes.map { mode in
            guard let url = bundle.url(forResource: mode.asset, withExtension: "svg", subdirectory: "DisplayModes"),
                  var svg = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            if dark {
                svg = svg.replacingOccurrences(of: "#47277E", with: "#E4D8FF")
                    .replacingOccurrences(of: "#6241AA", with: mode.asset == "Wireframe" ? "#C8ADFF" : "#7954C9")
                    .replacingOccurrences(of: "#8966D5", with: "#BB9AFF")
            }
            return NSImage(data: Data(svg.utf8))
        }
    }
}

private struct DisplayModeSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        let dark = scheme == .dark
        let fill = dark ? Color(red: 0.14, green: 0.13, blue: 0.17) : Color(red: 0.98, green: 0.97, blue: 0.99)
        content
            .foregroundStyle(.primary)
            .background(fill, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(dark ? 0.17 : 0.14)).allowsHitTesting(false) }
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

private final class PreviewBrand: NSImageView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateLogo()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLogo()
    }

    private func updateLogo() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let bundle = Bundle(for: PreviewViewController.self)
        let url = bundle.url(forResource: dark ? "Logo-Light" : "Logo", withExtension: "svg")
        image = url.flatMap { NSImage(contentsOf: $0) }
    }
}
