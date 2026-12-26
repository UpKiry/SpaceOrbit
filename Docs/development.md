# 开发、验证与排障

[项目首页](../README.md) · [当前架构](architecture.md) · [协作约定](../AGENTS.md)

以下命令从仓库根目录执行。自动检查入口见[测试与验收](../Tests/README.md)。仅检查代码时无需系统注册。需要真实 Finder 验收时，在同一台 Mac 上选定一个集成工作树，避免多个应用副本竞争相同的标识。

[发布流程与附件限制](distribution.md) · [手动样本与预期结果](../Tests/README.md)

## 开发版与发布版

| 构建 | 显示名 | 主程序 Bundle ID | App Group（省略团队前缀） |
| --- | --- | --- | --- |
| 本地开发脚本、默认 Xcode Debug 和 Release | SpaceOrbit Dev | `dev.spaceorbit.development` | 仅注入模块清单时使用 `dev.spaceorbit.development.modules` |
| 签名发布归档 | SpaceOrbit | `dev.spaceorbit.app` | `dev.spaceorbit.modules` |
| Xcode 编译检查（`CODE_SIGNING_ALLOWED=NO`） | SpaceOrbit Check | `dev.spaceorbit.verification` | 无 |

两个扩展在各自主程序标识后追加 `.SpatialPreview` 和 `.SpatialThumbnail`。开发包仍只放在 `.build/Development/SpaceOrbit.app`。开发版与发布版独立存储模块、开关、动画偏好和目录授权，首次切换需按需安装模块。两版声明相同的文件类型，同时启用时 Finder 可能选择任一提供者。验收前核对实际版本和扩展路径。

Xcode 即使关闭签名也可能向系统登记应用。未签名构建默认输出到 `.build/Verification`，禁止用开发版路径覆盖输出。编译验证使用[检查脚本](../Tests/Scripts/check-xcode.py)，在独立临时目录构建，结束时只注销本次临时包并清理目录。SpaceOrbit Check 仅供检查，不启动或安装。

首次切换时，若开发目录内仍有旧标识 `dev.spaceorbit.app` 的副本，先退出应用并关闭预览，核对路径后将该旧副本移到废纸篓。清理脚本只处理新开发标识，保留发布版和模块数据。

## 应用图标

主程序使用 [Icon Composer 工程](../Sources/App/AppIcon.icon/)。Xcode 与 `Scripts/build-local.sh` 均通过资源编译器生成 `AppIcon.icns` 和 `Assets.car`，并写入图标名称。CI 检查资源及应用信息。图形源文件和字标说明见[品牌与图标](Design/README.md)。

## 主程序交互验收

「概览」只统计已启用模块及其去重后的后缀。仅启用 Mesh 时应显示 1 个模块、4 个后缀。点击「管理扩展」，按 ⌘F 输入 .stl，应仅显示内置 Mesh。输入不存在的后缀时显示空结果，按 Esc 或点击清除按钮恢复列表。glTF 开关左侧的齿轮应打开设置。已安装的可选模块右侧均有垃圾桶，点击后核对弹窗中的模块名，按 Esc 取消后应仍为已安装。内置 Mesh 无卸载入口。检查最小窗口下模块名称、后缀和右侧操作互不遮挡。

## 预览交互验收

