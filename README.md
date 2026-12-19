# SpaceOrbit

> 开发环境只运行项目内的 `.build/Development/SpaceOrbit.app`。详见 [交接记录](HANDOFF.md)。

macOS 14 及以上的 Finder 三维快速查看工具。0.1.0 提供一个 SwiftUI 管理窗口、一个 Quick Look 预览扩展和一个缩略图扩展。主程序可按名称与后缀检索模块。当前仅内置 Mesh，无后台服务和在线模块下载。

## 使用

系统启用扩展后，在 Finder 中选中模型，按空格预览，拖动旋转、缩放，再按空格关闭。缩略图由 Finder 请求。实际路由由系统决定，其他同格式预览工具可能影响结果。

| 格式 | 支持范围 |
|---|---|
| STL | 二进制、文本，按 Z 轴向上放置 |
| OBJ、PLY | 优先使用 Model I/O。无法取得网格时尝试文本几何，关联纹理受文件访问权限限制 |
| OFF | 文本顶点和多边形面，按扇形拆分，凹多边形可能显示不准确 |

单文件上限 64 MiB。自有解析路径最多输出 100 万个三角面。Model I/O 路径在导入后限制为 300 万顶点。暂未覆盖点云、材质完整性和超大模型。未发布的 CAD 等模块只在目录显示，不声明对应文件类型。

## 开发

- 打开 [Xcode 工程](SpaceOrbit.xcodeproj)。App 仅引用 Core，两个原生扩展复用 Core 和 Spatial。
- 运行 `sh Tests/check.sh` 独立检查格式解析与模块路由，不运行扩展。
- 退出运行中的 SpaceOrbit，执行 `bash Scripts/build-local.sh`。需要 Xcode、有效的 Apple Development 身份和网络证书检查。成功后执行 `open .build/Development/SpaceOrbit.app`。
- Xcode Debug 和 Release 共用上述输出目录，避免并发构建。无需复制到 /Applications。
- 当前交付为 Apple Silicon 开发签名包，未公证。尚未在 Finder 实测启用、预览、缩略图和操作手势。遇到系统安全警告请停止，不要绕过保护。

详见 [分层设计](docs/distribution.md) 和 [交接记录](HANDOFF.md)。
