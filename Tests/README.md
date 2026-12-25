# 测试与验收

在仓库根目录运行命令。自动检查不会安装模块或打开应用。Xcode 可能自动登记临时检查包，检查脚本退出时仅注销本次临时包。应用和 Finder 的手动验收由用户执行，预览与缩略图分别检查。

## 自动检查

| 命令 | 范围 |
| --- | --- |
| `sh Tests/check.sh` | Mesh、CAD、3MF、glTF、G-code、Scene、Point Cloud；需要完整 Xcode、Python 3、CMake、Ninja 和已构建的 OCCT |
| `SCULTA_WASM="$PWD/.build/sculta-ci/sculta.wasm" sh Tests/check.sh --all` | CI 使用的全量解析测试，包含 Sculta。先运行 `bash Scripts/prepare-sculta.sh` |
| `sh Tests/check.sh --3mf` | 3MF 与颜色管线，无需 OCCT |
| `sh Tests/check.sh --gltf` | glTF 模块和场景回归 |
| `SCULTA_WASM="$PWD/.build/sculta-ci/sculta.wasm" sh Tests/check.sh --sculta` | Sculta 引擎与模块回归，先运行 `bash Scripts/prepare-sculta.sh` |
| `sh Tests/Scripts/check-gcode.sh` | G-code 解析与异常输入 |
| `sh Tests/Scripts/check-scene.sh` | Scene 模块，使用固定版本 Assimp 的样本 |
| `sh Tests/Scripts/check-pointcloud.sh` | LAS、LAZ、PCD 与截断输入 |
| `python3 Tests/Scripts/check-extensions.py` | 检查模块类型注入，先完成 Sculta 专项检查 |
| `python3 Tests/Scripts/check-xcode.py` | 核对 Debug 和 Release 的三项目标配置，隔离构建未签名 arm64 Release，检查标识、架构、部署版本及资源 |
| `python3 Tests/Scripts/test-release-metadata.py` | 标签和发布正文的正常与异常输入 |
| `python3 Tests/Scripts/test-delivery.py` | 在临时目录测试文档变更识别，用模拟的 gh 离线验证草稿、预发布及异常中止，不访问 GitHub |

无参数检查不含 Sculta。运行 `--all` 后可以直接检查扩展声明。候选包和实际发布附件另行校验，见[发布流程](../Docs/distribution.md)。依赖准备和构建说明见[开发与验证](../Docs/development.md)。

## 目录

| 目录 | 内容 |
| --- | --- |
| [Checks/Spatial](Checks/Spatial) | 共享场景、模块完整性、颜色与格式回归 |
| [Checks/Scene](Checks/Scene)、[Checks/GCode](Checks/GCode)、[Checks/PointCloud](Checks/PointCloud) | 各模块独立检查程序 |
| [Scripts](Scripts) | 独立检查入口、扩展声明与发布附件校验 |
| [Fixtures](Fixtures) | 专项回归数据，含损坏、循环和超限样本 |
| [Manual](Manual) | Finder 手动验收样本，部分也供自动检查读取 |

## 手动预览样本

在 Finder 打开 [Manual](Manual)，进入模块子目录，选中模型按空格，用方向键切换。可选模块需先在 SpaceOrbit 的「扩展管理」页安装。缩略图在 Finder 图标视图单独检查。安装、卸载和排障步骤见[用户手动验收](../Docs/development.md#manual)。

| 模块 | 样本 | 预期画面 |
| --- | --- | --- |
| Mesh | [Ring.stl](Manual/Mesh/Ring.stl) | 中间镂空的圆环 |
| Mesh | [Pyramid.obj](Manual/Mesh/Pyramid.obj) | 四棱锥 |
| Mesh | [Diamond.ply](Manual/Mesh/Diamond.ply) | 上下对称的八面体 |
| Mesh | [Prism.off](Manual/Mesh/Prism.off) | 三棱柱 |
| CAD | [ColoredAssembly.step](Manual/CAD/ColoredAssembly.step) | 红、蓝、绿、暖白四个箱体 |
| CAD | [Box.igs](Manual/CAD/Box.igs)、[Box.brep](Manual/CAD/Box.brep) | 暖白长方体 |
| 3MF | [ThreeMFMultiPlate.3mf](Manual/3MF/ThreeMFMultiPlate.3mf) | 左盘红蓝两块，右盘绿红两块 |
| Sculta | [Parts.sculta](Manual/Sculta/Parts.sculta) | 分离的长方体和正方体 |
| glTF | [Showcase.glb](Manual/glTF/Showcase.glb) | 层级、材质、透明、顶点色、蒙皮、形变、动画、线、点、相机与灯光 |
| glTF | [PaletteEmbedded.gltf](Manual/glTF/PaletteEmbedded.gltf) | 内嵌缓冲区和贴图的方片 |
| glTF | [Palette.gltf](Manual/glTF/Palette.gltf) | 引用同目录 Palette.bin 与 Palette.png 的贴图方片 |
| Scene | [Assembly.dae](Manual/Scene/Assembly.dae) | 红蓝两个旋转不同的四面体，见[验收步骤](Manual/Scene/README.md) |
| Point Cloud | [ColorCube.pcd](Manual/PointCloud/ColorCube.pcd) | 彩色点组成的立方体，见[验收步骤](Manual/PointCloud/README.md) |
| G-code | [TwoLayers.gcode](Manual/GCode/TwoLayers.gcode) | 两层方形打印路径，滑块可隐藏第二层 |

STP 与 STEP、IGES 与 IGS 共用样本。当前手动目录未包含 FBX、3DS、LAS、LAZ，验证这些格式时需另选对应文件。
