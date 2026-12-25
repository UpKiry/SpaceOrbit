import SwiftUI
import Quartz
import simd
import SceneKit
import OSLog

final class PreviewViewController: NSViewController, QLPreviewingController {
    private let cube = ViewCube()
    private let selection = DisplaySelection()
    private let meshPreferences = MeshDisplayPreferences()
    private lazy var mode = NSHostingView(rootView: DisplayModeButton(selection: selection) { [weak self] in
        guard let self else { return }
        self.setModeMenuVisible(!self.selection.menuVisible)
    })
    private lazy var modeMenu = NSHostingView(rootView: DisplayModeMenu(selection: selection))
    private lazy var thickness = NSHostingView(rootView: LineWidthControl(selection: selection))
    private var modeMenuMonitor: Any?
    private let brand = PreviewBrand()
    private let info = NSTextField(wrappingLabelWithString: "")
    private let infoPanel = PreviewPanel()
    private let adjustment = PreviewPanel()
    private let slider = NSSlider(value: 1, minValue: 1, maxValue: 8, target: nil, action: nil)
    private let sliderLabel = NSTextField(labelWithString: "")
    private var pointElements: [SCNGeometryElement] = []
    private var playbackBottom: NSLayoutConstraint!
    private var playbackCenter: NSLayoutConstraint!
    private let playback = PreviewPanel()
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
        thickness.isHidden = true
        selection.onWidth = { [weak self] width in
            self?.meshPreferences.width = width
            self?.display?.setLineWidth(width)
            self?.canvas.needsDisplay = true
        }
        selection.onSelect = { [weak self] index in
            guard let self else { return }
            self.setModeMenuVisible(false)
            guard self.selection.index != index else { return }
            self.selection.index = index
            self.meshPreferences.mode = index
            self.thickness.isHidden = index == 0
            self.display?.apply(index)
            self.canvas.needsDisplay = true
        }
        info.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        info.maximumNumberOfLines = 4
        info.lineBreakMode = .byWordWrapping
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

