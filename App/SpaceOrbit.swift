import SwiftUI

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
    @State private var installedCAD = false
    @State private var busy = false
    @State private var message = ""
    @State private var query = ""
    private var matches: [Module] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return Module.allCases.filter { item in
            term.isEmpty || ([item.rawValue] + item.formats).contains { $0.localizedCaseInsensitiveContains(term) }
        }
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
            if matches.contains(.cad), let package = CADPackage.current {
                Section("按需安装") {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("CAD · STEP / STP / IGES / IGS / BREP")
                            Text(installedCAD ? "已安装" : ByteCountFormatter.string(fromByteCount: Int64(package.size), countStyle: .file))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(installedCAD ? "卸载" : "下载安装") {
                            busy = true
                            message = ""
                            let remove = installedCAD
                            Task {
                                defer { busy = false }
                                do {
                                    try await Self.update(package, remove: remove)
                                    installedCAD = !remove
                                } catch { message = error.localizedDescription }
                            }
                        }.disabled(busy)
                    }
                    if busy { ProgressView() }
                    if !message.isEmpty { Text(message).foregroundStyle(.red) }
                }
                .onAppear {
                    installedCAD = package.directory.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                }
            }
            if matches.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ForEach([true, false], id: \.self) { installed in
                    let items = matches.filter { $0.bundled == installed && ($0 != .cad || CADPackage.current == nil) }
                    if !items.isEmpty {
                        Section(installed ? "已安装" : "计划支持") {
                            ForEach(items) { item in
                                HStack(spacing: 12) {
                                    Image(systemName: installed ? "cube.fill" : "cube")
                                        .foregroundStyle(installed ? Color.accentColor : .secondary)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.rawValue).fontWeight(.medium)
                                        Text(item.formats.joined(separator: " · ").uppercased())
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(installed ? "内置" : "未发布").foregroundStyle(.secondary)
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
    }

    nonisolated private static func update(_ package: CADPackage, remove: Bool) async throws {
        guard let target = package.directory else { throw CADPackage.Failure.group }
        if remove {
            try FileManager.default.removeItem(at: target)
            return
        }
        guard let url = URL(string: package.url) else { throw CADPackage.Failure.network }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (file, response) = try await session.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == package.size
        else { throw CADPackage.Failure.network }
        let metadata = try file.resourceValues(forKeys: [.quarantinePropertiesKey])
        try package.install(Data(contentsOf: file), at: target, quarantine: metadata.quarantineProperties)
    }
}
