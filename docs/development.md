# 开发、验证与排障

[项目首页](../README.md) · [当前架构](architecture.md) · [协作约定](../AGENTS.md)

以下命令从仓库根目录执行。仅检查代码时无需系统注册。需要真实 Finder 验收时，在同一台 Mac 上选定一个集成工作树，避免多个应用副本竞争相同的标识。

## 0.1.0 Alpha 3 验收记录

本机开发版已通过签名检查，用户已确认 Finder 预览交互。Mesh、CAD、3MF 回归和 Sculta 专项检查通过。此次完整回归使用已有的 CAD 动态库，本机未重新编译 OCCT。手动样本按格式保存在 [Tests/Manual](../Tests/Manual)，对应的检查项目见[样本说明](../Tests/README.md)。

## 预览交互验收

在 Finder 选中 [Prism.off](../Tests/Manual/Prism.off) 按空格。左下角应显示 X 2 × Y 1.5 × Z 4（原始单位）、8 个三角面和文件大小，下方为 SpaceOrbit。鼠标左拖旋转、右拖平移、滚轮缩放，检查触控板双指滚动和捏合仍按原方式工作。单击右下角立方体的可见面，双击恢复方向。切换左上角三种模式，回到实体时应恢复原材质，切换文件应回到实体模式。

<a id="new-format"></a>
## 新增格式与 Extensions 检查清单

1. 核对 `Core/Catalog.swift`、设置页的扩展搜索与状态、文件后缀及别名。按需模块还需检查 ABI、依赖、安装、校验、卸载和缺失提示。
2. 同步主程序 UTType 和 SpatialPreview、SpatialThumbnail 的支持类型。按需格式由 `Scripts/configure-modules.py` 注入。检查 Xcode 目标、脚本编译范围及 `Tests/check-extensions.py` 的预期类型。
3. 补充正常、异常和手动样本，分别验证预览与缩略图。让普通 CI 和签名候选包都执行相关检查。
4. 核对打包脚本、清单、同标签下载地址、签名归档、Actions 产物和 GitHub Release 附件。更新 README、发布说明和第三方许可说明。

## GitHub Actions：CI 与候选包

项目以 Xcode 26 为兼容基线。两个工作流在 macOS 作业中通过 `Scripts/select-xcode26.sh` 选择运行器上最新的稳定版 Xcode 26，缺少时明确报错。使用更高版本开发时，避免依赖新编译器的类型推断或专有 API。工具链版本与 macOS 14 部署目标分别维护。

- **macOS CI**：PR 和主分支提交运行两个独立检查：Apple Silicon Release 编译（校验 App 内含两个 arm64 Quick Look 扩展），以及自建固定版本 OCCT 后运行 Mesh、CAD、3MF 解析检查，再串行执行 Sculta 专项测试和扩展声明检查。可在 Actions 页面手动重跑。构建作业上传 `SpaceOrbit-arm64-unsigned`，包含 ZIP、摘要和源码提交；它是编译验证用的未签名产物，不用于 Finder 验收或公开分发。
- **OCCT 缓存**：两个工作流共用 `.build/occt/install` 的精确匹配缓存。键包含 runner 架构、Xcode/SDK 和构建工具版本、固定源码校验和所在的构建脚本，以及缓存步骤本身；未命中才编译。PR 和 `main` 各受 GitHub 缓存分支隔离，PR 的结果不会被主分支的签名打包采用。
- **Package signed release candidate**：只在主分支手动运行。先在仓库设置建立 `release-signing` 环境，限制到 `main`，按仓库支持情况加审批；将有效 Apple Development 身份的 PKCS#12（包含私钥及所需证书链）以 Base64 保存到环境 Secret `SPACEORBIT_SIGNING_P12_BASE64`，密码放在 `SPACEORBIT_SIGNING_P12_PASSWORD`。不要把它们提交到 Git 或发到聊天。没有签名身份时只使用普通 CI。

### 自动创建 GitHub Release

在 Actions → [Package signed release candidate](../.github/workflows/signed-candidate.yml) → Run workflow 选择 `main`。输入未使用的 `release_tag`（如 `v0.1.0-alpha.3`），并选择 `release_mode`。普通推送和 PR 不触发签名或发版。

| 模式 | 签名成功后的行为 |
| --- | --- |
| `draft`（默认） | 自动创建预发布草稿并上传五个附件。核对版本说明、提交和附件后，在 Releases 编辑草稿并发布。草稿期间公开模块下载地址尚不可用 |
| `prerelease` | 直接公开预发布版，不设为 Latest。仅在确认可以公开时选择，不等待额外人工确认 |
| `artifact` | 仅保留 Actions 候选包，适合测试签名。不会创建标签或 Release |