        brand.imageScaling = .scaleProportionallyUpOrDown
        brand.setAccessibilityLabel("SpaceOrbit")
        statusIcon.imageScaling = .scaleProportionallyUpOrDown
        statusIcon.contentTintColor = .secondaryLabelColor
        statusIcon.isHidden = true
        for item in [resources, chooseResources, status, statusIcon, bar, brand, mode, thickness, infoPanel, cube, adjustment, playback, modeMenu] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(item)
        }
        infoPanel.embed(info)
        sliderLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        slider.target = self
        slider.action = #selector(adjustValue)
        let controls = NSStackView(views: [sliderLabel, slider])
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 4
        adjustment.embed(controls)
        slider.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true
        timeline.setAccessibilityLabel("动画进度")
        timeline.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeline.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for button in [playButton, restartButton, loopButton] {
            button.bezelStyle = .texturedRounded
            button.imagePosition = .imageOnly
            button.widthAnchor.constraint(equalToConstant: 30).isActive = true
        }
        loopButton.setButtonType(.pushOnPushOff)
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
        let transport = NSStackView(views: [restartButton, playButton, timeline, timeLabel, loopButton])
        transport.spacing = 6
        transport.alignment = .centerY
        transport.detachesHiddenViews = true
        timeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeLabel.lineBreakMode = .byTruncatingTail
        timeline.widthAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        playback.embed(transport)
        let width = bar.widthAnchor.constraint(equalToConstant: 240)
        width.priority = .defaultHigh
        let preferredWidth = playback.widthAnchor.constraint(equalToConstant: 340)
        preferredWidth.priority = .defaultHigh
        playbackCenter = playback.centerXAnchor.constraint(equalTo: container.centerXAnchor)
        playbackBottom = playback.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16)
        NSLayoutConstraint.activate([
            playbackCenter, playbackBottom, preferredWidth,
            playback.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -32),
            statusIcon.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            statusIcon.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -12),
            statusIcon.widthAnchor.constraint(equalToConstant: 36),
            statusIcon.heightAnchor.constraint(equalToConstant: 36),
            adjustment.leadingAnchor.constraint(equalTo: mode.leadingAnchor),
            adjustment.topAnchor.constraint(equalTo: mode.topAnchor),
            adjustment.widthAnchor.constraint(equalToConstant: 184),
            chooseResources.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 12),
            chooseResources.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            status.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            status.bottomAnchor.constraint(equalTo: container.centerYAnchor, constant: -6),
            status.widthAnchor.constraint(equalTo: container.widthAnchor, multiplier: 0.9),
            bar.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            bar.topAnchor.constraint(equalTo: container.centerYAnchor, constant: 6),
            bar.widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, multiplier: 0.7), width,
            thickness.leadingAnchor.constraint(equalTo: mode.trailingAnchor, constant: 8),
            thickness.centerYAnchor.constraint(equalTo: mode.centerYAnchor),
            thickness.widthAnchor.constraint(equalToConstant: 132),
            thickness.heightAnchor.constraint(equalToConstant: 36),
            mode.heightAnchor.constraint(equalToConstant: 36),
            modeMenu.leadingAnchor.constraint(equalTo: mode.leadingAnchor),
            modeMenu.topAnchor.constraint(equalTo: mode.bottomAnchor, constant: 7),
            modeMenu.widthAnchor.constraint(equalToConstant: 170),
            modeMenu.heightAnchor.constraint(equalToConstant: 142),
            mode.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            mode.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            cube.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            cube.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            cube.widthAnchor.constraint(equalToConstant: 114),
            cube.heightAnchor.constraint(equalToConstant: 114),
            resources.leadingAnchor.constraint(equalTo: brand.leadingAnchor),
            resources.trailingAnchor.constraint(lessThanOrEqualTo: cube.leadingAnchor, constant: -6),
            resources.bottomAnchor.constraint(equalTo: infoPanel.topAnchor, constant: -6),
            infoPanel.leadingAnchor.constraint(equalTo: brand.leadingAnchor),
            infoPanel.trailingAnchor.constraint(lessThanOrEqualTo: cube.leadingAnchor, constant: -12),
            infoPanel.bottomAnchor.constraint(equalTo: brand.topAnchor, constant: -6),
            brand.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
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
        // Keep the bar in the bottom gap if it fits. Otherwise lift it above the tallest overlay.
        let overlays = [brand, infoPanel, resources, cube].filter { !$0.isHidden }
        let left = overlays.filter { $0 !== cube }.map(\.frame.maxX).max() ?? brand.frame.maxX
        let half = playback.frame.width / 2
        let lower = left + 12 + half
        let upper = cube.frame.minX - 12 - half
        let center = view.bounds.midX
        let fits = lower <= upper
        let shift = fits ? min(max(center, lower), upper) - center : 0
        let height = overlays.map { view.isFlipped ? view.bounds.maxY - $0.frame.minY : $0.frame.maxY }.max() ?? 0
        let bottom = fits ? -16 : -height - 12
        if playbackCenter.constant != shift { playbackCenter.constant = shift }
        if playbackBottom.constant != bottom { playbackBottom.constant = bottom }
        let compact = playback.frame.width < 300
        if timeLabel.isHidden != compact { timeLabel.isHidden = compact }
    }

    private func configureSlider(title: String, value: Double, maximum: Double) {
        slider.setAccessibilityLabel(title)
        slider.maxValue = max(2, maximum)
        slider.isEnabled = maximum > 1
        slider.doubleValue = value
        adjustment.isHidden = false
        updateSliderLabel()
    }

    private func updateSliderLabel() {
        if let toolpath {
            sliderLabel.stringValue = "层数  \(Int(slider.doubleValue.rounded())) / \(toolpath.childNodes.count)"
        } else {
            sliderLabel.stringValue = "点大小  " + slider.doubleValue.formatted(.number.precision(.fractionLength(0...1)))
        }
        slider.setAccessibilityValueDescription(sliderLabel.stringValue)
    }

    @objc private func adjustValue() {
        if let toolpath {
            let count = Int(slider.doubleValue.rounded())
            slider.integerValue = count
            for (index, node) in toolpath.childNodes.enumerated() { node.isHidden = index >= count }
        } else {
            for element in pointElements {
                element.pointSize = CGFloat(slider.doubleValue)
                element.maximumPointScreenSpaceRadius = CGFloat(slider.doubleValue)
            }
        }
        updateSliderLabel()
        canvas.needsDisplay = true
    }

    private func updatePlayback() {
        playButton.image = NSImage(systemSymbolName: playing ? "pause.fill" : "play.fill", accessibilityDescription: playing ? "暂停" : "播放")
        playButton.toolTip = playing ? "暂停" : "播放"
        loopButton.state = looping ? .on : .off
        loopButton.contentTintColor = looping ? .controlAccentColor : .secondaryLabelColor
        updateTimeline()
    }

    private func updateTimeline() {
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
        updateTimeline()
    }

    @objc private func togglePlayback() { setPlaying(!playing) }
    @objc private func restartAnimation() {
        canvas.sceneTime = 0
        lastTick = ProcessInfo.processInfo.systemUptime
        canvas.needsDisplay = true
        updateTimeline()
    }
    @objc private func toggleLoop() { looping.toggle(); updatePlayback() }
    @objc private func seekAnimation() {
        canvas.sceneTime = timeline.doubleValue
        lastTick = ProcessInfo.processInfo.systemUptime
        canvas.needsDisplay = true
        updateTimeline()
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
        selection.highlighted = nil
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
                guard let window = self.mode.window, event.window === window,
                      event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
                switch event.keyCode {
                case 53: // Escape
                    self.setModeMenuVisible(false)
                case 125, 126: // Down, up
                    let current = self.selection.highlighted ?? self.selection.index
                    let count = DisplaySelection.modes.count
                    self.selection.highlighted = (current + (event.keyCode == 125 ? 1 : -1) + count) % count
                case 36, 76: // Return, keypad Enter
                    self.selection.onSelect?(self.selection.highlighted ?? self.selection.index)
                default: return event
                }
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
        canvas.stopTurn()
        setModeMenuVisible(false)
        if playing { setPlaying(false) }
        timer?.invalidate()
        timer = nil
        playback.isHidden = true
        toolpath = nil
        adjustment.isHidden = true
        pointElements.removeAll()
        thickness.isHidden = true
        mode.isHidden = true
        cube.isHidden = true
        resources.isHidden = true
        resources.removeAllItems()
        info.stringValue = ""
        infoPanel.isHidden = true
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
        canvas.stopTurn()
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
        let summary = files.isEmpty ? "管理文件夹授权" : "外部资源（\(files.count)）"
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

    private func showInfo(_ text: NSMutableAttributedString) {
        let lines = text.mutableString
        let first = lines.lineRange(for: NSRange(location: 0, length: 0))
        text.addAttribute(.font, value: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), range: first)
        let detail = NSRange(location: first.length, length: text.length - first.length)
        text.addAttributes([.foregroundColor: NSColor.secondaryLabelColor,
                            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)], range: detail)
        info.attributedStringValue = text
        info.toolTip = text.string
        infoPanel.isHidden = false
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
            if Module.resolve(url.pathExtension) == .toolpath,
               let metadata = GCodeStatistics(node: model.content),
               metadata.layers > 0 {
                let layers = metadata.layers
                toolpath = model.content
                configureSlider(title: "显示层数", value: Double(layers), maximum: Double(layers))
                adjustValue()
                let time = metadata.seconds < 60 ? "\(Int(metadata.seconds.rounded())) 秒" : "\(Int(metadata.seconds / 60)) 分钟"
                let length = "\((metadata.filamentMM / 1000).formatted()) m"
                let legend = NSMutableAttributedString(string: "● 挤出    ● 空移\n估计时间 \(time)  ·  耗材 \(length)")
                legend.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: NSRange(location: 0, length: 1))
                legend.addAttribute(.foregroundColor, value: NSColor.systemGray, range: NSRange(location: 8, length: 1))
                showInfo(legend)
            } else if let data = model.info {
                let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))
                var parts: [String] = []
                for (axis, value) in zip(["X", "Y", "Z"], data.dimensions) {
                    let number = Double(value).formatted(format)
                    parts.append("\(axis) \(number)\(data.lengthUnit.map { " " + $0.rawValue } ?? "")")
                }
                let size = (data.lengthUnit == nil ? "单位未知 · " : "") + parts.joined(separator: " × ")
                let file = data.bytes.map { "  ·  " + ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
                showInfo(NSMutableAttributedString(string: size + "\n" + data.triangles.formatted() + " 个三角面" + file))
            }
            cube.isHidden = false
            let module = Module.resolve(url.pathExtension)
            if module == .gltf || module == .scene { configureAnimation(model.content, module: module) }
            mode.isHidden = module == .cloud || module == .toolpath
            if !mode.isHidden {
                let controller = MeshDisplayController(content: model.content)
                display = controller
                selection.index = meshPreferences.mode
                selection.width = meshPreferences.width
                controller.setLineWidth(selection.width)
                thickness.isHidden = selection.index == 0
                if selection.index != 0 { controller.apply(selection.index) }
            }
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
                    showInfo(NSMutableAttributedString(string: "采样范围（单位未知） " + extent.joined(separator: " × ") + "\n采样点数 " + count.formatted() + file))
                }
                if let first = pointElements.first {
                    configureSlider(title: "点大小", value: Double(first.pointSize), maximum: 8)
                }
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