在 Finder 选中 [Prism.off](../Tests/Manual/Mesh/Prism.off) 按空格。左下角应显示 单位未知 · X 2 × Y 1.5 × Z 4、8 个三角面和文件大小，下方为 SpaceOrbit。鼠标左拖旋转、右拖平移、滚轮缩放，检查触控板双指滚动和捏合仍按原方式工作。将鼠标依次移到右下角圆角立方体的面、棱和角，检查面中心、沿棱窄带和角部各自高亮。按住一个不同方向的面不松手，模型应从按下时开始转动，约 0.26 秒平滑到位，松手不再触发转动。保持缩放和平移。开启「减少动态效果」时直接到位。移出控件后高亮消失。拖动方块旋转，检查文字跟随所在面倾斜、压缩且无镜像，双击恢复方向，检查红 X、绿 Y、蓝 Z 轴随视角更新。首次使用时左上角只显示「本体」。点击打开菜单，按 ↑、↓ 移动高亮，回车确认。应显示四种模式及原设计图标，依次为球体、硬边立方体、实心三角网格和空心三角网格，当前项有勾号。选「仅线框」后菜单应收起、按钮应显示「仅线框」，模型应保留视角并只显示线框。点击菜单外或按 Esc 可关闭菜单。在锐边、叠加线框和仅线框三种模式间切换，拖动菜单右侧滑杆应实时改变粗细并保留线宽和视角。回到「本体」应隐藏滑杆并恢复原材质。选择「叠加线框」并加粗线条，切换到 Ring.stl 或关闭再打开预览，应保留模式和粗细。改选「本体」后再次打开，滑杆应隐藏。再次选择「锐边」应恢复原来的线宽。已安装 glTF 模块时，可打开 [Showcase.glb](../Tests/Manual/glTF/Showcase.glb) 检查每个轴值后显示 m。调整窗口宽度，单行播放条应避开模型信息和视角立方体，播放、暂停、回到开头、拖动进度和循环均可用。

排查视角启动延迟时，用 `log stream --predicate 'subsystem == "dev.spaceorbit.preview" AND category == "ViewCube"'` 查看同一次按下的记录。`early` 表示窗口分发前已收到事件，`event-to-handler` 是事件时间到处理入口的间隔，`handler` 是处理耗时，`handler-to-render` 截止到 SceneKit 报告相机方向改变的帧，未覆盖系统合成与屏幕显示。选择不同方向测试，重复点击当前方向可能没有变化帧。

已安装对应模块时，在 [TwoLayers.gcode](../Tests/Manual/GCode/TwoLayers.gcode) 中拖动滑块，从 2 / 2 切换到 1 / 2 时第二层应隐藏。切换到 [ColorCube.pcd](../Tests/Manual/PointCloud/ColorCube.pcd)，滑块应改为点大小，数值随拖动更新。分别在浅色和深色外观下核对信息可读性。

<a id="new-format"></a>
## 新增格式与 Extensions 检查清单

1. 核对 `Sources/Shared/Core/Catalog.swift`、扩展管理页的搜索与状态、文件后缀及别名。按需模块还需检查 ABI、依赖、安装、校验、卸载和缺失提示。
2. 同步主程序 UTType 和 SpatialPreview、SpatialThumbnail 的支持类型。按需格式由 `Scripts/configure-modules.py` 注入。检查 Xcode 目标、脚本编译范围及 `Tests/Scripts/check-extensions.py` 的预期类型。
3. 补充正常、异常和手动样本，分别验证预览与缩略图。让普通 CI 和签名候选包都执行相关检查。
4. 核对打包脚本、清单、同标签下载地址、签名归档、Actions 产物和 GitHub Release 附件。更新 README、发布说明和第三方许可说明。

<a id="manual"></a>
## 用户手动验收

1. 使用本次指定的开发版或[当前发布版](../README.md)，只保留一个开发副本。遇到安全警告停止启动，反馈提示原文。
2. 在「扩展管理」搜索目标格式，下载并确认模块移到「已安装」。内置 Mesh 跳过此步。退出主程序后打开 [Tests/Manual](../Tests/Manual)，进入对应模块的子目录。
3. 选中对应样本，按空格检查预览，在 Finder 图标视图单独检查缩略图。Sculta 使用 `Parts.sculta`。仅在验证卸载时移除模块，确认预览提示并检查缩略图，再按需恢复。

### 本地服务下的 3MF 与 CAD 颜色验收

