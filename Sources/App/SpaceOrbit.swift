import SwiftUI

private extension Module {
    var symbol: String {
        switch self {
        case .mesh: "cube"
        case .cad: "pencil.and.ruler"
        case .sculta: "chevron.left.forwardslash.chevron.right"
        case .scene: "square.3.layers.3d"
        case .gltf: "globe"
        case .manufacturing: "printer"
        case .toolpath: "point.topleft.down.to.point.bottomright.curvepath"
        case .cloud: "circle.dotted"
        }
    }
}

// One observer per download. The pinned package size also works without Content-Length.
private final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private var observation: NSKeyValueObservation?
    let report: @Sendable (Int64) -> Void

    init(report: @escaping @Sendable (Int64) -> Void) {
        self.report = report
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.observe(\.countOfBytesReceived, options: [.initial, .new]) { [report] task, _ in
            report(task.countOfBytesReceived)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        observation = nil
    }
}

@main
struct SpaceOrbit: App {
    var body: some Scene {
        Window("SpaceOrbit", id: "settings") {
            MainWindow()
                .frame(minWidth: 760, minHeight: 540)
        }
        .defaultSize(width: 880, height: 600)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
    }
}

@MainActor @Observable
private final class ModuleStore {
    var installed: Set<Module> = Set(Module.allCases.filter { module in
        guard let url = ModulePackage.current(module)?.directory(for: module) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    })
    var enabled = Set(Module.allCases.filter { OrbitPreferences.isEnabled($0.rawValue) })
    var percent = 0
    private var operation = UUID()
    var busy: Module?
    var message: [Module: String] = [:]
    var preferenceError: String?

    var active: [Module] {
        Module.allCases.filter { $0.bundled || (installed.contains($0) && enabled.contains($0)) }
    }

    func setEnabled(_ value: Bool, for module: Module) {
        OrbitPreferences.setEnabled(value, for: module.rawValue)
        let actual = OrbitPreferences.isEnabled(module.rawValue)
        if actual { enabled.insert(module) } else { enabled.remove(module) }
        if actual != value { preferenceError = "无法保存 \(module.rawValue) 的启用状态。" }
    }

    func change(_ package: ModulePackage, _ module: Module, remove: Bool) {
        guard busy == nil else { return }
        let id = UUID()
        operation = id
        percent = 0
        busy = module
        message[module] = nil
        Task { [self] in
            defer { busy = nil }
            do {
                try await Self.update(package, for: module, remove: remove) { [self] bytes in
                    let value = Int(min(bytes, Int64(package.size)) * 100 / Int64(max(1, package.size)))
                    Task { @MainActor [self] in
                        guard self.operation == id, self.busy == module, value > self.percent else { return }
                        self.percent = value
                    }
                }
                if remove { installed.remove(module) } else {
                    installed.insert(module)
                    if OrbitPreferences.isEnabled(module.rawValue) { enabled.insert(module) }
                }
            } catch { message[module] = error.localizedDescription }
        }
    }

    nonisolated private static func update(_ package: ModulePackage, for module: Module, remove: Bool,
                                           report: @escaping @Sendable (Int64) -> Void) async throws {
        guard let target = package.directory(for: module) else { throw ModulePackage.Failure.group }
        if remove {
            try FileManager.default.removeItem(at: target)
            return
        }
        guard let url = URL(string: package.url) else { throw ModulePackage.Failure.network }
        let observer = DownloadProgress(report: report)
        let session = URLSession(configuration: .ephemeral, delegate: observer, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (file, response) = try await session.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == package.size
        else { throw ModulePackage.Failure.network }
        report(Int64(package.size))
        let metadata = try file.resourceValues(forKeys: [.quarantinePropertiesKey])
        try package.install(Data(contentsOf: file), at: target, quarantine: metadata.quarantineProperties)
    }
}

private enum WindowPage: String, CaseIterable, Identifiable {
    case overview = "概览", extensions = "扩展管理", settings = "设置", about = "关于"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: "house"
        case .extensions: "square.grid.2x2"
        case .settings: "gearshape"
        case .about: "info.circle"
        }
    }
}