private final class PreviewPanel: NSVisualEffectView {
    func embed(_ content: NSView) {
        material = .popover
        blendingMode = .withinWindow
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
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

    @Published var width = 1.0
    var onWidth: ((Double) -> Void)?
    @Published var index = 0
    @Published var highlighted: Int?
    @Published var menuVisible = false
    var onSelect: ((Int) -> Void)?
}

private struct LineWidthControl: View {
    @ObservedObject var selection: DisplaySelection

    var body: some View {
        Slider(value: Binding(get: { selection.width }, set: { width in
            selection.width = width
            selection.onWidth?(width)
        }), in: 1...3) { Text("线宽") }
            .labelsHidden()
            .controlSize(.small)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .modifier(DisplayModeSurface())
            .help("线宽")
            .accessibilityValue(selection.width.formatted(.number.precision(.fractionLength(1))) + " 像素")
    }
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
        .fixedSize()
        .help("显示模式")
        .accessibilityLabel("显示模式")
        .accessibilityValue(selection.menuVisible ? "\(current.title)，已展开" : current.title)
    }
}

private struct DisplayModeMenu: View {
    @ObservedObject var selection: DisplaySelection
    @Environment(\.colorScheme) private var scheme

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
                        if selection.highlighted == index {
                            RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.10))
                                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.4)) }
                        } else if selected {
                            RoundedRectangle(cornerRadius: 8).fill(.purple.opacity(scheme == .dark ? 0.26 : 0.14))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    if hovering { selection.highlighted = index }
                    else if selection.highlighted == index { selection.highlighted = nil }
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
        content
            .foregroundStyle(.primary)
            .background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(dark ? 0.17 : 0.14)).allowsHitTesting(false) }
    }
}

