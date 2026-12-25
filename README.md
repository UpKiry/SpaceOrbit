# SpaceOrbit

在 Finder 里选中三维模型，按空格查看，拖动旋转、捏合缩放，再按空格关闭。SpaceOrbit 使用 macOS 原生快速查看窗口，文件在本机解析，不修改原文件。主程序可查看已启用格式、搜索和管理扩展，预览无需主程序常驻。

**0.1.0 · Apple Silicon · macOS 14+**

[下载正式版](https://github.com/UpKiry/SpaceOrbit/releases/tag/v0.1.0) 并解压 arm64 ZIP。主程序内置 Mesh，在「扩展管理」页可按需安装 CAD、3MF、Sculta、glTF、Scene、G-code 和 Point Cloud。此版本使用 Apple Development 签名，未经公证。遇到恶意软件、文件损坏或证书异常警告时，请停止启动并反馈提示原文。

## 0.2.0 开发版

快速查看可调节线宽并记住显示偏好。圆角视角立方体支持面、棱和角的悬停高亮，按下即可平滑转向。扩展管理支持搜索和直接卸载。

## 0.1.0 更新

重新设计主窗口和扩展管理。快速查看支持从左上角菜单切换本体、锐边、叠加线框和仅线框，切换时保留视角。锐边与叠加线框根据模型颜色调整明暗。预览信息显示可确认的尺寸单位，其他格式标注为单位未知。

## Beta 2 更新

更新应用图标，采用 Apache-2.0 许可并随主程序提供许可材料。

## Beta 1 更新

新增 Scene、G-code 和 Point Cloud 模块，支持 FBX、DAE、3DS 场景，打印路径分层，以及 LAS、LAZ、PCD 点云。glTF 支持材质、贴图、蒙皮和首段动画，可授权模型目录读取外部资源。

## 快速查看与扩展管理

开发版的「概览」列出已启用的模块、对应文件后缀和合计数量。点击「管理扩展」进入按已安装、可下载和计划支持分组的列表。按 ⌘F 搜索模块名或后缀，按 Esc 清空搜索。已安装的可选模块在开关右侧显示垃圾桶，点击后确认卸载。glTF 的设置齿轮在开关左侧。关闭可选模块后，新请求将停止生成预览和缩略图，已缓存的缩略图可能保留。内置 Mesh 始终可用。下载时显示已接收字节占模块大小的百分比，下载后单独提示校验和安装。预览沿用 Quick Look 窗口背景，加载条表示处理阶段。保留模型原色，无颜色时使用暖白哑光。

网格预览左上角显示当前显示模式。点击打开菜单，用鼠标选择或用 ↑、↓ 和回车确认，可切换模型本体、本体 + 锐利边缘、本体 + 线框和仅线框，勾号标记当前项，切换时保留当前视角。选择锐边、叠加线框或仅线框后，拖动菜单右侧的滑杆调整线宽。三种线条模式共用线宽。切换文件或重新打开预览时，自动恢复上次选择的模式和线宽。选择「本体」会隐藏滑杆并保留线宽。锐边和叠加线框按模型底色切换黑白，仅线框时跟随系统外观。点云滑块显示点大小，G-code 滑块显示当前层数与总层数。glTF 和 Scene 的首段动画支持播放、暂停、回到开头、拖动进度和循环。窗口较窄时，播放条移到模型信息上方。左下角在 SpaceOrbit 标识上方显示模型原始坐标轴的包围盒尺寸、预览网格三角面数和文件大小。STEP、IGES、3MF、Sculta 和 G-code 尺寸显示 mm，glTF 和 GLB 显示 m。无法确认物理单位的格式保留原始数值，并标注「单位未知」。右下角圆角立方体带有彩色 XYZ 轴，方向文字随各面转动。悬停时，面、棱或角会单独高亮。按下鼠标即开始平滑转向，拖动立方体旋转，双击恢复初始方向。鼠标左键拖动旋转、右键拖动平移、滚轮缩放。触控板沿用系统手势。

3MF 修正了嵌套组件与跨单位部件的位置、继承颜色和耗材编号。无着色网格不再为每个顶点存储默认颜色。

**Sculta（可选模块）** 属于参数化 CAD，使用独立按需模块。安装后，可从自包含的 UTF-8 `.sculta` 文件生成预览和缩略图场景。首版支持 Sculta-Pipe 具名零件，合并显示为暖白模型，不加载外部资源，不保留材质。源码上限 1 MiB。同一扩展进程内再次打开内容相同的文件时，可复用内存中的小型网格。参见[本地验证](Docs/development.md#sculta)。

## 可预览的文件

| 格式 | 当前支持与限制 |
| --- | --- |
| STEP、STP、IGES、IGS、BREP（可选 CAD） | 支持 Open CASCADE 文本 BREP。本地三角化实体与曲面，按 Z 轴向上摆放。STEP 保留零件色、实例色和面级颜色；IGES、BREP 仍为统一材质。不展示装配树、标注或外部引用；复杂装配可能显示不完整 |
| Sculta | 自包含的 `.sculta` 源码，最大 1 MiB。需安装 Sculta 模块 |
| 3MF（可选） | 标准 3MF，以及 Bambu Studio、OrcaSlicer、PrusaSlicer 的切片工程（多零件、颜色、多盘）。读取颜色、耗材映射、组件和构建变换。不支持纹理、梁结构等扩展；分割绘制的三角面不细分；修改器与负体积按普通几何显示 |
| glTF、GLB（可选） | `.gltf`（JSON，可引用同目录及子目录的 `.bin` 与图片，不跟随资源路径中的符号链接）与 `.glb`（单文件）。支持场景与节点层级、网格与全部图元模式、访问器（稀疏、归一化整数、byteStride、量化）、PBR 金属粗糙度材质与基础色、金属粗糙度、法线、遮蔽、自发光贴图、alphaMode 与双面、动画（仅循环首个片段，LINEAR、STEP、CUBICSPLINE）、蒙皮、最多 16 个形变目标、相机节点和 KHR_lights_punctual 灯光。需安装 glTF 模块。不支持 Draco、meshopt、BasisU 等需要第三方解码器的扩展；只用一个 UV 集和一个关节权重集，忽略切线，材质变体不可切换 |
| Scene（可选） | FBX、DAE、3DS 场景预览 |
| G-code（可选） | GCODE、GCO 打印路径 |
| Point Cloud（可选） | LAS、LAZ、PCD 点云 |
| STL | 二进制与文本，按 Z 轴向上摆放 |
| OBJ | 优先通过 Model I/O 导入，外部材质和纹理受文件访问权限限制 |
| PLY | 优先通过 Model I/O 导入，备用解析只覆盖部分 ASCII 网格 |
| OFF | 文本顶点与面，扇形拆分可能无法正确表示凹多边形 |

除 Sculta（1 MiB）和 Point Cloud（512 MiB）外，单文件上限为 64 MiB。内置文本和二进制解析器最多输出 100 万个三角面。Model I/O 路径在导入后检查 300 万顶点上限。3MF 另外限制单个解压条目 128 MiB、总解压 256 MiB 和 25 万次对象访问。主程序中标注「未发布」的模块暂不可下载。

glTF 同样受单文件 64 MiB 和 100 万个三角面的限制，另外限制每个缓冲区 64 MiB、合计 128 MiB，外部文件只允许模型同目录下的相对路径，单张图片数据 16 MiB、边长不超过 8192、解码后像素合计不超过 64 MiB，顶点与索引各不超过 300 万，节点深度 256，动画关键帧合计不超过 20 万。

## 从源码开始

项目以 Xcode 26 为兼容基线，构建需要完整 Xcode。运行全量测试和制作独立 CAD 包另需 Python 3.9+、CMake 和 Ninja；3MF 模块只需当前 Xcode 的 Swift 编译器。先运行 `brew install cmake ninja`，再运行 `bash Scripts/build-occt.sh` 按 macOS 14.0 从固定源码自建精简的 Open CASCADE 7.9.3（首次编译较久，产物在 `.build/occt/install`），之后在仓库根目录运行独立检查。CAD 产物中每个动态库的最低系统版本由打包脚本校验，不得超过 macOS 14.0；尚未在旧系统实测。

```sh
sh Tests/check.sh
```

需要在 Finder 里试用时，先按[完整开发构建](Docs/development.md#development-build)准备所有可用模块清单，退出旧版 SpaceOrbit。准备有效的 Apple Development 签名身份，并确保能够联网检查证书。在 Finder 双击仓库根目录的 [Build-Local.command](Build-Local.command)。

脚本 `Scripts/build-local.sh` 会签名、打开 `.build/Development/SpaceOrbit.app` 并核对两个扩展的登记路径。开发版显示为 **SpaceOrbit Dev**，与发布版的模块、设置和目录授权分开。只使用这个开发副本，无需拖到「应用程序」。在 Finder 打开[Mesh 手动预览样本](Tests/Manual/Mesh)，选中 `Ring.stl` 按空格。样本范围和预期画面参见[预期效果](Tests/README.md)。3MF、STEP、IGES 和 BREP 均需按[独立模块验证](Docs/development.md#cad)打包并在主程序按需安装后预览。从源码验证 Sculta 时参阅[模块配置](Docs/development.md#sculta)。如果仍显示系统默认预览，参阅[快速查看排障](Docs/development.md)。

glTF 快速查看若无法读取外部资源，可选择模型所在文件夹授权只读访问。预览会尝试记住该文件夹，同目录模型可复用授权。左下角的「外部资源」列出已读取的文件，点击可查看完整列表或撤销该文件夹的授权。撤销后会重新加载模型。

从源码验证 glTF 时参阅[glTF 本地开发](Docs/development.md#gltf)。

## 项目文档

| 需要做什么 | 入口 |
| --- | --- |
| 浏览完整文档索引 | [项目文档](Docs/README.md) |
| 查看后续方向与验收目标 | [三维预览路线图](Docs/roadmap.md) |
| 查看图标、标志和已选组合 | [品牌与图标](Docs/Design/README.md) |
| 手动验证 CAD / 3MF / Sculta 下载、卸载、空格预览与缩略图 | [手动验收步骤](Docs/development.md#manual) |
| 构建、检查签名、定位注册问题、验收变更 | [开发与验证](Docs/development.md) |
| 了解请求路径、渲染策略或新增格式 | [当前架构](Docs/architecture.md) |
| 准备候选包、核对附件和发布 | [发布流程](Docs/distribution.md) |
| 开始协作、核对用户长期约定 | [AGENTS.md](AGENTS.md) |
| 查找自动检查命令与 Finder 样本 | [测试与验收](Tests/README.md) |
| 检查工程目标与文件归属 | [Xcode 工程](SpaceOrbit.xcodeproj) |

## 许可证

SpaceOrbit 自有代码采用 [Apache-2.0](LICENSE)，归属信息见 [NOTICE](NOTICE)。第三方组件保留各自许可，详见[第三方许可](Docs/third-party-notices.md)。
