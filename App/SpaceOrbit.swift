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
            ExtensionsView()
                .frame(minWidth: 540, minHeight: 480)
        }
        .defaultSize(width: 620, height: 610)
        .windowResizability(.contentMinSize)
    }
}

struct ExtensionsView: View {
    @State private var installed: Set<Module> = []
    @State private var percent = 0
    @State private var operation = UUID()
    @State private var busy: Module?
    @State private var message: [Module: String] = [:]
    @State private var query = ""
    private var matches: [Module] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return Module.allCases.filter { item in
            term.isEmpty || ([item.rawValue] + item.formats).contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }
    @State private var showGeneral = false

    var body: some View {
        VStack(spacing: 12) {
            Picker("设置", selection: $showGeneral) {
                Text("扩展").tag(false)
                Text("通用").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 176)
            .padding(.top, 12)

            if showGeneral {
                Form {
                    Section("Finder 快速查看") {
                        Label("选中模型后按空格键打开或关闭预览。", systemImage: "space")
                        Text("拖动旋转，捏合缩放，双击恢复视角。")
                        Text("在系统设置中搜索“快速查看”，检查 SpaceOrbit 的预览和缩略图扩展是否已启用。")
                    }
                    Section("文件与模块") {
                        Text("模型仅在本机读取，预览不会修改原文件。")
                        Text("预览和缩略图共用已安装的模块。卸载模块后可在“扩展”中重新下载。")
                    }
                }
                .formStyle(.grouped)
            } else {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索名称或文件格式", text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清除搜索")
                    }
                }
                .padding(7)
                .background(.background, in: RoundedRectangle(cornerRadius: 7))
                .padding(.horizontal, 20)
                if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    Form {
                        let available = matches.filter { !$0.bundled && !installed.contains($0) }
                        modules("已安装", matches.filter { $0.bundled || installed.contains($0) })
                        modules("可下载", available.filter { ModulePackage.current($0) != nil })
                        modules("计划支持", available.filter { ModulePackage.current($0) == nil })
                    }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                }
            }
        }
        .background(.regularMaterial)
        .onAppear {
            installed = Set(Module.allCases.filter { module in
                guard let directory = ModulePackage.current(module)?.directory(for: module) else { return false }
                return FileManager.default.fileExists(atPath: directory.path)
            })
        }
    }

    @ViewBuilder
    private func modules(_ title: String, _ items: [Module]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { module in
                    VStack(alignment: .leading) {
                        HStack(spacing: 12) {
                            Image(systemName: module.symbol)
                                .font(.title2).foregroundStyle(Color.accentColor).frame(width: 32)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(module.rawValue).fontWeight(.semibold)
                                Text(module.formats.joined(separator: " · ").uppercased())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if module.bundled {
                                Text("内置").foregroundStyle(.secondary)
                            } else if let package = ModulePackage.current(module) {
                                let remove = installed.contains(module)
                                if busy == module {
                                    if remove {
                                        Text("正在卸载")
                                    } else if percent == 100 {
                                        Text("正在校验并安装")
                                    } else {
                                        Text("\(percent)%").monospacedDigit()
                                    }
                                } else {
                                    if !remove {
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(package.size), countStyle: .file))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Button(remove ? "卸载" : "下载") {
                                        change(package, module, remove: remove)
                                    }.disabled(busy != nil)
                                }
                            } else {
                                Text("未发布").foregroundStyle(.secondary)
                            }
                        }
                        if busy == module && !installed.contains(module) {
                            ProgressView(value: Double(percent), total: 100)
                                .progressViewStyle(.linear)
                                .accessibilityLabel("下载 \(module.rawValue)")
                                .padding(.leading, 44)
                        }
                        if let error = message[module] {
                            Text(error).foregroundStyle(.red)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func change(_ package: ModulePackage, _ module: Module, remove: Bool) {
        let id = UUID()
        operation = id
        percent = 0
        busy = module
        message[module] = nil
        Task {
            defer { busy = nil }
            do {
                try await Self.update(package, for: module, remove: remove) { bytes in
                    let value = Int(min(bytes, Int64(package.size)) * 100 / Int64(max(1, package.size)))
                    Task { @MainActor in
                        guard operation == id, busy == module, value > percent else { return }
                        percent = value
                    }
                }
                if remove { installed.remove(module) } else { installed.insert(module) }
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