private final class OrbitCanvas: SCNView {
    private var focus: SIMD3<Float> { SIMD3<Float>(defaultCameraController.target) }

    private var turnLink: CADisplayLink?
    private var turn: (start: simd_quatf, end: simd_quatf, center: SIMD3<Float>, radius: Float, began: CFTimeInterval)?

    func stopTurn() {
        if turnLink != nil { rendersContinuously = false }
        turnLink?.invalidate()
        turnLink = nil
        turn = nil
    }

    override func mouseDown(with event: NSEvent) {
        stopTurn()
        super.mouseDown(with: event)
    }

    override func magnify(with event: NSEvent) {
        stopTurn()
        super.magnify(with: event)
    }

    // Keep SceneKit's turntable, pinch, precision scroll and momentum handlers.
    override func scrollWheel(with event: NSEvent) {
        stopTurn()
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

    override func rightMouseDown(with event: NSEvent) {
        stopTurn()
        defaultCameraController.stopInertia()
    }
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
        stopTurn()
        let end = simd_quatf(ViewOrientation.basis(simd_normalize(direction)))
        let start = camera.simdOrientation
        let center = focus
        turn = (start, end, center, simd_distance(camera.simdPosition, center), CACurrentMediaTime())
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || abs(simd_dot(start.vector, end.vector)) > 0.99999 {
            advanceTurn(elapsed: ViewOrientation.duration)
            return
        }
        // Submit motion in the down event, before waiting for the display link or mouse-up.
        rendersContinuously = true
        advanceTurn(elapsed: 1.0 / 120)
        SCNTransaction.flush()
        let link = displayLink(target: self, selector: #selector(tickTurn(_:)))
        turnLink = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func tickTurn(_ link: CADisplayLink) {
        guard let turn, link === turnLink else { return }
        advanceTurn(elapsed: max(1.0 / 120, link.targetTimestamp - turn.began))
    }

    private func advanceTurn(elapsed: CFTimeInterval) {
        guard let turn, let camera = pointOfView else { stopTurn(); return }
        let orientation = ViewOrientation.turn(from: turn.start, to: turn.end, elapsed: elapsed)
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        camera.simdOrientation = orientation
        camera.simdPosition = turn.center + orientation.act(SIMD3(0, 0, turn.radius))
        SCNTransaction.commit()
        needsDisplay = true
        if elapsed >= ViewOrientation.duration { stopTurn() }
    }
}

// The rounded outline clips both the visible faces and their invisible hit regions.
private final class ViewCube: NSView, SCNSceneRendererDelegate {
    typealias Vector = SIMD3<Float>
    weak var canvas: OrbitCanvas?
    private var rotation = simd_quatf(real: 1, imag: .zero)
    private struct Target {
        let path: NSBezierPath
        let direction: Vector
        let normal: Vector
    }
    private let scale: CGFloat = 24
    private var outline = NSBezierPath()
    private var faces: [Target] = []
    private var targets: [Target] = []
    private var pointer: CGPoint?
    private var hover: Vector? {
        didSet { if hover != oldValue { needsDisplay = true } }
    }
    private var press: CGPoint?
    private var downMonitor: Any?
    private var handledDown: TimeInterval?
    private let timing = Logger(subsystem: "dev.spaceorbit.preview", category: "ViewCube")
    private var pendingFrame: (start: simd_quatf, received: TimeInterval, submitted: TimeInterval)?
    private var dragging = false
    private var tracking: NSTrackingArea?
    private let titles: [Vector: String] = [
        Vector(1, 0, 0): "右", Vector(-1, 0, 0): "左", Vector(0, 1, 0): "上",
        Vector(0, -1, 0): "下", Vector(0, 0, 1): "前", Vector(0, 0, -1): "后"
    ]

    nonisolated func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        guard let camera = renderer.pointOfView else { return }
        let rendered = CACurrentMediaTime()
        let sceneID = ObjectIdentifier(scene)
        let orientation = camera.presentation.simdWorldOrientation.inverse
        DispatchQueue.main.async { [weak self] in
            guard let self, self.canvas?.scene.map(ObjectIdentifier.init) == sceneID, self.rotation.vector != orientation.vector else { return }
            if let sample = self.pendingFrame, rendered >= sample.submitted,
               abs(simd_dot(sample.start.vector, orientation.vector)) < 0.9999999 {
                let renderMS = Int((rendered - sample.submitted) * 1000)
                let totalMS = Int((rendered - sample.received) * 1000)
                self.timing.notice("Changed frame: submit-to-render=\(renderMS)ms handler-to-render=\(totalMS)ms")
                self.pendingFrame = nil
            }
            self.rotation = orientation
            self.rebuildTargets()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        // Quick Look may be hosted outside the active application.
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited], owner: self)
        addTrackingArea(area)
        tracking = area
        if let window { updatePointer(window.mouseLocationOutsideOfEventStream) }
    }

