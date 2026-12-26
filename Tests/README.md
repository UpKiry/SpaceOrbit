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

在 Finder 打开 [Manual/Showcase](Manual/Showcase)，选中模型按空格，用方向键切换。可选模块需先在 SpaceOrbit 的「扩展管理」页安装。缩略图在 Finder 图标视图单独检查。安装、卸载和排障步骤见[用户手动验收](../Docs/development.md#manual)。

| 模块 | 样本 | 预期画面 |
| --- | --- | --- |
| Mesh | [Mesh-TorusKnot.stl](Manual/Showcase/Mesh/Mesh-TorusKnot.stl) | 本体、锐边与三角线框 |
| CAD | [CAD-ColoredAssembly.step](Manual/Showcase/CAD/CAD-ColoredAssembly.step) | 红、蓝、绿、暖白装配零件 |
| 3MF | [3MF-ColorPalette.3mf](Manual/Showcase/3MF/3MF-ColorPalette.3mf) | 轻量彩色打印部件布局 |
| Sculta | [Sculta-Parts.sculta](Manual/Showcase/Sculta/Sculta-Parts.sculta) | 分离的参数化零件 |
| glTF | [glTF-MaterialAnimation.glb](Manual/Showcase/glTF/glTF-MaterialAnimation.glb) | 材质、层级与动画播放条 |
| Scene | [Scene-Assembly.dae](Manual/Showcase/Scene/Scene-Assembly.dae) | 多实例、变换与颜色对比 |
| Point Cloud | [PointCloud-ColoredCanopy.pcd](Manual/Showcase/PointCloud/PointCloud-ColoredCanopy.pcd) | 彩色点云与点大小调整 |
| G-code | [GCode-LayeredTower.gcode](Manual/Showcase/GCode/GCode-LayeredTower.gcode) | 分层打印路径与滑块 |

3MF 的 [3MF-ExplodedAssembly.3mf](Manual/Showcase/3MF/3MF-ExplodedAssembly.3mf) 专门用于资源上限回归，不用于 README 截图。STP 与 STEP、IGES 与 IGS 共用解析器。当前手动目录未包含 FBX、3DS、LAS、LAZ，验证这些格式时需另选对应文件。

STP 与 STEP、IGES 与 IGS 共用样本。当前手动目录未包含 FBX、3DS、LAS、LAZ，验证这些格式时需另选对应文件。