private struct MainWindow: View {
    @State private var selection: WindowPage? = .overview
    @State private var store = ModuleStore()
    @State private var query = ""

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 4) {
                    OrbitMark(size: 34)
                    Text("SpaceOrbit").font(.custom("Avenir Next", size: 18))
                }
                .padding(.leading, 16)
                .padding(.top, 44)
                List(WindowPage.allCases, selection: $selection) { page in
                    Label(page.rawValue, systemImage: page.symbol).tag(page)
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                Text(AppVersion.description)
                    .font(.caption).foregroundStyle(.secondary)
                    .padding([.leading, .bottom], 18)
            }
            .frame(width: 194)
            .background(.regularMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text((selection ?? .overview).rawValue)
                    .font(.largeTitle)
                    .padding(.horizontal, 20).padding(.top, 24)
                Group {
                    switch selection ?? .overview {
                    case .overview: OverviewPage(active: store.active) { selection = .extensions }
                    case .extensions: ExtensionsView(store: store, query: $query)
                    case .settings: SettingsPage()
                    case .about: AboutPage()
                    }
                }
                .formStyle(.grouped)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
    }
}

private enum AppVersion {
    static let description = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "开发版")
        + " · 构建 " + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—")
}

private struct OrbitMark: View {
    let size: CGFloat

    var body: some View {
        Image("OrbitMark").resizable().scaledToFit()
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct OverviewPage: View {
    let active: [Module]
    let manage: () -> Void

    var body: some View {
        Form {
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Text("SpaceOrbit").font(.custom("Avenir Next", size: 25))
                    Text("在 Finder 中快速查看三维模型。")
                    Text("拖动旋转，捏合缩放。").foregroundStyle(.secondary)
                }
                Spacer()
                OrbitMark(size: 132)
            }
            .padding(10)
            Section("快速开始") {
                Label("在 Finder 中选中模型，按空格键预览，再按一次关闭。", systemImage: "space")
                LabeledContent {
                    Button("管理扩展", action: manage)
                } label: {
                    Label("已启用的模块", systemImage: "cube")
                    Text(active.map(\.rawValue).joined(separator: " · "))
                }
            }
        }
    }
}

private struct ExtensionsView: View {
    let store: ModuleStore
    @Binding var query: String
    @State private var removal: Module?
    @State private var settingsModule: Module?

    private var matches: [Module] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return Module.allCases.filter { item in
            term.isEmpty || ([item.rawValue] + item.formats).contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            TextField("搜索模块名称或文件格式", text: $query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .padding(.horizontal, 20).padding(.top, 12)
            if matches.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                Form {
                    let available = matches.filter { !$0.bundled && !store.installed.contains($0) }
                    modules("已安装", matches.filter { $0.bundled || store.installed.contains($0) })
                    modules("可下载", available.filter { ModulePackage.current($0) != nil })
                    modules("计划支持", available.filter { ModulePackage.current($0) == nil })
                }
            }
        }
        .confirmationDialog("卸载扩展？", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { module in
            Button("卸载", role: .destructive) {
                if let package = ModulePackage.current(module) { store.change(package, module, remove: true) }
                removal = nil
            }
            Button("取消", role: .cancel) { removal = nil }
        }
        .alert("设置未保存", isPresented: Binding(
            get: { store.preferenceError != nil }, set: { if !$0 { store.preferenceError = nil } }
        )) {
            Button("好") { store.preferenceError = nil }
        } message: { Text(store.preferenceError ?? "") }
        .sheet(item: $settingsModule) { _ in
            GLTFSettingsView()
        }
    }

    @ViewBuilder
    private func modules(_ title: String, _ items: [Module]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { module in
                    ModuleRow(module: module, store: store,
                              configure: { settingsModule = module },
                              uninstall: { removal = module })
                }
            }
        }
    }
}

private struct ModuleRow: View {
    let module: Module
    let store: ModuleStore
    let configure: () -> Void
    let uninstall: () -> Void

