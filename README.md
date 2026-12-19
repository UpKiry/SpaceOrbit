# SpaceOrbit

在 Finder 里选中三维模型，按空格查看，拖动旋转、捏合缩放，再按空格关闭。SpaceOrbit 使用 macOS 原生快速查看窗口，文件在本机解析，不修改原文件。主程序提供模块搜索与启用说明，预览无需主程序常驻。

**0.1.0 · macOS 14+ · 本地开发版**
当前提供 CAD 与 Mesh 预览与 Finder 缩略图。已在 Apple Silicon 上验证 STL 快速查看。尚未公证或公开发布。

## 可预览的文件

| 格式 | 当前支持与限制 |
| --- | --- |
| STEP、STP | 本地三角化实体与曲面，按 Z 轴向上摆放。统一材质，不展示装配树、标注或外部引用 |
| STL | 二进制与文本，按 Z 轴向上摆放 |
| OBJ | 优先通过 Model I/O 导入，外部材质和纹理受文件访问权限限制 |
| PLY | 优先通过 Model I/O 导入，备用解析只覆盖部分 ASCII 网格 |
| OFF | 文本顶点与面，扇形拆分可能无法正确表示凹多边形 |

单文件上限为 64 MiB。内置文本和二进制解析器最多输出 100 万个三角面。Model I/O 路径在导入后检查 300 万顶点上限。主程序中标注「未发布」的模块暂不可下载，IGES、BREP 尚未接管。

## 从源码开始

构建需要完整 Xcode、Python 3.9+ 和 Homebrew Open CASCADE 7.9。先运行 `brew install opencascade`，再在仓库根目录运行独立检查。CAD 的最低系统版本取决于构建时使用的动态库。本机 Apple Silicon 构建的 CAD 需要 macOS 27，尚未验证较早系统。

```sh
sh Tests/check.sh
```

需要在 Finder 里试用时，先退出旧版 SpaceOrbit。准备有效的 Apple Development 签名身份，并确保能够联网检查证书。

```sh
bash Scripts/build-local.sh
```

脚本会签名、打开 `.build/Development/SpaceOrbit.app` 并核对两个扩展的登记路径。**只使用这个开发副本**，无需拖到「应用程序」。在 Finder 里选[STEP 样本](Tests/Box.step) 或本地 STL 按空格。如果仍显示系统默认预览，参阅[快速查看排障](docs/development.md)。

## 项目文档

| 需要做什么 | 入口 |
| --- | --- |
| 构建、检查签名、定位注册问题、验收变更 | [开发与验证](docs/development.md) |
| 了解请求路径、渲染策略或新增格式 | [当前架构](docs/architecture.md) |
| 研究可下载解析器、兼容性和回滚 | [模块分发设计提案](docs/distribution.md) |
| 在多个 Agent 之间分工或继续未完工作 | [AGENTS.md](AGENTS.md) |
| 检查工程目标与文件归属 | [Xcode 工程](SpaceOrbit.xcodeproj) |