3MF 和 CAD 都是按需模块。先按[完整开发构建](#development-build)生成配套清单并构建，再按[独立模块验证](#cad)启动两个本地下载服务。主程序「扩展管理」页应同时列出 CAD 与 3MF，可分别下载和卸载。

1. 3MF 下载与卸载：在「扩展管理」点 3MF 的「下载」，等它移到「已安装」并出现垃圾桶按钮；按 ⌘Q 退出主程序。在 Finder 选中 [ThreeMFMultiPlate.3mf](../Tests/Manual/3MF/ThreeMFMultiPlate.3mf) 按空格：四个方块分两盘，第一盘在左（红、蓝），第二盘在右（绿、红），两盘相隔较远。拖动旋转核对位置；按 ⌘1 用新命名副本检查缩略图。再回主程序点击 3MF 行的垃圾桶并确认卸载，检查按钮变回「下载」；用新命名 3MF 样本按空格应显示「请在 SpaceOrbit 中安装 3MF 模块。」，缩略图不应出图。重新「下载」后恢复。
2. 颜色与布局：选中 [ThreeMFColors.3mf](../Tests/Fixtures/3MF/ThreeMFColors.3mf)：方形的对角两半分别为绿色和黄色。选中 [ThreeMFPaint.3mf](../Tests/Fixtures/3MF/ThreeMFPaint.3mf)：一排四个三角依次为绿、红、绿、蓝。已安装 CAD 后，选中 [ColoredAssembly.step](../Tests/Manual/CAD/ColoredAssembly.step)：四个箱体中红色与蓝色是同一原型的两个实例，位置沿 X 相隔 20；另有绿色零件和默认米白零件。[FaceColor.step](../Tests/Fixtures/CAD/FaceColor.step) 的顶面红色、−X 面蓝色、其余绿色。
3. 正常时回复「通过」；异常时说明步骤、文件、实际现象。验收完成后，在服务终端按 Control-C 停止两个下载服务。

<a id="checks"></a>
## 1. 不启动应用的检查

准备完整 Xcode（兼容基线为 Xcode 26）、Python 3.9+、CMake 和 Ninja。首次运行默认检查前，在仓库根目录构建 Open CASCADE。已有兼容的 OCCT 时可以跳过构建。

```sh
brew install cmake ninja
bash Scripts/build-occt.sh
sh Tests/check.sh
```

默认检查不含 Sculta。包含 Sculta 的全量命令见[测试与验收](../Tests/README.md)。需要在 Finder 试用时，继续[完整开发构建](#development-build)。

[build-occt.sh](../Scripts/build-occt.sh) 用固定校验和的 OCCT 7.9.3 源码按 macOS 14.0 自建精简库，关闭 OpenGL 可视化与 Draw 模块，不启用 TBB 和 FreeType，默认安装到 `.build/occt/install`；已有兼容产物可用 `OCCT_PREFIX` 指定。[build-cad.py](../Scripts/build-cad.py) 编译原生桥接库，将依赖复制到输出目录，改为相对路径并重新签名，并拒绝最低系统版本高于 14.0 的动态库。[build-threemf.py](../Scripts/build-threemf.py) 把 3MF 解析器和 C 桥接编译为 `libOrbitThreeMF.dylib`，同样限制 macOS 14.0 并用同一签名身份。检查用临时签名，开发包用同一开发身份。原始 plist 和未传入模块清单的脚本构建只含 Mesh；构建时传入对应模块清单才声明并启用该模块。发布前需另行核对各依赖的许可、架构与最低系统版本。

```sh
xcodebuild -version
swiftc --version
bash -n Scripts/build-local.sh
bash -n Scripts/build-occt.sh
bash -n Scripts/package-threemf.sh
bash -n Scripts/package-gltf.sh
sh -n Tests/check.sh
plutil -lint Config/*.plist Config/*.entitlements SpaceOrbit.xcodeproj/project.pbxproj
python3 Tests/Scripts/check-xcode.py
sh Tests/check.sh
git diff --check
```

[检查程序](../Tests/Checks/Spatial/Checks.swift)在临时目录生成文本和二进制 STL、OBJ、PLY、OFF，检查几何、无效输入、模块映射，以及预览和缩略图的环境遮蔽差异。另以 Open CASCADE 生成的 10 × 20 × 30 长方体检查 STEP、STP、IGES、IGS、BREP 在两种场景中的面数、损坏与超限文件。另有 `Tests/Fixtures/3MF/` 与彩色 STEP 样本：检查 3MF 的颜色、单位、组件变换、production 路径、切片耗材映射、多盘平铺以及损坏、循环、超限输入；检查 STEP 实例色、面级颜色和无颜色回归。检查会先在 `.build/Frameworks` 生成 CAD 与 3MF 模块库；检查程序通过 `ORBIT_CHECKS` 从该目录加载，覆盖 Core、Spatial 与两个模块的实际 ABI，不覆盖 SwiftUI、扩展注册或 Finder。受限环境下 OBJ、PLY 可能走备用路径，涉及材质时还应在正常图形会话中验证。

仅修改 3MF 模块时，可先运行 `sh Tests/check.sh --3mf`，无需构建 OCCT。测试通过系统自带的 `/usr/bin/zip` 在临时目录生成混合单位、同编号色板、耗材空位和大网格样本。性能回归检查比较 8 千和 6.4 万个三角面的解码 CPU 时间，输入扩大 8 倍时耗时应低于原来的 24 倍。计时包含模块调用与网格回传，排除生成样本和 Finder 渲染。完整检查仍运行 `sh Tests/check.sh`。

`sh Tests/check.sh --gltf` 无需构建 OCCT 与 3MF 库，只编译 glTF 模块库后运行模块完整性检查与 glTF 专项检查：路由、层级、材质、动画、蒙皮、形变、外部资源与无效输入，并直接读取 [Showcase.glb](../Tests/Manual/glTF/Showcase.glb) 与 [Palette.gltf](../Tests/Manual/glTF/Palette.gltf)。完整检查 `sh Tests/check.sh` 同样包含 glTF 专项检查。

<a id="development-build"></a>
## 2. 更新唯一的开发构建

需要完整 Xcode、有效的 Apple Development 身份和在线证书检查。先关闭模型预览并退出旧版 SpaceOrbit，确认当前工作树没有并发构建。

本地开发默认带上全部可用官方模块。先准备同一 Apple Development 身份的模块包。首次构建 CAD 需安装 CMake、Ninja 并执行 `bash Scripts/build-occt.sh`。Scene 也需要 CMake、Ninja。Sculta 的固定引擎由准备脚本获取。打包只生成文件，不安装模块或打开应用。

```sh
bash Scripts/package-cad.sh
bash Scripts/package-threemf.sh
bash Scripts/package-gltf.sh
bash Scripts/prepare-sculta.sh
team=$(/usr/libexec/PlistBuddy -c 'Print :team' .build/modules-cad/CAD.plist)
python3 Scripts/package-sculta.py .build/sculta-ci/sculta.wasm "$team"
bash Scripts/package-scene.sh
bash Scripts/package-pointcloud.sh
bash Scripts/package-gcode.sh
```

清单准备齐后，在 Finder 双击仓库根目录的 [Build-Local.command](../Build-Local.command)，也可在终端运行 `./Build-Local.command`。脚本优先使用上面打包生成的清单。对应文件不存在时，会查找 `.build/catalog-source/` 中的同名清单。缺少清单时会列出路径并停止。只有在明确需要单模块构建时，才直接给 `Scripts/build-local.sh` 传入指定清单。

如有多个开发身份，在终端设置 `SIGN_IDENTITY` 后运行脚本。所有清单的团队和架构必须一致。

需要清除开发版时，先退出 SpaceOrbit 并关闭 Finder 预览，然后双击 [Clean-Local.command](../Clean-Local.command)。它只把 `.build/Development/SpaceOrbit.app` 移到废纸篓，保留已安装的模块、清单、构建缓存和归档。

构建后核对主程序与两个扩展的可选模块清单。以下检查假设七个可选模块均可用，Mesh 内置。

```sh
python3 - <<'PY'
from pathlib import Path
import plistlib

app = Path(".build/Development/SpaceOrbit.app")
expected = {"CAD", "3MF", "Sculta", "glTF", "Scene", "Point Cloud", "G-code"}
plugins = app / "Contents/PlugIns"
for bundle in (app, plugins / "SpatialPreview.appex", plugins / "SpatialThumbnail.appex"):
    modules = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())["OrbitModules"]
    if set(modules) != expected:
        raise SystemExit(f"{bundle.name} 模块清单不符 {sorted(modules)}")
    print(bundle.name, sorted(modules))
PY
```

[脚本](../Scripts/build-local.sh)按当前 Mac 架构构建，先签两个扩展，再签宿主。每次签名后校验证书吊销状态，完整校验通过才替换 `.build/Development/SpaceOrbit.app`。临时目录随脚本退出清理。替换后脚本通过 `open -g` 打开宿主，在约 10 秒内轮询两个扩展路径。配置脚本将传入的清单写入 `OrbitModules`。

- 只有一个未标记错误的开发身份时，脚本自动选择。存在多个候选时，用 `security find-identity -v -p codesigning` 核对身份，设置环境变量 `SIGN_IDENTITY` 为有效身份的完整 40 位 SHA-1 指纹。不要提交本机身份信息。
- 允许签名时，Xcode Debug 和 Release 与开发脚本共用输出路径。直接从 Xcode 构建会覆盖开发包，只包含 Mesh，且不执行开发脚本的证书和登记检查。日常 Finder 验收使用上述脚本。
- 开发环境不复制到 /Applications，也不从其他工作树打开同一 Bundle ID 的应用。脚本在后台打开管理窗口，不会替用户启用扩展。

<a id="cad"></a>
## 独立模块验证（CAD 与 3MF，开发环境）

使用上节的完整开发构建和配套清单。CAD、3MF 的本地下载地址分别为 18763 和 18764 端口。在两个终端分别运行服务，验收完成后按 Control-C。主程序的安装与卸载由用户执行。

```sh
python3 -m http.server 18763 --bind 127.0.0.1 --directory .build/modules-cad/download
python3 -m http.server 18764 --bind 127.0.0.1 --directory .build/modules-3mf/download
```

分别使用新文件名检查 CAD 五种后缀、3MF 颜色和多盘样本的空格预览与缩略图。卸载后用未缓存样本确认预览显示安装提示，缩略图单独检查。共享库映射可在预览打开时用以下命令核对。

```sh
find .build/Development/SpaceOrbit.app -name '*.dylib'
lsof -n -c SpatialPreview -c SpatialThumbnail | grep -E 'libOrbitCAD|libOrbitThreeMF'
```

## 3. 确认系统实际使用的版本

```sh
app="$PWD/.build/Development/SpaceOrbit.app"
codesign --verify --deep --strict --verbose=2 "$app"
pluginkit -m -v | grep -F 'dev.spaceorbit.development.'
```

检查两条路径都位于当前工作树的 `.build/Development/SpaceOrbit.app/Contents/PlugIns/` 下。`-A -D` 会额外列出旧版本和重复副本。若只有加上这两个参数才看到扩展，即使显示 `+`，也不能证明当前开发包已被系统选中。

| 扩展标识 | 期望包名 | 如何验收 |
| --- | --- | --- |
| `dev.spaceorbit.development.SpatialPreview` | `SpatialPreview.appex` | 新建或选取未缓存的 STL 和已安装的 CAD / 3MF 格式，按空格检查几何、旋转、缩放和关闭 |
| `dev.spaceorbit.development.SpatialThumbnail` | `SpatialThumbnail.appex` | Finder 图标视图开启图标预览，查看未缓存样本的缩略图 |

单个 SpaceOrbit Dev 行下出现两个「快速查看」符合设计。系统登记只说明能发现扩展。若要确认 STL 请求的处理者，可在预览打开时对照进程路径。

```sh
pgrep -fl 'SpatialPreview.appex/Contents/MacOS/SpatialPreview'
```

已有进程可能在请求后驻留。结合新样本、请求前后进程变化及实际画面判断。单独诊断时可运行 `qlmanage -p "/path/to/model.stl"`，将路径换成本地样本，关闭窗口结束。此命令不覆盖 Finder 缩略图验收。

<a id="troubleshooting"></a>
## 4. 常见故障

| 现象 | 排查与处理 |
| --- | --- |
| 构建成功却又出现默认预览 | 替换包后登记可能丢失。确认开发包签名和证书通过，再执行 `open -g "$PWD/.build/Development/SpaceOrbit.app"`。重新查询两个路径，并在系统设置中搜索「快速查看」检查启用状态 |
| 脚本提示注册不完整 | 新包已经替换。核查是否在登录的图形会话、两个包的路径与主类声明。不要把此状态当作编译失败反复重签 |
| 系统设置出现两行 SpaceOrbit | 比对工作树、旧构建和 /Applications 路径。先识别副本与归属，保留有效开发构建。避免全局重置、清空废纸篓或改动其他提供者 |
| 签名静态检查通过但启动被拒 | 停止重试，查看 AMFI 与系统安全提示。曾有已吊销身份仍列在有效列表中。遇到 `CSSMERR_TP_CERT_REVOKED` 必须换有效身份。网络无法完成 OCSP 时先恢复网络并复核，不跳过检查 |
| 下载的发布包首次打开被拦 | 停止启动并反馈脱敏提示，检查证书是否有效，不要反复重试或修改系统安全设置 |
| 窗口正确但图标陈旧 | 改用新文件名的未缓存样本，单独核对 Thumbnail 注册与输出。不要用预览成功推断缩略图正常 |

## 5. 回归标准

- **交互**　连续切换大小不同的模型，确认旧结果不会覆盖新模型。关闭主程序后再从 Finder 打开一个新文件。
- **资源**　异常文件应返回错误，不崩溃、不写回。材质模型和无材质模型各测一次，记录关联资源是否可读。
- **性能**　固定模型、屏幕、缩放比例和窗口大小。分别记录冷启动至首帧、静止、持续旋转、关闭后的 GPU 活动。记录硬件及采样时长，区分真实 Finder 与离屏测试。
- **基线**　`81fe97f` 是用户验证过的初版。`3935c49` 包含 GPU 调整和登记修复，用户确认 STL 快速查看恢复。Finder GPU 降幅、其他提供者共存和不同 macOS 版本的行为仍需单独测量。

<a id="sculta"></a>
## Sculta 本地开发

专项检查需要固定版本的 WASM。准备脚本获取并校验引擎，无需安装 npm 包。

```sh
bash Scripts/prepare-sculta.sh
SCULTA_WASM="$PWD/.build/sculta-ci/sculta.wasm" sh Tests/check.sh --sculta
```

按[完整开发构建](#development-build)准备清单后，在另一终端运行以下服务。用户在「扩展管理」页下载 Sculta，再用 [Parts.sculta](../Tests/Manual/Sculta/Parts.sculta) 检查两个分离的暖白零件和缩略图。完成后停止服务。

```sh
python3 -m http.server 18765 --bind 127.0.0.1 --directory .build/modules-sculta/download
```

<a id="gltf"></a>
## glTF 本地开发

glTF 专项检查只需当前 Xcode 的 Swift 编译器，无需构建 OCCT。打包与完整开发构建见第 2 节。

```sh
sh Tests/check.sh --gltf
python3 -m http.server 18766 --bind 127.0.0.1 --directory .build/modules-gltf/download
```

第二条命令在服务终端运行。用户安装 glTF 后，用 [Showcase.glb](../Tests/Manual/glTF/Showcase.glb) 检查材质、层级和首段动画。用 [Palette.gltf](../Tests/Manual/glTF/Palette.gltf) 检查外部资源，保留同目录的 Palette.bin 和 Palette.png。无法读取时授权模型所在文件夹，检查「外部资源」列表与撤销授权后的重新加载。用 PaletteEmbedded.gltf 对照内嵌资源。缩略图单独检查，结束后停止服务。

## Scene、Point Cloud 和 G-code 本地下载

完成第 2 节的完整构建后，运行以下服务。服务仅监听本机 18767（Scene）、18768（Point Cloud）、18769（G-code），启动前核对包与清单。用户安装模块后，按[样本索引](../Tests/README.md)检查预览和缩略图。按 Control-C 停止服务。

```sh
python3 Scripts/serve-spatial-modules.py
```
