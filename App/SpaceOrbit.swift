import SwiftUI

private struct OptionalModule: Identifiable {
    let module: Module
    let package: ModulePackage
    var id: String { module.rawValue }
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
    @State private var busy: Module?
    @State private var message: [Module: String] = [:]
    @State private var query = ""
    private var matches: [Module] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return Module.allCases.filter { item in
            term.isEmpty || ([item.rawValue] + item.formats).contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }
    private var optionalModules: [OptionalModule] {
        Module.allCases.compactMap { module in
            guard let package = ModulePackage.current(module) else { return nil }
            return OptionalModule(module: module, package: package)
        }
    }
    private var visibleOptionalModules: [OptionalModule] {
        optionalModules.filter { matches.contains($0.module) }
    }

    private func label(for module: Module) -> String {
        if module.formats.count == 1, module.formats[0].caseInsensitiveCompare(module.rawValue) == .orderedSame {
            return module.rawValue
        }
        return module.rawValue + " · " + module.formats.map { $0.uppercased() }.joined(separator: " / ")
    }

    var body: some View {
        Form {
            Section {
                Label("三维预览", systemImage: "cube.transparent")
                    .font(.headline)
                Text("在 Finder 中选中模型，按空格键预览。拖动旋转，捏合缩放，双击恢复视角。")
                DisclosureGroup("如何启用预览和缩略图？") {
                    Text("在系统设置中搜索“快速查看”，检查 SpaceOrbit 的预览和缩略图扩展是否已启用。")
                        .foregroundStyle(.secondary)
                }
            }
            if !visibleOptionalModules.isEmpty {
                Section("按需安装") {
                    ForEach(visibleOptionalModules) { item in
                        let isInstalled = installed.contains(item.module)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(label(for: item.module))
                                    Text(isInstalled ? "已安装" : ByteCountFormatter.string(fromByteCount: Int64(item.package.size), countStyle: .file))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(isInstalled ? "卸载" : "下载安装") {
                                    busy = item.module
                                    message[item.module] = ""
                                    let remove = isInstalled
                                    Task {
                                        defer { busy = nil }
                                        do {
                                            try await Self.update(item.package, for: item.module, remove: remove)
                                            if remove { installed.remove(item.module) } else { installed.insert(item.module) }
                                        } catch { message[item.module] = error.localizedDescription }
                                    }
                                }.disabled(busy != nil)
                            }
                            if busy == item.module { ProgressView() }
                            if let text = message[item.module], !text.isEmpty {
                                Text(text).foregroundStyle(.red)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            if matches.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ForEach([true, false], id: \.self) { isInstalled in
                    let items = matches.filter { $0.bundled == isInstalled && ModulePackage.current($0) == nil }
                    if !items.isEmpty {
                        Section(isInstalled ? "已安装" : "计划支持") {
                            ForEach(items) { item in
                                HStack(spacing: 12) {
                                    Image(systemName: isInstalled ? "cube.fill" : "cube")
                                        .foregroundStyle(isInstalled ? Color.accentColor : .secondary)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.rawValue).fontWeight(.medium)
                                        Text(item.formats.joined(separator: " · ").uppercased())
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(isInstalled ? "内置" : "未发布").foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .searchable(text: $query, prompt: "搜索模块或文件后缀")
        .onAppear {
            installed = Set(optionalModules.compactMap { item in
                guard let directory = item.package.directory(for: item.module),
                      FileManager.default.fileExists(atPath: directory.path) else { return nil }
                return item.module
            })
        }
    }

    nonisolated private static func update(_ package: ModulePackage, for module: Module, remove: Bool) async throws {
        guard let target = package.directory(for: module) else { throw ModulePackage.Failure.group }
        if remove {
            try FileManager.default.removeItem(at: target)
            return
        }
        guard let url = URL(string: package.url) else { throw ModulePackage.Failure.network }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (file, response) = try await session.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == package.size
        else { throw ModulePackage.Failure.network }
        let metadata = try file.resourceValues(forKeys: [.quarantinePropertiesKey])
        try package.install(Data(contentsOf: file), at: target, quarantine: metadata.quarantineProperties)
    }
}