    var body: some View {
        VStack(alignment: .leading) {
            LabeledContent {
                controls
            } label: {
                Label(module.rawValue, systemImage: module.symbol)
                Text(module.formats.joined(separator: " · ").uppercased())
            }
            if let error = store.message[module] { Text(error).foregroundStyle(.red) }
        }
    }

    @ViewBuilder private var controls: some View {
        if module.bundled {
            Text("内置")
        } else if store.busy == module {
            if store.installed.contains(module) {
                Text("正在卸载")
            } else if store.percent == 100 {
                Text("正在校验并安装")
            } else {
                ProgressView(value: Double(store.percent), total: 100)
                    .frame(width: 96).accessibilityLabel("下载 \(module.rawValue)")
                Text("\(store.percent)%").monospacedDigit()
            }
        } else if store.installed.contains(module) {
            HStack(spacing: 12) {
                if module == .gltf {
                    Button("glTF 设置", systemImage: "gearshape", action: configure)
                        .labelStyle(.iconOnly).help("glTF 设置")
                }
                Toggle("启用 \(module.rawValue)", isOn: Binding(
                    get: { store.enabled.contains(module) },
                    set: { store.setEnabled($0, for: module) }
                )).labelsHidden().toggleStyle(.switch)
                Button("卸载 \(module.rawValue)", systemImage: "trash", role: .destructive, action: uninstall)
                    .labelStyle(.iconOnly).help("卸载 \(module.rawValue)")
                    .disabled(store.busy != nil)
            }
        } else if let package = ModulePackage.current(module) {
            HStack {
                Text(ByteCountFormatter.string(fromByteCount: Int64(package.size), countStyle: .file))
                Button("下载") { store.change(package, module, remove: false) }
                    .disabled(store.busy != nil)
            }
        } else {
            Text("未发布")
        }
    }
}

private struct AutoplaySetting: View {
    @State private var autoplay = OrbitPreferences.autoplay
    @State private var failed = false

    var body: some View {
        Toggle("自动播放 glTF 首段动画", isOn: $autoplay)
            .toggleStyle(.switch)
            .onChange(of: autoplay) { _, value in
                OrbitPreferences.autoplay = value
                autoplay = OrbitPreferences.autoplay
                if autoplay != value { failed = true }
            }
            .alert("无法保存自动播放设置", isPresented: $failed) { Button("好") {} }
    }
}

private struct GLTFSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("glTF 设置").font(.title2)
            AutoplaySetting()
            Text("仅影响快速查看，缩略图保持静态。").foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 360)
    }
}

private struct SettingsPage: View {
    @State private var showSteps = false
    var body: some View {
        Form {
            if ModulePackage.current(.gltf) != nil {
                Section("预览") { AutoplaySetting() }
            }
            Section("Finder 快速查看") {
                DisclosureGroup("如何启用预览和缩略图", isExpanded: $showSteps) {
                    Text("打开系统设置，搜索“快速查看”，检查 SpaceOrbit 的预览和缩略图扩展是否已启用。")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct AboutPage: View {
    var body: some View {
        Form {
            HStack(spacing: 14) {
                OrbitMark(size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text("SpaceOrbit").font(.title)
                    Text(AppVersion.description)
                    Text("macOS 14 及以上 · Apple Silicon").foregroundStyle(.secondary)
                }
                Spacer()
                Link("查看最新版本", destination: URL(string: "https://github.com/UpKiry/SpaceOrbit/releases/latest")!)
                    .buttonStyle(.bordered)
            }
            Section("信息与许可") {
                Link("版本记录", destination: URL(string: "https://github.com/UpKiry/SpaceOrbit/releases")!)
                LabeledContent("版权", value: "© 2026 SpaceOrbit contributors")
                if let license = Bundle.main.url(forResource: "LICENSE", withExtension: nil) {
                    Link("Apache License 2.0", destination: license)
                }
                if let notices = Bundle.main.url(forResource: "third-party-notices", withExtension: "md") {
                    Link("第三方许可", destination: notices)
                }
            }
        }
    }
}
