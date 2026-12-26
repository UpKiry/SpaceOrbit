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

private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "SpaceOrbit"

@main
struct SpaceOrbit: App {
    var body: some Scene {
        Window(appName, id: "settings") {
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
    var installed: Set<Module>
    var enabled: Set<Module>
    var percent = 0
    private var operation = UUID()
    var busy: Module?
    var message: [Module: String] = [:]
    var preferenceError: String?

    init() {
        installed = Set(Module.allCases.filter { module in
            guard let url = ModulePackage.current(module)?.directory(for: module) else { return false }
            return FileManager.default.fileExists(atPath: url.path)
        })
        enabled = Set(Module.allCases.filter { OrbitPreferences.isEnabled($0.rawValue) })
        message = [:]
        if Bundle.main.bundleIdentifier == "dev.spaceorbit.development" {
            for module in Module.allCases where !module.bundled && !installed.contains(module) {
                guard let package = ModulePackage.current(module),
                      let resource = Bundle.main.url(forResource: module.rawValue, withExtension: "orbit", subdirectory: "Modules"),
                      let data = try? Data(contentsOf: resource),
                      let target = package.directory(for: module) else { continue }
                do {
                    try package.install(data, at: target)
                    installed.insert(module)
                } catch {
                    message[module] = error.localizedDescription
                }
            }
        }
    }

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
    case overview = "概览", extensions = "扩展管理", about = "关于"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .overview: "house"
        case .extensions: "square.grid.2x2"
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
                HStack(spacing: 8) {
                    OrbitMark(size: 32)
                    Text(appName).font(.custom("Avenir Next Demi Bold", size: 17)).lineLimit(1).minimumScaleFactor(0.85)
                }
                .padding(.leading, 16)
                .padding(.top, 44)
                List(WindowPage.allCases, selection: $selection) { page in
                    Label(page.rawValue, systemImage: page.symbol).padding(.vertical, 4).tag(page)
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
                let page = selection ?? .overview
                HStack(spacing: 16) {
                    Text(page.rawValue).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    switch page {
                    case .overview:
                        Button("管理扩展", systemImage: "square.grid.2x2") { selection = .extensions }
                    case .extensions:
                        ModuleSearch(query: $query).frame(maxWidth: 260)
                    case .about:
                        Link("查看最新版本", destination: URL(string: "https://github.com/UpKiry/SpaceOrbit/releases/latest")!)
                            .buttonStyle(.bordered)
                    }
                }
                .frame(minHeight: 32)
                .padding(.horizontal, 20).padding(.top, 28)
                Group {
                    switch page {
                    case .overview: OverviewPage(active: store.active)
                    case .extensions: ExtensionsView(store: store, query: query)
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

private struct ModuleLabel: View {
    let module: Module

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: module.symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.purple)
                .frame(width: 32, height: 32)
                .background(.purple.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(module.rawValue).font(.headline)
                Text(module.formats.joined(separator: " · ").uppercased())
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct OverviewPage: View {
    let active: [Module]

    var body: some View {
        Form {
            HStack(spacing: 20) {
                metric("已启用模块", count: active.count)
                Divider().frame(height: 32)
                metric("支持的后缀", count: Set(active.flatMap(\.formats)).count)
            }
            .padding(8)
            Section("已启用") {
                ForEach(active) { module in
                    HStack {
                        ModuleLabel(module: module)
                        Spacer()
                        if module.bundled { Text("内置").foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    private func metric(_ title: String, count: Int) -> some View {
        HStack(spacing: 10) {
            Text(count.formatted()).font(.title.bold()).monospacedDigit()
            Text(title).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct ModuleSearch: View {
    @Binding var query: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Button("搜索", systemImage: "magnifyingglass") { focused = true }
                .keyboardShortcut("f", modifiers: .command)
                .help("搜索模块或格式")
            TextField("搜索模块或格式", text: $query)
                .textFieldStyle(.plain)
                .focused($focused)
                .onExitCommand {
                    if query.isEmpty { focused = false } else { query = "" }
                }
            if !query.isEmpty {
                Button("清除搜索", systemImage: "xmark.circle.fill") {
                    query = ""
                    focused = true
                }
                .help("清除搜索")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .padding(.horizontal, 10).frame(height: 30)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(focused ? Color.accentColor : .secondary.opacity(0.3), lineWidth: focused ? 2 : 1)
                .allowsHitTesting(false)
        }
    }
}

private struct ExtensionsView: View {
    let store: ModuleStore
    let query: String
    @State private var removal: Module?
    @State private var settingsModule: Module?

    private var matches: [Module] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return Module.allCases.filter { item in
            term.isEmpty || ([item.rawValue] + item.formats).contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }
    var body: some View {
        Group {
            if matches.isEmpty {
                ContentUnavailableView("未找到匹配的扩展", systemImage: "magnifyingglass")
            } else {
                Form {
                    let available = matches.filter { !$0.bundled && !store.installed.contains($0) }
                    modules("已安装", matches.filter { $0.bundled || store.installed.contains($0) })
                    modules("可下载", available.filter { ModulePackage.current($0) != nil })
                    modules("计划支持", available.filter { ModulePackage.current($0) == nil })
                }
            }
        }
        .alert("卸载 \(removal?.rawValue ?? "") 扩展？", isPresented: Binding(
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                ModuleLabel(module: module)
                Spacer(minLength: 4)
                controls
            }
            if let error = store.message[module] {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red).padding(.leading, 44)
            }
        }
    }

    @ViewBuilder private var controls: some View {
        if module.bundled {
            Text("内置").foregroundStyle(.secondary)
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
                        .help("glTF 设置")
                }
                Toggle("启用 \(module.rawValue)", isOn: Binding(
                    get: { store.enabled.contains(module) },
                    set: { store.setEnabled($0, for: module) }
                )).labelsHidden().toggleStyle(.switch)
                Button("卸载 \(module.rawValue)", systemImage: "trash", role: .destructive, action: uninstall)
                    .help("卸载 \(module.rawValue)")
                    .disabled(store.busy != nil)
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .imageScale(.large)
        } else if let package = ModulePackage.current(module) {
            HStack {
                Text(ByteCountFormatter.string(fromByteCount: Int64(package.size), countStyle: .file))
                    .foregroundStyle(.secondary).monospacedDigit()
                Button("下载") { store.change(package, module, remove: false) }
                    .accessibilityLabel("下载 \(module.rawValue)")
                    .disabled(store.busy != nil)
            }
        } else {
            Text("未发布").foregroundStyle(.secondary)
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
            HStack {
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 360)
    }
}

private struct AboutPage: View {
    var body: some View {
        Form {
            HStack(spacing: 14) {
                OrbitMark(size: 72)
                VStack(alignment: .leading, spacing: 4) {
                    Text(appName).font(.title)
                    Text(AppVersion.description)
                    Text("macOS 14 及以上 · Apple Silicon").foregroundStyle(.secondary)
                }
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
