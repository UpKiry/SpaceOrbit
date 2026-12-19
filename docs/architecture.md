# 当前架构

[项目首页](../README.md) · [构建与验证](development.md) · [分发提案](distribution.md)

SpaceOrbit 0.1.0 将系统入口与模型处理分开。一个应用包携带两个原生扩展，二者共享源码，各自在自己的进程中创建场景。主程序退出后，扩展仍可独立处理系统请求。

## 从哪里改

| 组件 | 职责 | 主要文件 |
| --- | --- | --- |
| SpaceOrbit | SwiftUI 模块目录、后缀搜索、使用说明 | [SpaceOrbit.swift](../App/SpaceOrbit.swift) |
| Core | 格式与模块映射、内置状态，不依赖渲染器 | [Catalog.swift](../Core/Catalog.swift) |
| SpatialPreview | 交互预览、请求取消、相机控制 | [PreviewViewController.swift](../Preview/PreviewViewController.swift) |
| SpatialThumbnail | 按 Finder 请求生成单张缩略图 | [ThumbnailProvider.swift](../Thumbnail/ThumbnailProvider.swift) |
| Spatial | 路由到 Mesh 或 CAD、导入几何、构建 SceneKit 场景 | [Spatial.swift](../Spatial/Spatial.swift) |
| Triangles | STL、OFF 和 OBJ、PLY 的备用几何解析 | [Mesh.swift](../Spatial/Mesh.swift) |

## 一次 STL 预览

1. Finder 按文件的 UTType 选择快速查看提供者。系统读取[预览声明](../Config/SpatialPreview.plist)与[缩略图声明](../Config/SpatialThumbnail.plist)。Swift 目录中的后缀只在扩展收到请求后用于路由。
2. 预览控制器取消上一项任务，清空旧场景，在后台创建 `SpatialScene`。加载完成后核对请求 ID 和取消状态，避免快速切换时旧结果覆盖新文件。
3. `Module.resolve` 按小写后缀查表。内置模块按类型选择解析器，STL 使用 `MeshDecoder`。
4. 解析器检查文件类型和大小。二进制 STL 按面数与字节长度匹配，其他 STL 走文本解析。三角面按顶点顺序输出，使用隐式索引。退化面被跳过，空网格返回错误。
5. 场景按包围球居中并缩放，STL 绕 X 轴旋转以适配 Z 轴向上的模型。预览控制器绑定相机和场景。关闭或切换文件无需写入原模型。

OBJ 和 PLY 优先走 Model I/O。当系统声明可导入但未得到网格时，尝试直接读取文本几何。系统声明不支持、文件损坏及超出资源上限有各自的错误路径。Model I/O 的顶点检查发生在导入之后，无法保证导入阶段的峰值内存。详见[格式限制](../README.md)。

## STEP 请求

两个入口均声明 `org.iso.step` 和 `com.bambulab.step`。[CADDecoder](../Spatial/CAD.swift) 仅从各自扩展包 Frameworks 加载签名的 [STEP 桥接库](../CAD/Step.cpp)，按内存流读取文件。Open CASCADE 在进程内串行转换根形状、三角化并应用各面的位置与朝向。通过同步回调分批交给 `Triangles` 计算面法线，复用 Mesh 的场景构建路径。缺失依赖时 CAD 返回不支持，Mesh 无需加载该库。

输入限制 64 MiB，输出限制 100 万个有效三角面。可在读取、转换、三角化各阶段之间及输出批次间取消。单次原生调用期间无法及时中断，输出限制也无法约束内核峰值内存。复杂装配可能只显示部分几何。

## 渲染取舍

| 项目 | 空格预览 | Finder 缩略图 |
| --- | --- | --- |
| 渲染器 | SCNView | SCNRenderer 单次快照 |
| 更新 | 屏幕原生节奏，静止时按需重绘 | 方形，单边最多 1024 像素 |
| 抗锯齿 | 2× MSAA | 2× MSAA |
| 屏幕空间环境遮蔽 | 开启，保留细节阴影 | 关闭 |

`preferredFramesPerSecond = 0` 让 SceneKit 跟随显示节奏。初版默认已有此行为。减少单帧工作量来自抗锯齿、缩略图阴影和索引处理的变化。保留导入的材质，缺失时使用暖白哑光。视觉方向见[预览概念图](concepts/preview.png)和[设置概念图](concepts/settings.png)，以系统实际背景与原生控件为准。

## 增加格式的检查顺序

1. 确定具体 UTType、后缀和潜在冲突。优先复用已声明类型。OFF 的导入声明见[宿主配置](../Config/SpaceOrbit.plist)。
2. 先让解析器处理正常、损坏和超限输入，再更新目录与路由。新增非 Mesh 模块时，同时修改解析器选择逻辑，仅改 `bundled` 会返回不支持。
3. 逐项核对预览和缩略图 plist。当前两份清单手工维护，未从 Swift 目录生成。只声明已支持的类型，避免抢占已有系统预览。
4. 同步 [Xcode 目标](../SpaceOrbit.xcodeproj/project.pbxproj)、[本地构建脚本](../Scripts/build-local.sh)和[独立检查](../Tests/check.sh)的源码范围。脚本按目录通配，工程显式列出源文件。
5. 按[开发指南](development.md)分别验收预览和缩略图，更新 README 支持范围。未来按需下载的模块另见[分发提案](distribution.md)。