    override func layout() {
        super.layout()
        rebuildTargets()
    }

    private var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }

    private func project(_ point: Vector, scale: CGFloat? = nil) -> CGPoint {
        let p = rotation.act(point)
        let scale = scale ?? self.scale
        return CGPoint(x: center.x + scale * CGFloat(p.x), y: center.y + scale * CGFloat(p.y))
    }

    private func rebuildTargets() {
        outline = NSBezierPath()
        for p in ViewOrientation.outline(rotation) {
            let point = CGPoint(x: center.x + CGFloat(p.x) * scale, y: center.y + CGFloat(p.y) * scale)
            if outline.isEmpty { outline.move(to: point) } else { outline.line(to: point) }
        }
        outline.close()
        faces.removeAll(keepingCapacity: true)
        targets.removeAll(keepingCapacity: true)
        let cuts: [Float] = [-1, -0.64, 0.64, 1]
        for face in titles.keys {
            let normal = rotation.act(face)
            guard normal.z > 0.0001 else { continue }
            let (u, v, _) = ViewOrientation.basis(face).columns
            func patch(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> NSBezierPath {
                let path = NSBezierPath()
                path.move(to: project(face + u * a + v * c))
                path.line(to: project(face + u * b + v * c))
                path.line(to: project(face + u * b + v * d))
                path.line(to: project(face + u * a + v * d))
                path.close()
                return path
            }
            faces.append(Target(path: patch(-1, 1, -1, 1), direction: face, normal: normal))
            for i in 0..<3 {
                for j in 0..<3 {
                    let direction = ViewOrientation.target(normal: face, u: Float(i - 1), v: Float(j - 1))
                    let path = patch(cuts[i], cuts[i + 1], cuts[j], cuts[j + 1])
                    targets.append(Target(path: path, direction: direction, normal: normal))
                }
            }
        }
        if press == nil { hover = pointer.flatMap(target) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let x = Vector(1, 0, 0), y = Vector(0, 1, 0), z = Vector(0, 0, 1)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        func label(_ text: String, at point: CGPoint, color: NSColor, size: CGFloat) {
            let title = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: color
            ])
            title.draw(at: CGPoint(x: point.x - title.size().width / 2, y: point.y - title.size().height / 2))
        }
        for (axis, name, color) in [(x, "X", NSColor.systemRed), (y, "Y", .systemGreen), (z, "Z", .systemBlue)] {
            let p = rotation.act(axis)
            let length = CGFloat(hypot(p.x, p.y))
            guard length > 0.23 else { continue }
            let line = NSBezierPath()
            line.move(to: center)
            line.line(to: project(axis, scale: 41 / length))
            line.lineWidth = 1.7
            line.lineCapStyle = .round
            color.setStroke()
            line.stroke()
            label(name, at: project(axis, scale: 49 / length), color: color, size: 10)
        }
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSColor(white: dark ? 0.32 : 0.84, alpha: 1).setFill()
        outline.fill()
        context.saveGState()
        outline.addClip()
        let light = simd_normalize(Vector(-0.35, 0.85, 0.4))
        for item in faces {
            let shade = CGFloat(simd_dot(item.normal, light))
            let white = (dark ? 0.24 : 0.82) + shade * 0.13
            let top = NSColor(white: white + 0.055, alpha: 1)
            let bottom = NSColor(white: white - 0.04, alpha: 1)
            NSGradient(starting: top, ending: bottom)?.draw(in: item.path, angle: -90)
        }
        if let hover {
            let highlight = NSBezierPath()
            for item in targets where item.direction == hover { highlight.append(item.path) }
            highlight.windingRule = .nonZero
            NSColor.controlAccentColor.withAlphaComponent(press == nil ? 0.76 : 1).setFill()
            highlight.fill()
        }
        context.restoreGState()
        NSColor.labelColor.withAlphaComponent(0.25).setStroke()
        outline.lineWidth = 0.8
        outline.stroke()
        for item in faces where item.normal.z > 0.12 {
            guard let title = titles[item.direction] else { continue }
            let (u, v, _) = ViewOrientation.basis(item.direction).columns
            let right = rotation.act(u), up = rotation.act(v)
            let origin = project(item.direction)
            context.saveGState()
            context.concatenate(CGAffineTransform(a: CGFloat(right.x), b: CGFloat(right.y),
                                                  c: CGFloat(up.x), d: CGFloat(up.y),
                                                  tx: origin.x, ty: origin.y))
            context.setAlpha(min(1, CGFloat(item.normal.z - 0.12) / 0.2))
            label(title, at: .zero, color: item.direction == hover ? .selectedMenuItemTextColor : .labelColor, size: 15)
            context.restoreGState()
        }
    }

    private func target(_ point: CGPoint) -> Vector? {
        guard outline.contains(point) else { return nil }
        return targets.first { $0.path.contains(point) }?.direction
    }

    private func updatePointer(_ location: CGPoint) {
        let point = convert(location, from: nil)
        pointer = bounds.contains(point) ? point : nil
        if press == nil { hover = pointer.flatMap(target) }
    }

    override func mouseEntered(with event: NSEvent) { updatePointer(event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { updatePointer(event.locationInWindow) }
    override func mouseExited(with event: NSEvent) {
        pointer = nil
        hover = nil
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let downMonitor { NSEvent.removeMonitor(downMonitor) }
        downMonitor = nil
        handledDown = nil
        press = nil
        pendingFrame = nil
        super.viewWillMove(toWindow: newWindow)
        guard newWindow != nil else { return }
        // Start before window gesture arbitration. Keep normal delivery for dragging and release.
        downMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window,
                  !self.isHiddenOrHasHiddenAncestor, let content = window.contentView,
                  self.bounds.contains(self.convert(event.locationInWindow, from: nil)),
                  content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) === self
            else { return event }
            self.beginPress(event, early: true)
            return event
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard handledDown != event.timestamp else { return }
        beginPress(event, early: false)
    }

    private func beginPress(_ event: NSEvent, early: Bool) {
        let received = CACurrentMediaTime()
        handledDown = event.timestamp
        updatePointer(event.locationInWindow)
        press = event.locationInWindow
        dragging = false
        needsDisplay = true
        pendingFrame = nil
        guard let canvas else { return }
        let direction = event.clickCount == 2 ? Vector(2.2, 1.6, 2.7) : hover
        guard let direction else {
            canvas.stopTurn()
            canvas.defaultCameraController.stopInertia()
            return
        }
        let start = rotation
        let submitted = CACurrentMediaTime()
        canvas.face(direction)
        let inputMS = Int((received - event.timestamp) * 1000)
        let handlerMS = Int((CACurrentMediaTime() - received) * 1000)
        timing.notice("Press: early=\(early) event-to-handler=\(inputMS)ms handler=\(handlerMS)ms")
        pendingFrame = (start, received, submitted)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let press, let canvas else { return }
        let point = event.locationInWindow
        guard dragging || hypot(point.x - press.x, point.y - press.y) > 3 else { return }
        if !dragging { canvas.stopTurn(); pendingFrame = nil }
        dragging = true
        hover = nil
        canvas.defaultCameraController.rotateBy(x: -Float(event.deltaX), y: -Float(event.deltaY))
        canvas.needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        press = nil
        updatePointer(event.locationInWindow)
        needsDisplay = true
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
