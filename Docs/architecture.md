# 当前架构

[项目首页](../README.md) · [构建与验证](development.md) · [发布流程](distribution.md)

SpaceOrbit 将系统入口与模型处理分开。一个应用包携带两个原生扩展，二者共享源码，各自在自己的进程中创建场景。主程序退出后，扩展仍可独立处理系统请求。

主窗口使用纯 SwiftUI 固定双栏，原生侧栏列表和分组表单共享窗口级模块状态，品牌图形由 Brand.xcassets 引用设计源文件，预览由 AppKit 承载 SceneKit。主程序和两个扩展通过应用组目录共享可选模块停用标记与 glTF 暂停偏好，标记独立于带版本和哈希的模块目录。每次创建 SpatialScene 前检查停用状态，缩略图请求独立返回错误。模块开关不更改系统扩展登记。开发版与发布版分别使用独立的主程序、扩展标识和应用组。配置脚本根据目标标识将同一个组名写入签名权限和 Info.plist 的 `OrbitModuleGroup`，三个目标据此访问本版本的共享目录。

## 从哪里改

`Sources/App/` 是主程序，包含概览、扩展管理和关于，`Sources/QuickLook/` 下分别放预览和缩略图入口。`Sources/Shared/` 放共享的格式目录和场景代码。`Modules/` 放独立构建的 CAD、3MF、glTF、Scene、Point Cloud 与 G-code 源码，Sculta 引擎由脚本准备和打包。`Tests/` 的结构和检查入口见[测试与验收](../Tests/README.md)。

| 组件 | 职责 | 主要文件 |
| --- | --- | --- |
| SpaceOrbit | SwiftUI 模块目录、后缀搜索、使用说明 | [SpaceOrbit.swift](../Sources/App/SpaceOrbit.swift) |
| Core | 格式与模块映射、内置状态，不依赖渲染器 | [Catalog.swift](../Sources/Shared/Core/Catalog.swift) |
| SpatialPreview | 交互预览、请求取消、相机控制 | [PreviewViewController.swift](../Sources/QuickLook/Preview/PreviewViewController.swift) |
| SpatialThumbnail | 按 Finder 请求生成单张缩略图 | [ThumbnailProvider.swift](../Sources/QuickLook/Thumbnail/ThumbnailProvider.swift) |
| Spatial | 路由到 Mesh、CAD 或 3MF、导入几何、构建 SceneKit 场景 | [Spatial.swift](../Sources/Shared/Spatial/Spatial.swift) |
| Triangles | STL、OFF 和 OBJ、PLY 的备用几何解析 | [Mesh.swift](../Sources/Shared/Spatial/Mesh.swift) |
| ThreeMF | 3MF ZIP/OPC 容器、组件与变换、颜色和切片工程 | [ThreeMF.swift](../Sources/Shared/Spatial/ThreeMF.swift) |
| glTF | 可选 glTF 模块：读取 `.gltf` 与 `.glb`，构建层级、材质、蒙皮、形变、灯光与动画 | [Reader.swift](../Modules/GLTF/Reader.swift)、[Scene.swift](../Modules/GLTF/Scene.swift)、[Bridge.swift](../Modules/GLTF/Bridge.swift) |
| Scene | 可选 FBX、DAE、3DS 场景导入 | [Scene](scene.md)、[源码](../Modules/Scene) |
| Point Cloud | 可选 LAS、LAZ、PCD 点云解析和密度切换 | [Point Cloud](pointcloud.md)、[源码](../Modules/PointCloud) |
| G-code | 可选打印路径解析、分层与估算 | [G-code](gcode.md)、[源码](../Modules/GCode) |

## 一次 STL 预览

