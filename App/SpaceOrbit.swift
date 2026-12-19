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
            if matches.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ForEach([true, false], id: \.self) { installed in
                    let items = matches.filter { $0.bundled == installed }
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
}
