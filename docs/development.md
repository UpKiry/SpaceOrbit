# 开发、验证与排障

[项目首页](../README.md) · [当前架构](architecture.md) · [协作约定](../AGENTS.md)

以下命令从仓库根目录执行。仅检查代码时无需系统注册。需要真实 Finder 验收时，在同一台 Mac 上选定一个集成工作树，避免多个应用副本竞争相同的标识。

[发布流程与附件限制](distribution.md) · [手动样本与预期结果](../Tests/README.md)

## 预览交互验收

在 Finder 选中 [Prism.off](../Tests/Manual/Mesh/Prism.off) 按空格。左下角应显示 X 2 × Y 1.5 × Z 4（原始单位）、8 个三角面和文件大小，下方为 SpaceOrbit。鼠标左拖旋转、右拖平移、滚轮缩放，检查触控板双指滚动和捏合仍按原方式工作。单击右下角立方体的可见面，双击恢复方向。切换左上角三种模式，回到实体时应恢复原材质，切换文件应回到实体模式。

<a id="new-format"></a>
## 新增格式与 Extensions 检查清单

1. 核对 `Sources/Shared/Core/Catalog.swift`、设置页的扩展搜索与状态、文件后缀及别名。按需模块还需检查 ABI、依赖、安装、校验、卸载和缺失提示。
2. 同步主程序 UTType 和 SpatialPreview、SpatialThumbnail 的支持类型。按需格式由 `Scripts/configure-modules.py` 注入。检查 Xcode 目标、脚本编译范围及 `Tests/check-extensions.py` 的预期类型。
3. 补充正常、异常和手动样本，分别验证预览与缩略图。让普通 CI 和签名候选包都执行相关检查。
4. 核对打包脚本、清单、同标签下载地址、签名归档、Actions 产物和 GitHub Release 附件。更新 README、发布说明和第三方许可说明。

<a id="manual"></a>
## 用户手动验收

1. 使用本次指定的开发版或[当前预发布版](../README.md)，只保留一个开发副本。遇到安全警告停止启动，反馈提示原文。
2. 在「扩展」搜索目标格式，下载并确认模块移到「已安装」。内置 Mesh 跳过此步。退出主程序后打开 [Tests/Manual](../Tests/Manual)，进入对应模块的子目录。
3. 选中对应样本，按空格检查预览，在 Finder 图标视图单独检查缩略图。Sculta 使用 `Parts.sculta`。仅在验证卸载时移除模块，确认预览提示并检查缩略图，再按需恢复。

### 本地服务下的 3MF 与 CAD 颜色验收