1. Finder 按文件的 UTType 选择快速查看提供者。系统读取[预览声明](../Config/SpatialPreview.plist)与[缩略图声明](../Config/SpatialThumbnail.plist)。Swift 目录中的后缀只在扩展收到请求后用于路由。
2. 预览控制器取消上一项任务，清空旧场景，先交付带进度条的视图，再在后台创建 `SpatialScene`。阶段条按实际处理步骤推进，不预测剩余时间。加载完成后核对请求 ID 和取消状态，避免快速切换时旧结果覆盖新文件。
3. `Module.resolve` 按小写后缀查表。内置模块按类型选择解析器，STL 使用 `MeshDecoder`。
4. 解析器检查文件类型和大小。二进制 STL 按面数与字节长度匹配，其他 STL 走文本解析。三角面按顶点顺序输出，使用隐式索引。退化面被跳过，空网格返回错误。
5. 场景按包围球居中并缩放，STL 绕 X 轴旋转以适配 Z 轴向上的模型。仅预览在变换前提取包围盒、三角面数和文件字节数。预览控制器复制几何并使用线框材质。叠加线以线性 RGB 相对亮度 0.18 为界，暗面用白线，亮面用黑线。纯色材质直接计算，顶点色与贴图由片段着色器采样。锐边模式在后台按顶点位置合并相邻三角面，保留边界、非流形边和法线夹角超过 30° 的边，切换模式时取消旧任务。预览扩展用自己的 UserDefaults 保存网格模式与三个线条模式共用的线宽。加载网格时先恢复线宽再应用模式。点云、G-code 和缩略图不读写这两项偏好。默认使用单像素线条，加粗时复用几何缓冲区，沿屏幕四个方向偏移绘制，拖动只更新着色器参数。视角立方体使用相机的逆旋转投影，将内层立方体的投影向外扩展固定半径形成圆角轮廓。绘制与命中共用轮廓裁切，相邻面上的棱和角共享方向。窗口分发前的本地事件监听仅处理命中立方体的左键按下，保留原事件供拖动和释放使用。视图按事件时间戳去重，未经过监听时由 mouseDown 启动。按下时提交首个非零旋转，仅在转场期间开启连续渲染，由 CADisplayLink 驱动四元数球面插值，保持观察中心和相机距离，逐渐减速到位。拖动超过 3 点时中断转场，松手不再启动动画。开启减少动态效果时直接到位。带手势阶段或惯性阶段的滚动事件交给 SceneKit，其余滚轮事件调整相机距离。关闭或切换文件无需写入原模型。