签名作业复跑解析检查，签名主程序及两个原生模块，使用相同团队标识打包 Sculta WASM，并核对归档内三个目标的模块清单、下载地址及附件摘要。所有模式均保留 Actions 产物 14 天。独立的 Ubuntu 作业仅在创建 Release 时获得 `contents: write`，不接触签名环境。它核对同次运行的 `COMMIT` 与触发提交、五个非空附件、远端标签和已有 Release（含草稿），使用触发提交作为标签目标。更新 OCCT 时同步核对[发布正文与许可](release-notes.md)中的源码地址、摘要和构建说明。

若创建失败，先查看 Release 草稿、标签及作业日志。权限错误时检查仓库 Actions 写权限和标签规则。上传中断可能留下不完整草稿，核对同次产物后补齐缺失附件。不要覆盖已发布文件或移动旧标签。公开后按下文验证实际下载、Finder 预览与缩略图。

本地与 CI 使用相同的签名脚本，证书来源分别为本机钥匙串和 CI 临时钥匙串。签名检查成功不能证明两者证书相同，也不能替代 Developer ID、公证或 Finder 验收。遇到恶意软件、将损坏电脑、证书异常等提示时停止启动，记录脱敏原文，参阅 [Apple 安全提示说明](https://support.apple.com/zh-cn/102445)。

<a id="manual"></a>
## 用户手动验收

Alpha 3 开发版在「扩展」页搜索模块或后缀，下载后模块从「可下载」移到「已安装」，卸载后移回。「通用」页显示 Finder 使用说明。下方 Alpha 2 发布版步骤沿用旧版按钮名称。

日常验证只做与改动相关的步骤。已有可用版本时直接从第 3 步开始。下列完整流程适用于验证 GitHub Releases 下载和 CAD / 3MF 重装。

1. 打开 [Alpha 2 发布页](https://github.com/UpKiry/SpaceOrbit/releases/tag/v0.1.0-alpha.2)，下载应用 ZIP。关闭旧预览并退出 SpaceOrbit。开发机只保留仓库下 `.build/Development/SpaceOrbit.app` 这一份，将解压出的应用替换到此处再打开。已有发布版时跳过替换。未公证的发布包首次打开若被系统拦截，到「系统设置 → 隐私与安全性」点「仍要打开」；若出现其他安全警告，停止并记录提示原文。
2. 在「按需安装」找到 CAD。仅测试重装时，点「卸载」，确认按钮变为「下载安装」。点「下载安装」，等待出现「已安装」和「卸载」。无需手动下载 CAD.orbit 或启动本地服务。
3. 按 ⌘Q 退出主程序。在 Finder 打开仓库的 [手动样本](../Tests/Manual) 文件夹，选中 `ColoredAssembly.step`，按空格。应看到四个不同颜色的箱体。拖动旋转、捏合缩放，再按空格关闭。检查其他格式时换成 `Box.igs` 或 `Box.brep`。
4. 在 Finder 按 ⌘1 切到图标视图，按 ⌘J 确认启用「显示图标预览」。用新命名的样本副本避开旧缓存。应显示居中的模型缩略图。
5. 正常时回复「通过」即可。异常时说明卡在哪一步、文件后缀和实际现象，例如「第 4 步，IGS 空格正常，图标空白」。无需默认提供截图或完整日志。

**Alpha 1 验收记录**　用户在本机重装后手动确认可用。此结果仅覆盖当前 Mac，其他设备的首次安装与系统信任仍待验证。

**自建 OCCT 14.0 模块验收记录**　用户在本机 macOS 27.3 按第 2–4 步手动确认下载安装、空格预览与缩略图通过；低于 macOS 27 的系统与其他 Mac 仍待验证。

**Alpha 2 开发检查**　`sh Tests/check.sh` 通过：3MF 颜色、单位、组件、production 路径、切片工程、多盘平铺和异常输入；彩色 STEP 装配与面级颜色；无颜色 STEP、IGES、BREP 回归。检查先在 `.build/Frameworks` 构建 CAD 与 3MF 模块，再由 `ORBIT_CHECKS` 加载，3MF 解析代码不在扩展可执行文件中。

**Alpha 2 验收记录**　用户在本机 macOS 27.3 确认：3MF 与 CAD 均可在「按需安装」中独立下载和卸载；3MF 卸载后 Finder 预览提示「请在 SpaceOrbit 中安装 3MF 模块。」且缩略图不出图，重新安装后恢复；3MF 多盘与耗材颜色、彩色 STEP 装配与面级颜色的空格预览和缩略图正常。此结果仅覆盖当前 Mac，其他 macOS 版本仍待验证。

### Alpha 2：3MF 与 CAD 颜色手动验收

3MF 和 CAD 都是按需模块。先按[独立模块验证](#cad)生成清单并构建（同时设置 `CAD_CATALOG` 与 `THREEMF_CATALOG`），再启动两个本地下载服务。主程序「扩展」页应同时列出 CAD 与 3MF，可分别下载和卸载。

1. 3MF 下载与卸载：在「扩展」点 3MF 的「下载」，等它显示「已安装」并出现「卸载」；按 ⌘Q 退出主程序。在 Finder 选中 [ThreeMFMultiPlate.3mf](../Tests/Manual/ThreeMFMultiPlate.3mf) 按空格：四个方块分两盘，第一盘在左（红、蓝），第二盘在右（绿、红），两盘相隔较远。拖动旋转核对位置；按 ⌘1 用新命名副本检查缩略图。再回主程序点 3MF 的「卸载」，确认按钮变回「下载」；用新命名 3MF 样本按空格应显示「请在 SpaceOrbit 中安装 3MF 模块。」，缩略图不应出图。重新「下载」后恢复。
2. 颜色与布局：选中 [ThreeMFColors.3mf](../Tests/Fixtures/3MF/ThreeMFColors.3mf)：方形的对角两半分别为绿色和黄色。选中 [ThreeMFPaint.3mf](../Tests/Fixtures/3MF/ThreeMFPaint.3mf)：一排四个三角依次为绿、红、绿、蓝。已安装 CAD 后，选中 [ColoredAssembly.step](../Tests/Manual/ColoredAssembly.step)：四个箱体中红色与蓝色是同一原型的两个实例，位置沿 X 相隔 20；另有绿色零件和默认米白零件。[FaceColor.step](../Tests/Fixtures/CAD/FaceColor.step) 的顶面红色、−X 面蓝色、其余绿色。
3. 正常时回复「通过」；异常时说明步骤、文件、实际现象。验收完成后，在服务终端按 Control-C 停止两个下载服务。

## 1. 不启动应用的检查

先按 [README](../README.md) 准备依赖。[build-occt.sh](../Scripts/build-occt.sh) 用固定校验和的 OCCT 7.9.3 源码按 macOS 14.0 自建精简库，关闭 OpenGL 可视化与 Draw 模块，不启用 TBB 和 FreeType，默认安装到 `.build/occt/install`；已有兼容产物可用 `OCCT_PREFIX` 指定。[build-cad.py](../Scripts/build-cad.py) 编译原生桥接库，将依赖复制到输出目录，改为相对路径并重新签名，并拒绝最低系统版本高于 14.0 的动态库。[build-threemf.py](../Scripts/build-threemf.py) 把 3MF 解析器和 C 桥接编译为 `libOrbitThreeMF.dylib`，同样限制 macOS 14.0 并用同一签名身份。检查用临时签名，开发包用同一开发身份。默认 plist 和默认脚本构建只含 Mesh；只有设置 `CAD_CATALOG` / `THREEMF_CATALOG` / `SCULTA_CATALOG` 才声明并启用相应可选模块。发布前需另行核对各依赖的许可、架构与最低系统版本。

```sh
xcodebuild -version
swiftc --version
bash -n Scripts/build-local.sh
bash -n Scripts/build-occt.sh
bash -n Scripts/package-threemf.sh
sh -n Tests/check.sh
plutil -lint Config/*.plist Config/*.entitlements SpaceOrbit.xcodeproj/project.pbxproj
sh Tests/check.sh
git diff --check
```

[检查程序](../Tests/Checks/Checks.swift)在临时目录生成文本和二进制 STL、OBJ、PLY、OFF，检查几何、无效输入、模块映射，以及预览和缩略图的环境遮蔽差异。另以 Open CASCADE 生成的 10 × 20 × 30 长方体检查 STEP、STP、IGES、IGS、BREP 在两种场景中的面数、损坏与超限文件。另有 `Tests/Fixtures/3MF/` 与彩色 STEP 样本：检查 3MF 的颜色、单位、组件变换、production 路径、切片耗材映射、多盘平铺以及损坏、循环、超限输入；检查 STEP 实例色、面级颜色和无颜色回归。检查会先在 `.build/Frameworks` 生成 CAD 与 3MF 模块库；检查程序通过 `ORBIT_CHECKS` 从该目录加载，覆盖 Core、Spatial 与两个模块的实际 ABI，不覆盖 SwiftUI、扩展注册或 Finder。受限环境下 OBJ、PLY 可能走备用路径，涉及材质时还应在正常图形会话中验证。

仅修改 3MF 模块时，可先运行 `sh Tests/check.sh --3mf`，无需构建 OCCT。测试通过系统自带的 `/usr/bin/zip` 在临时目录生成混合单位、同编号色板、耗材空位和大网格样本。性能回归检查比较 8 千和 6.4 万个三角面的解码 CPU 时间，输入扩大 8 倍时耗时应低于原来的 24 倍。计时包含模块调用与网格回传，排除生成样本和 Finder 渲染。完整检查仍运行 `sh Tests/check.sh`。

## 2. 更新唯一的开发构建

需要完整 Xcode、有效的 Apple Development 身份和在线证书检查。先关闭模型预览并退出旧版 SpaceOrbit，确认当前工作树没有并发构建。

```sh
bash Scripts/build-local.sh
```

[脚本](../Scripts/build-local.sh)按当前 Mac 架构构建，先签两个扩展，再签宿主。每次签名后校验证书吊销状态，完整校验通过才替换 `.build/Development/SpaceOrbit.app`。临时目录随脚本退出清理。替换后脚本通过 `open -g` 打开宿主，在约 10 秒内轮询两个扩展路径。默认构建只含 Mesh；要启用可选模块，先按下一节打包，再用 `CAD_CATALOG=…` / `THREEMF_CATALOG=…` 运行本脚本，清单会由配置脚本写入 `OrbitModules`。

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

发布开发预览时，将同一标签下的 GitHub Releases 下载 URL 传给各打包脚本。应用和模块必须使用同一份清单。将主程序和对应模块（`CAD.orbit`、`3MF.orbit`、`Sculta.orbit`）发布在同一标签下。已发布标签不要覆盖应用和模块。

**发布附件包括主程序 ZIP、三个模块和含 LICENSE 的 Sculta 源码归档。** GitHub 会在附件下显示 SHA-256，无需上传 `SHA256SUMS`。保留应用内的模块完整性校验。OCCT 源码、许可和构建说明不单独上传。在正文中链接与构建版本及摘要一致的 OCCT 上游源码包，用 `<details>` 折叠展示第三方许可和构建说明。

Sculta 使用 npm 的固定版本，校验压缩包和 WASM 摘要。发布时还要核对相同 gitHead 的源码摘要，并将 `.build/sculta-ci/source.tar.gz` 作为 `sculta-3d-0.4.6-source.tar.gz` 附上。以下命令只生成压缩包，不替换或启动已有开发副本。

```sh
tag=v0.1.0-alpha.3
bash Scripts/package-cad.sh "https://github.com/UpKiry/SpaceOrbit/releases/download/$tag/CAD.orbit"
bash Scripts/package-threemf.sh "https://github.com/UpKiry/SpaceOrbit/releases/download/$tag/3MF.orbit"
bash Scripts/prepare-sculta.sh --source
team=$(/usr/libexec/PlistBuddy -c 'Print :team' .build/modules-cad/CAD.plist)
python3 Scripts/package-sculta.py .build/sculta-ci/sculta.wasm "$team" "https://github.com/UpKiry/SpaceOrbit/releases/download/$tag/Sculta.orbit"
SCULTA_CATALOG=.build/modules-sculta/Sculta.plist CAD_CATALOG=.build/modules-cad/CAD.plist THREEMF_CATALOG=.build/modules-3mf/3MF.plist ORBIT_ARCHIVE=".build/SpaceOrbit-$tag-arm64.zip" bash Scripts/build-local.sh
```

当前发布使用有效的 Apple Development 证书签名，未经 Developer ID 签名或公证。下载后的首次打开会被系统拦截，README 与发布说明应引导用户到「系统设置 → 隐私与安全性」点「仍要打开」；不要教用户删除隔离属性或关闭系统安全设置。Apple Development 证书一年有效，当前签名也没有安全时间戳：证书到期（本轮有效证书至 2027-12-17）或被吊销后旧包会验签失败，必须在到期前用有效证书重签并重新发布。若将来具备付费会员，正式分发仍应改用 Developer ID 签名和公证，并在干净的 Mac 上验证下载、扩展加载及实际预览。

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
| 下载的发布包首次打开被拦 | 在「系统设置 → 隐私与安全性」点「仍要打开」。若提示证书吊销、签名无效或文件已损坏，停止启动并反馈，不要反复重试或修改系统安全设置 |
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

1. 打开[手动样本目录](../Tests/Manual)，找到 `Parts.sculta`。
2. 在 Finder 选中文件按空格，检查两个分离的暖白长方体，可旋转缩放。关闭后在图标视图单独检查缩略图。失败时记录是哪条路径、是否有模块提示及系统报错。