3MF 和 CAD 都是按需模块。先按[独立模块验证](#cad)生成清单并构建（同时设置 `CAD_CATALOG` 与 `THREEMF_CATALOG`），再启动两个本地下载服务。主程序「扩展」页应同时列出 CAD 与 3MF，可分别下载和卸载。

1. 3MF 下载与卸载：在「扩展」点 3MF 的「下载」，等它显示「已安装」并出现「卸载」；按 ⌘Q 退出主程序。在 Finder 选中 [ThreeMFMultiPlate.3mf](../Tests/Manual/3MF/ThreeMFMultiPlate.3mf) 按空格：四个方块分两盘，第一盘在左（红、蓝），第二盘在右（绿、红），两盘相隔较远。拖动旋转核对位置；按 ⌘1 用新命名副本检查缩略图。再回主程序点 3MF 的「卸载」，确认按钮变回「下载」；用新命名 3MF 样本按空格应显示「请在 SpaceOrbit 中安装 3MF 模块。」，缩略图不应出图。重新「下载」后恢复。
2. 颜色与布局：选中 [ThreeMFColors.3mf](../Tests/Fixtures/3MF/ThreeMFColors.3mf)：方形的对角两半分别为绿色和黄色。选中 [ThreeMFPaint.3mf](../Tests/Fixtures/3MF/ThreeMFPaint.3mf)：一排四个三角依次为绿、红、绿、蓝。已安装 CAD 后，选中 [ColoredAssembly.step](../Tests/Manual/CAD/ColoredAssembly.step)：四个箱体中红色与蓝色是同一原型的两个实例，位置沿 X 相隔 20；另有绿色零件和默认米白零件。[FaceColor.step](../Tests/Fixtures/CAD/FaceColor.step) 的顶面红色、−X 面蓝色、其余绿色。
3. 正常时回复「通过」；异常时说明步骤、文件、实际现象。验收完成后，在服务终端按 Control-C 停止两个下载服务。

## 1. 不启动应用的检查

先按 [README](../README.md) 准备依赖。[build-occt.sh](../Scripts/build-occt.sh) 用固定校验和的 OCCT 7.9.3 源码按 macOS 14.0 自建精简库，关闭 OpenGL 可视化与 Draw 模块，不启用 TBB 和 FreeType，默认安装到 `.build/occt/install`；已有兼容产物可用 `OCCT_PREFIX` 指定。[build-cad.py](../Scripts/build-cad.py) 编译原生桥接库，将依赖复制到输出目录，改为相对路径并重新签名，并拒绝最低系统版本高于 14.0 的动态库。[build-threemf.py](../Scripts/build-threemf.py) 把 3MF 解析器和 C 桥接编译为 `libOrbitThreeMF.dylib`，同样限制 macOS 14.0 并用同一签名身份。检查用临时签名，开发包用同一开发身份。原始 plist 和未传入模块清单的脚本构建只含 Mesh；只有设置 `CAD_CATALOG` / `THREEMF_CATALOG` / `SCULTA_CATALOG` / `GLTF_CATALOG` 才声明并启用相应可选模块。发布前需另行核对各依赖的许可、架构与最低系统版本。

```sh
xcodebuild -version
swiftc --version
bash -n Scripts/build-local.sh
bash -n Scripts/build-occt.sh
bash -n Scripts/package-threemf.sh
bash -n Scripts/package-gltf.sh
sh -n Tests/check.sh
plutil -lint Config/*.plist Config/*.entitlements SpaceOrbit.xcodeproj/project.pbxproj
sh Tests/check.sh
git diff --check
```

[检查程序](../Tests/Checks/Checks.swift)在临时目录生成文本和二进制 STL、OBJ、PLY、OFF，检查几何、无效输入、模块映射，以及预览和缩略图的环境遮蔽差异。另以 Open CASCADE 生成的 10 × 20 × 30 长方体检查 STEP、STP、IGES、IGS、BREP 在两种场景中的面数、损坏与超限文件。另有 `Tests/Fixtures/3MF/` 与彩色 STEP 样本：检查 3MF 的颜色、单位、组件变换、production 路径、切片耗材映射、多盘平铺以及损坏、循环、超限输入；检查 STEP 实例色、面级颜色和无颜色回归。检查会先在 `.build/Frameworks` 生成 CAD 与 3MF 模块库；检查程序通过 `ORBIT_CHECKS` 从该目录加载，覆盖 Core、Spatial 与两个模块的实际 ABI，不覆盖 SwiftUI、扩展注册或 Finder。受限环境下 OBJ、PLY 可能走备用路径，涉及材质时还应在正常图形会话中验证。

仅修改 3MF 模块时，可先运行 `sh Tests/check.sh --3mf`，无需构建 OCCT。测试通过系统自带的 `/usr/bin/zip` 在临时目录生成混合单位、同编号色板、耗材空位和大网格样本。性能回归检查比较 8 千和 6.4 万个三角面的解码 CPU 时间，输入扩大 8 倍时耗时应低于原来的 24 倍。计时包含模块调用与网格回传，排除生成样本和 Finder 渲染。完整检查仍运行 `sh Tests/check.sh`。

`sh Tests/check.sh --gltf` 无需构建 OCCT 与 3MF 库，只编译 glTF 模块库后运行模块完整性检查与 glTF 专项检查：路由、层级、材质、动画、蒙皮、形变、外部资源与无效输入，并直接读取 [Showcase.glb](../Tests/Manual/glTF/Showcase.glb) 与 [Palette.gltf](../Tests/Manual/glTF/Palette.gltf)。完整检查 `sh Tests/check.sh` 同样包含 glTF 专项检查。

## 2. 更新唯一的开发构建

需要完整 Xcode、有效的 Apple Development 身份和在线证书检查。先关闭模型预览并退出旧版 SpaceOrbit，确认当前工作树没有并发构建。

本地开发默认带上全部可用官方模块。先准备配套的清单和下载包，即使只改一个模块也要传入其他可用清单。下例使用各打包脚本的标准输出路径，使用其他目录时按实际路径调整。缺项时说明原因。仅在用户明确要求时使用后文的单模块构建示例。模块安装及应用和 Finder 的手动验收由用户负责。

```sh
CAD_CATALOG=.build/modules-cad/CAD.plist \
THREEMF_CATALOG=.build/modules-3mf/3MF.plist \
SCULTA_CATALOG=.build/modules-sculta/Sculta.plist \
GLTF_CATALOG=.build/modules-gltf/glTF.plist bash Scripts/build-local.sh
```

构建后核对主程序与两个扩展的可选模块清单。以下检查假设当前四个模块均可用，Mesh 内置。

```sh
python3 - <<'PY'
from pathlib import Path
import plistlib

app = Path(".build/Development/SpaceOrbit.app")
expected = {"CAD", "3MF", "Sculta", "glTF"}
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
- Xcode Debug 和 Release 与脚本共用输出路径。Xcode Build 只构建 Mesh，不注入模块清单，也不执行这段脚本的证书和登记检查。日常 Finder 验收使用上述脚本。
- 开发环境不复制到 /Applications，也不从其他工作树打开同一 Bundle ID 的应用。脚本在后台打开管理窗口，不会替用户启用扩展。

<a id="cad"></a>
## 独立模块验证（CAD 与 3MF，开发环境）

下列命令用于搭建本地下载环境。已安装 GitHub 版的用户按[手动验收](#manual)操作即可。首次打包 CAD 前先运行 `bash Scripts/build-occt.sh`；3MF 模块只需当前 Xcode 的 Swift 编译器。

在同一工作树运行以下命令。使用同一个签名身份，退出旧应用并关闭预览。每次重新打包可能改变摘要，应使用配套清单构建。

```sh
bash Scripts/package-cad.sh
bash Scripts/package-threemf.sh
CAD_CATALOG=.build/modules-cad/CAD.plist THREEMF_CATALOG=.build/modules-3mf/3MF.plist bash Scripts/build-local.sh
python3 -m http.server 18763 --bind 127.0.0.1 --directory .build/modules-cad/download
python3 -m http.server 18764 --bind 127.0.0.1 --directory .build/modules-3mf/download
```

1. 未安装时，选取未缓存的 CAD 或 3MF 样本，空格预览应提示「请在 SpaceOrbit 中安装 … 模块」。主程序「扩展」同时列出两个模块；点击相应「下载」，确认对应本地服务收到一次 GET，模块移至「已安装」。退出主程序，在服务终端按 Control-C 停止下载服务。
2. 用新文件名分别检查各模块的空格预览和缩略图：CAD 五种后缀，3MF 的颜色、多盘和切片工程样本。首次映射签名库可能需要等待。在预览打开时执行下列命令，第一条应无输出，第二条应显示两个进程映射同一路径的模块库（路径与 inode）。进程退出后需重新触发请求。
3. 在主程序卸载任一模块，确认按钮变回「下载」；用新命名的对应类型样本按空格应显示安装提示，缩略图无结果。重新安装需重新启动对应的下载服务。独立检查通过编译标志加载 `.build/Frameworks` 的测试库，无法替代实际下载验收。

```sh
find .build/Development/SpaceOrbit.app -name '*.dylib'
lsof -n -c SpatialPreview -c SpatialThumbnail | grep -E 'libOrbitCAD|libOrbitThreeMF'
```

本地模拟发布打包时，使用同一标签生成各模块清单。以下命令不会替换或启动开发副本。公开发布按[发布流程](distribution.md)执行。

```sh
tag=v0.1.0-alpha.4
bash Scripts/package-gltf.sh "https://github.com/UpKiry/SpaceOrbit/releases/download/$tag/glTF.orbit"
bash Scripts/package-cad.sh "https://github.com/UpKiry/SpaceOrbit/releases/download/$tag/CAD.orbit"
bash Scripts/package-threemf.sh "https://github.com/UpKiry/SpaceOrbit/releases/download/$tag/3MF.orbit"
bash Scripts/prepare-sculta.sh --source
team=$(/usr/libexec/PlistBuddy -c 'Print :team' .build/modules-cad/CAD.plist)
python3 Scripts/package-sculta.py .build/sculta-ci/sculta.wasm "$team" "https://github.com/UpKiry/SpaceOrbit/releases/download/$tag/Sculta.orbit"
SCULTA_CATALOG=.build/modules-sculta/Sculta.plist CAD_CATALOG=.build/modules-cad/CAD.plist THREEMF_CATALOG=.build/modules-3mf/3MF.plist GLTF_CATALOG=.build/modules-gltf/glTF.plist ORBIT_ARCHIVE=".build/SpaceOrbit-$tag-arm64.zip" bash Scripts/build-local.sh
```


## 3. 确认系统实际使用的版本

```sh
app="$PWD/.build/Development/SpaceOrbit.app"
codesign --verify --deep --strict --verbose=2 "$app"
pluginkit -m -A -D -v | grep -F 'dev.spaceorbit.app.'
```

检查两条路径都位于当前工作树的 `SpaceOrbit.app/Contents/PlugIns/` 下。

| 扩展标识 | 期望包名 | 如何验收 |
| --- | --- | --- |
| `dev.spaceorbit.app.SpatialPreview` | `SpatialPreview.appex` | 新建或选取未缓存的 STL 和已安装的 CAD / 3MF 格式，按空格检查几何、旋转、缩放和关闭 |
| `dev.spaceorbit.app.SpatialThumbnail` | `SpatialThumbnail.appex` | Finder 图标视图开启图标预览，查看未缓存样本的缩略图 |

单个 SpaceOrbit 行下出现两个「快速查看」符合设计。系统登记只说明能发现扩展。若要确认 STL 请求的处理者，可在预览打开时对照进程路径。

```sh
pgrep -fl 'SpatialPreview.appex/Contents/MacOS/SpatialPreview'
```

已有进程可能在请求后驻留。结合新样本、请求前后进程变化及实际画面判断。单独诊断时可运行 `qlmanage -p "/path/to/model.stl"`，将路径换成本地样本，关闭窗口结束。此命令不覆盖 Finder 缩略图验收。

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

使用本地已有的 sculta-3d 0.4.6。专项检查使用独立测试目录，不需要 CAD 或开发签名。以下打包示例从已有开发版读取团队编号，须与本轮开发签名一致。

```sh
export SCULTA_WASM="$(npm root -g)/sculta-3d/wasm/sculta.wasm"
sh Tests/check.sh --sculta
team=$(codesign -dv .build/Development/SpaceOrbit.app 2>&1 | sed -n 's/^TeamIdentifier=//p')
python3 Scripts/package-sculta.py "$SCULTA_WASM" "$team"
SCULTA_CATALOG="$PWD/.build/modules-sculta/Sculta.plist" bash Scripts/build-local.sh
```

最后一条命令会替换并打开开发版。下载时用另一终端运行 `python3 -m http.server 18765 --bind 127.0.0.1 --directory .build/modules-sculta/download`。在「扩展」下载 Sculta 后关闭服务。该包仅供本地测试。

1. 打开[手动样本目录](../Tests/Manual/Sculta)，找到 `Parts.sculta`。
2. 在 Finder 选中文件按空格，检查两个分离的暖白长方体，可旋转缩放。关闭后在图标视图单独检查缩略图。失败时记录是哪条路径、是否有模块提示及系统报错。

<a id="gltf"></a>
## glTF 本地开发

glTF 模块只需当前 Xcode 的 Swift 编译器，不需要 OCCT。[build-gltf.py](../Scripts/build-gltf.py) 把 [Modules/GLTF/](../Modules/GLTF) 下的源码与 [Mesh.swift](../Sources/Shared/Spatial/Mesh.swift) 编译为 `libOrbitGLTF.dylib`，检查用临时签名，打包用与本轮开发签名一致的身份。以下命令在同一工作树运行，使用同一个签名身份，退出旧应用并关闭预览。

```sh
sh Tests/check.sh --gltf
bash Scripts/package-gltf.sh
GLTF_CATALOG="$PWD/.build/modules-gltf/glTF.plist" bash Scripts/build-local.sh
python3 -m http.server 18766 --bind 127.0.0.1 --directory .build/modules-gltf/download
```

第三条命令会替换并打开开发版，下载服务需在另一终端运行。打包产物为 `.build/modules-gltf/glTF.plist` 与 `.build/modules-gltf/download/glTF.orbit`，默认下载地址是 `http://127.0.0.1:18766/glTF.orbit`；`package-gltf.py` 只接受该地址或以 `/glTF.orbit` 结尾的 Release 下载地址，例如 `bash Scripts/package-gltf.sh "https://github.com/UpKiry/SpaceOrbit/releases/download/$tag/glTF.orbit"`。

glTF ABI 2 需要重新安装匹配的模块。单独选择 .bin 不会预览模型。若外部资源被拒绝，点击「授权模型所在文件夹…」，选择 `Manual/glTF`，确认方片贴图显示。关闭后重开模型，检查是否复用授权。用 PaletteEmbedded.gltf 对照检查同一模型的内嵌版。本轮需使用带 ResourceListing 的新版 glTF 模块。选择器应默认打开模型目录，切换位置后可点「定位到模型目录」返回。左下角点「外部资源」应列出 Palette.bin 和 Palette.png。点击「撤销此文件夹的授权」后应重新加载，若系统仍允许直接读取，则菜单应显示未保存授权，否则应重新提示授权。内嵌版不应列出外部文件。

1. 未安装时，选取未缓存的 glTF 样本按空格，预览应提示「请在 SpaceOrbit 中安装 glTF 模块。」
2. 在「扩展」下载 glTF，确认模块移到「已安装」，按 Control-C 停止下载服务。
3. 选中 [Showcase.glb](../Tests/Manual/glTF/Showcase.glb) 按空格，检查层级、材质、透明与遮罩、蒙皮、静态形变、首个 Spin 片段（仅 Spinner 运动）、线、点和灯光；再选中 [Palette.gltf](../Tests/Manual/glTF/Palette.gltf)（需与同目录的 `Palette.bin`、`Palette.png` 一起使用）检查外部缓冲区与贴图变换。关闭后在图标视图单独检查缩略图。失败时记录是哪条路径、是否有模块提示及系统报错。


## Scene、Point Cloud 和 G-code 本地下载

先使用同一 Apple Development 身份执行 `bash Scripts/package-scene.sh`、`bash Scripts/package-pointcloud.sh` 和 `bash Scripts/package-gcode.sh`。准备上文四个已有模块的清单，构建时同时传入全部七份清单。

```sh
CAD_CATALOG=.build/modules-cad/CAD.plist \
THREEMF_CATALOG=.build/modules-3mf/3MF.plist \
SCULTA_CATALOG=.build/modules-sculta/Sculta.plist \
GLTF_CATALOG=.build/modules-gltf/glTF.plist \
SCENE_CATALOG=.build/modules-scene/Scene.plist \
POINTCLOUD_CATALOG=.build/modules-pointcloud/PointCloud.plist \
GCODE_CATALOG=.build/modules-gcode/GCode.plist bash Scripts/build-local.sh
```

启动下载服务只需一条命令。

```sh
python3 Scripts/serve-spatial-modules.py
```

服务仅监听 127.0.0.1 的 18767（Scene）、18768（Point Cloud）、18769（G-code），仅提供对应的三个 .orbit 文件。启动前核对清单大小、摘要和地址。在主程序「扩展」页下载模块，完成后在终端按 Control-C 停止服务。模块安装和 Finder 验收由用户执行。