OBJ 和 PLY 优先走 Model I/O。当系统声明可导入但未得到网格时，尝试直接读取文本几何。系统声明不支持、文件损坏及超出资源上限有各自的错误路径。Model I/O 的顶点检查发生在导入之后，无法保证导入阶段的峰值内存。详见[格式限制](formats.md#mesh)。

## 可选模块：3MF

[ThreeMFDecoder](../Sources/Shared/Spatial/ThreeMF.swift) 是可选的 3MF 加载器；解析器和 [C 桥接](../Modules/ThreeMF/Bridge.swift) 位于 [Modules/ThreeMF/](../Modules/ThreeMF)，由 [build-threemf.py](../Scripts/build-threemf.py) 编译为独立 `libOrbitThreeMF.dylib`，不进入扩展可执行文件。构建时设置 `THREEMF_CATALOG` 才在签名前给预览和缩略图加入 `org.3mf.3mf` 和 `com.bambulab.3mf`，宿主只导入 `org.3mf.3mf`；默认 plist 与 Xcode 构建只声明 Mesh。`orbit_threemf_v1` 按 4096 个三角面一批回传位置和 sRGB RGBA 字节（A=0 表示未着色）；加载器复用 `Triangles` 与 Mesh 的场景构建路径，模块异常状态映射到现有 `MeshError`。加载器先核验共享模块目录的文件集合与摘要，再 `dlopen` 并缓存入口；已映射的代码随进程结束释放。

解析器自读 ZIP/OPC 容器：限制中央目录、条目数、单条解压（128 MiB）与总解压（256 MiB）预算，拒绝路径穿越和重复名称，用 `_rels/.rels` 定位根模型。

解析 Core 的网格、单位缩放、组件和构建项变换（4x3 行向量矩阵，负行列式时翻转绕序），以及 `basematerials` 与 Materials 扩展的 colorgroup。Production 扩展的 `p:path` 可引用其他 `.model` 部件，只有根模型的 component 可以带 path；未知必需扩展会被拒绝。切片工程另外读取 Bambu Studio、OrcaSlicer 的 `paint_color`、PrusaSlicer 的 `slic3rpe:mmu_segmentation`，按 `filament_colour` 映射耗材颜色，并使用 `model_settings.config`、`Slic3r_PE_model.config` 的 extruder 作为默认色。多个打印盘按构建项变换平铺在同一场景。

分割绘制的三角面不做几何细分，采用叶子中多数耗材状态；渐变属性取 p1；纹理、梁结构、切片等扩展忽略。修改器、负体积与 `printable=0` 的构建项仍按几何显示。3MF 与 STL 同样 Z 轴向上，`SpatialScene` 会绕 X 轴旋转 −90°。

3MF 的构建项和组件平移量使用所在模型的单位。引用其他部件时，先按子模型与父模型的单位比换算几何，再应用父模型中的变换。根模型统一换算为毫米。同一模型内嵌套不会重复缩放。继承的颜色属性保留定义它的色板，切片耗材列表中的空位也保留编号。

## 可选模块的清单与加载

默认 plist 只声明 Mesh。设置 `CAD_CATALOG` 或 `THREEMF_CATALOG` 后，[配置脚本](../Scripts/configure-modules.py) 在签名前按清单中的库名识别模块，为两个入口加入对应类型，为三个目标配置同一 Team 前缀的 App Group，仅给主程序添加网络客户端权限，并把清单写入 Info.plist 的 `OrbitModules`（键为 `Module.rawValue`：`CAD`、`3MF`）。用户卸载模块后类型声明仍存在，预览显示安装提示，缩略图返回错误。系统可能保留旧图。

[package-cad.py](../Scripts/package-cad.py) 与 [package-threemf.py](../Scripts/package-threemf.py) 分别生成按文件压缩的二进制包与清单：`CAD.orbit` / `CAD.plist`、`3MF.orbit` / `3MF.plist`。应用签名覆盖下载地址、包摘要、逐文件大小与摘要。仅主程序响应安装按钮，下载并由 [ModulePackage](../Sources/Shared/Core/ModulePackage.swift) 先核验包，再按清单在共享容器的临时目录解压，保留下载的隔离信息，复核文件后同卷移动至按摘要命名的目录（`CAD-v2-<sha>`、`3MF-v1-<sha>`）。卸载只删除本版本目录。模块更新需要重新构建包含新清单的应用，旧版目录暂不自动清理。

[CADDecoder](../Sources/Shared/Spatial/CAD.swift) 在每次请求检查模块目录，首次加载前核对库集合和摘要，随后调用同团队签名的 [CAD 桥接库](../Modules/CAD/CAD.cpp)。进程内缓存入口，已映射的代码随进程结束释放。STEP 和文本 BREP 按内存流读取。OCCT 7.9 的 IGES 路径使用受限临时副本，请求结束时删除。Open CASCADE 串行转换模型、三角化并应用各面的位置与朝向。同步回调分批交给 `Triangles` 计算面法线，复用 Mesh 的场景构建路径。
开发时 [build-occt.sh](../Scripts/build-occt.sh) 从固定校验和的 OCCT 7.9.3 源码按 macOS 14.0 自建精简库，关闭 OpenGL 可视化与 Draw 模块，不启用 TBB 和 FreeType；[build-cad.py](../Scripts/build-cad.py) 从 `.build/occt/install` 取库，并在签名前拒绝任何最低系统版本高于 14.0 的动态库。

STEP 颜色经 XCAF（`STEPCAFControl_Reader` 与 `XCAFDoc_ColorTool`）按标签层级读取：面级色覆盖实体/壳体色，实例色覆盖零件原型色。桥接 ABI 为 `orbit_cad_v2`，每次回调回传逐三角的 sRGB RGBA 字节（A=0 表示未着色）；目录的 `abi` 为 2。IGES 与 BREP 仍无颜色。

有颜色的几何由 `Triangles` 存 sRGB 顶点色；`Triangles.node()` 在 `hasColors` 时把颜色转线性并添加 `.color` 语义源，材质 diffuse 调白。无颜色模型仍沿用原来的单一哑光材质，不分配顶点色数组，也不创建颜色源。首个着色面出现时，为之前的面补齐暖白色。3MF 桥接层对全无色网格发送 A=0，接收方忽略 RGB。两种来源（3MF 与 CAD）共用这条路径。

输入限制 64 MiB，输出限制 100 万个有效三角面。可在读取、转换、三角化各阶段之间及输出批次间取消。单次原生调用期间无法及时中断，输出限制也无法约束内核峰值内存。复杂装配可能只显示部分几何。

## 可选模块：glTF

`Module.resolve` 把 `gltf` 与 `glb` 后缀映射到 `Module.gltf`，`SpatialScene` 选择 [GLTFDecoder](../Sources/Shared/Spatial/GLTF.swift)。加载器校验后缀与文件大小（常规文件、不超过 64 MiB），把整个文件读入内存，再把字节与模型完整路径交给模块入口 `orbit_gltf_v2`，由宿主接管返回的 `SCNNode`。状态码 2、3、5 分别映射到取消、`MeshError.oversized` 和 `MeshError.unsupportedExtension`（「此模型使用了当前不支持的扩展。」）。

模块 ABI 为 1，库名 `libOrbitGLTF.dylib`，加载方式与 CAD、3MF 相同：先核验共享模块目录的文件集合与摘要，再 `dlopen` 并缓存入口，已映射的代码随进程结束释放。[build-gltf.py](../Scripts/build-gltf.py) 把 [Modules/GLTF/](../Modules/GLTF) 下的源码与 [Mesh.swift](../Sources/Shared/Spatial/Mesh.swift) 编译为独立动态库并限制最低系统版本为 macOS 14.0；[package-gltf.py](../Scripts/package-gltf.py) 与 [package-gltf.sh](../Scripts/package-gltf.sh) 生成 `.build/modules-gltf/glTF.plist` 与 `download/glTF.orbit`。设置 `GLTF_CATALOG` 后，[configure-modules.py](../Scripts/configure-modules.py) 为两个扩展加入 `org.khronos.gltf` 与 `org.khronos.glb`，并给主程序添加同名导入声明；默认 plist 与 Xcode 构建只声明 Mesh。未安装模块时预览显示安装提示，缩略图返回错误。

[Reader.swift](../Modules/GLTF/Reader.swift) 读取 JSON 与 GLB 容器、缓冲区、bufferView 与访问器（含稀疏、归一化整数、byteStride 与量化）。[Scene.swift](../Modules/GLTF/Scene.swift) 构建节点层级（TRS 与矩阵）、全部图元模式（点、线、线带、线环、三角、三角带、三角扇）、PBR 金属粗糙度材质与基础色、金属粗糙度、法线、遮蔽、自发光贴图及系数、alphaMode（OPAQUE、MASK、BLEND）与 alphaCutoff、双面、纹理（bufferView、data URI、同目录相对文件，采样器包裹与过滤）、动画（平移、旋转、缩放、形变权重；LINEAR、STEP、CUBICSPLINE）、蒙皮（`JOINTS_0`、`WEIGHTS_0` 与逆绑定矩阵，缺省时按关节当前变换计算）、最多 16 个形变目标、相机节点和 KHR_lights_punctual 灯光（方向光强度乘 400，点光按 4π 流明，聚光按锥角换算）。

支持的扩展：`KHR_texture_transform`、`KHR_materials_emissive_strength`、`KHR_materials_unlit`、`KHR_mesh_quantization`、`KHR_lights_punctual`、`EXT_texture_webp`、`KHR_materials_pbrSpecularGlossiness`（近似换算）、`KHR_materials_ior`、`KHR_materials_clearcoat`。`KHR_materials_specular`、`KHR_materials_transmission`、`KHR_materials_volume`、`KHR_materials_sheen`、`KHR_materials_anisotropy`、`KHR_materials_iridescence`、`KHR_materials_variants` 与 `KHR_xmp_jsonlite` 被接受但不改变画面。文件把其他扩展列为必需扩展，或图元带 Draco、meshopt 扩展时（例如 `KHR_draco_mesh_compression`、`EXT_meshopt_compression`、`KHR_texture_basisu`）返回不支持的扩展。

渲染约定：glTF 为 Y 轴向上，不做旋转；金属材质需要环境反射，场景使用内置的渐变环境贴图；文件自带灯光时不再添加默认方向光；预览只循环第一个动画片段。各通道共用从零到最晚关键帧的时间轴，通道范围外保持首尾值。缩略图不播放动画。初始形变权重按节点、网格、全零的顺序取值。节点数组只转换一次。外部资源直接按路径只读打开，不要求读取父目录。缓冲文件或贴图访问被拒时，交互预览通过状态码 6 提示选择模型所在目录。仅预览扩展尝试保存只读安全作用域书签，按目录路径摘要索引，解析时校验目录并在加载结束后释放访问。缩略图不弹窗、不共享书签。glTF 模块在文件读取成功后记录相对路径，预览根节点通过可选的 ResourceListing 协议返回去重排序后的列表。旧 ABI 2 模块仍可加载，但不提供列表。预览菜单按当前目录删除书签并重新加载，系统已允许的直接读取仍可用。读取时拒绝父目录、绝对路径和路径中的符号链接，按同一文件描述符检查大小并限量读取。

限制：单文件 64 MiB；每个缓冲区 64 MiB、合计 128 MiB；外部文件只允许模型同目录下的相对路径，拒绝绝对路径、URL 与上级目录；单张图片数据 16 MiB、边长不超过 8192、解码后像素合计不超过 64 MiB，超出时报资源限制；顶点与索引各不超过 300 万，三角面不超过 100 万；节点深度 256；旋转与 CUBICSPLINE 通道重采样后每条不超过 4096 个关键帧，所有通道合计不超过 20 万。已知限制：只用一个 UV 集和一个关节权重集，切线属性忽略（由 SceneKit 自行推导），点图元按渲染器默认点大小绘制，相机节点保留在层级中但预览使用默认视角，材质变体不可切换。

## 渲染取舍

| 项目 | 空格预览 | Finder 缩略图 |
| --- | --- | --- |
| 渲染器 | SCNView | SCNRenderer 单次快照 |
| 更新 | 屏幕原生节奏，静止时按需重绘 | 方形，单边最多 1024 像素 |
| 抗锯齿 | 2× MSAA | 2× MSAA |
| 屏幕空间环境遮蔽 | 开启，保留细节阴影 | 关闭 |

`preferredFramesPerSecond = 0` 让 SceneKit 跟随显示节奏。初版默认已有此行为。减少单帧工作量来自抗锯齿、缩略图阴影和索引处理的变化。保留导入的材质，缺失时使用暖白哑光。预览以透明 SCNView 和原生控件叠放在普通 NSView 内，由 Quick Look 管理背景、窗口和标题栏。视觉方向以系统实际背景与原生控件为准。

## Sculta 参数化模型

[ScultaDecoder](../Sources/Shared/Spatial/Sculta.swift) 由预览和缩略图共享。独立模块只含固定摘要的 sculta-3d 0.4.6 WebAssembly 引擎。每次请求验证引擎，按源码 SHA-256 在当前进程内查找不可变网格。NSCache 目标上限为 4 项、24 MiB，单个顶点和法线缓冲区合计超过 12 MiB 的模型不缓存。每次独立构造 SceneKit 节点，不缓存文件路径、源码或失败结果。未命中时创建独立 JavaScriptCore 上下文，仅执行固定桥接代码，源码作为字节数组交给严格模式 Sculta-Pipe。引擎无宿主导入，不调用 CLI、读取相邻文件或写出模型。全场景导出为内存中的二进制 STL，复用 Mesh 解码和 Z 轴向上变换。

1 MiB 源码上限和 100 万面输出上限不能约束求值期间的内存与耗时。当前只在同步求值、导出前后及网格解析中检查取消。持续评估复杂输入的资源隔离和引擎 GPL-3.0-or-later 分发条件。仅带 SCULTA_CATALOG 的构建声明 dev.spaceorbit.sculta。

## 增加格式的检查顺序

1. 确定具体 UTType、后缀和潜在冲突。优先复用已声明类型。OFF 的导入声明见[宿主配置](../Config/SpaceOrbit.plist)。
2. 先让解析器处理正常、损坏和超限输入，再更新目录与路由。新增非 Mesh 模块时，同时修改解析器选择逻辑，仅改 `bundled` 会返回不支持。
3. 逐项核对预览和缩略图 plist。默认清单手工维护，CAD 构建还需核对签名包内的生成结果。只声明已支持的类型，避免抢占已有系统预览。
4. 同步 [Xcode 目标](../SpaceOrbit.xcodeproj/project.pbxproj)、[本地构建脚本](../Scripts/build-local.sh)和[独立检查](../Tests/check.sh)的源码范围。脚本按目录通配，工程显式列出源文件。
5. 按[开发指南](development.md)分别验收预览和缩略图，更新 README 支持范围。模块发布另见[发布流程](distribution.md)。
