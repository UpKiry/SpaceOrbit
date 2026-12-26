# 发布流程

[协作约定](../AGENTS.md) · [开发与验证](development.md) · [本次发布正文](release-notes.md) · [版本规范](versioning.md) · [第三方许可](third-party-notices.md)

## 允许上传的文件

草稿、预发布和正式版统一执行。每个标签只上传一个 `SpaceOrbit-<tag>-arm64.zip` 和本版官方扩展。当前扩展为 `CAD.orbit`、`3MF.orbit`、`Sculta.orbit`、`glTF.orbit`、`Scene.orbit`、`PointCloud.orbit`、`GCode.orbit`。Mesh 已内置。主程序包内随附 LICENSE、NOTICE 和第三方许可材料。第三方组件继续遵守各自许可。

- 禁止整目录上传。源码归档、单独的许可文件、摘要、清单、COMMIT 和调试产物均不得作为附件。GitHub 自动显示的两项 Source code 不计入上传清单。
- 发布正文只列本次 SpaceOrbit 的新增、改进、修复和不兼容变化。不得放其他项目的信息、源码或许可全文。第三方许可与固定版本源码链接维护在[第三方许可](third-party-notices.md)，随主程序提供。Sculta 的链接须与 `Scripts/prepare-sculta.sh --source` 校验的 gitHead 和摘要一致，源码归档不作为附件。
- 按[版本规范](versioning.md)同步标签、三个目标的版本及构建号。候选包作业检查正文标题和版本一致。
- 新增模块按[格式清单](development.md#new-format)更新打包、上传参数和 `Tests/Scripts/check-extensions.py` 的模块表。发布作业用 `--assets` 校验即将传给 gh 的完整列表，多传、漏传、重复或空文件都会中止发布。

## GitHub Actions：CI 与候选包

项目以 Xcode 26 为兼容基线。两个工作流在 macOS 作业中通过 `Scripts/select-xcode26.sh` 选择运行器上最新的稳定版 Xcode 26，缺少时明确报错。使用更高版本开发时，避免依赖新编译器的类型推断或专有 API。工具链版本与 macOS 14 部署目标分别维护。

- **共同预检**。两个工作流先在 Ubuntu 运行 [actionlint、脚本和版本检查](../.github/actions/validate/action.yml)，并离线演练发布。候选包还会在进入签名环境前核对分支、输入标签和远端标签。配置分支保护时应包含 `Workflow, script and release checks`，预检失败会跳过后续作业。
- **[macOS CI](../.github/workflows/macos-ci.yml)**。针对主分支的 PR 和推送，只有根目录 README、AGENTS、Tests/README 和 Docs 下普通 Markdown 的变更可以跳过两个 macOS 作业。随包的 `Docs/third-party-notices.md`、图形资源、脚本和代码仍执行完整检查。手动运行或无法确定比较基准时也执行完整检查。
- **并行验证**。一个作业用 [Xcode 检查脚本](../Tests/Scripts/check-xcode.py)核对 Debug 和 Release 下开发版与未签名检查包的标识、显示名和输出路径。随后在临时目录编译 arm64 Release，核对主程序和两个扩展的 `dev.spaceorbit.verification` 系列标识、架构、最低系统版本和随包资源，确保未注入模块清单或模块组。上传的 `SpaceOrbit-arm64-unsigned` 仅供编译验证。另一个作业用[共享检查](../.github/actions/check-parsers/action.yml)运行 Mesh 和七个官方模块的解析测试，并验证开发版和发布版的扩展标识。Sculta 与其他格式共用一次 Swift 测试编译。
- **依赖缓存**。OCCT 安装目录与 Assimp 源码归档、静态库及生成头文件分别缓存。键包含系统、架构、Xcode、SDK、CMake、Ninja 和对应构建脚本的摘要。命中时仍校验 Assimp 源码摘要，重新编译 Scene 桥接代码并运行样本测试。签名作业只能使用主分支可见的缓存，不复用 PR 的产物。
- **Package signed release candidate**：只在主分支手动运行。先在仓库设置建立 `release-signing` 环境，限制到 `main`，按仓库支持情况加审批；将有效 Apple Development 身份的 PKCS#12（包含私钥及所需证书链）以 Base64 保存到环境 Secret `SPACEORBIT_SIGNING_P12_BASE64`，密码放在 `SPACEORBIT_SIGNING_P12_PASSWORD`。不要把它们提交到 Git 或发到聊天。没有签名身份时只使用普通 CI。

### 自动创建 GitHub Release

在 Actions → [Package signed release candidate](../.github/workflows/signed-candidate.yml) → Run workflow 选择 `main`。输入未使用的 `release_tag`，并选择 `release_mode`。普通推送和 PR 不触发签名或发版。

| 模式 | 签名成功后的行为 |
| --- | --- |
| `draft`（默认） | 自动创建预发布草稿并上传允许的附件。核对版本说明、提交和附件后，在 Releases 编辑草稿并发布。草稿期间公开模块下载地址尚不可用 |
| 正式 Beta | 使用 `draft` 生成候选草稿。经用户明确授权并核对附件后，取消草稿与预发布标记，设为 Latest。发布后再次核对附件名称、大小与清单摘要 |
| `prerelease` | 先创建草稿，校验通过后自动公开为预发布版，不设为 Latest。仅在确认可以公开时选择 |
| `artifact` | 仅保留 Actions 候选包，适合测试签名。不会创建标签或 Release |

签名作业复跑解析检查，额外验证 Sculta 源码归档。签名主程序和六个原生模块后，用同一团队标识打包 Sculta WASM，核对三个目标的模块清单、下载地址及附件摘要。Actions 候选包按标签和运行尝试次数命名，保留 14 天。更新 OCCT 时同步核对[第三方许可](third-party-notices.md)中的源码地址、摘要和构建说明。

仅独立的 Ubuntu 发布作业获得 `contents: write`，不接触签名环境。它按签名作业返回的产物 ID 下载并校验摘要。[发布脚本](../Scripts/create-release.sh)核对 `COMMIT`、附件白名单和远端冲突，按触发提交创建预发布草稿。[附件检查](../Tests/Scripts/check-release-assets.py)逐项比对 GitHub 返回的标签、目标提交、可见性、附件名、完成状态、大小及 SHA-256。草稿校验失败时停止公开。选择 `prerelease` 时，公开后再核对一次并检查实际标签指向。若这一步失败，版本可能已公开，先检查远端状态。

若创建失败，先查看 Release 草稿、标签及作业日志。权限错误时检查仓库 Actions 写权限和标签规则。上传中断可能留下不完整草稿，核对同次产物后补齐缺失附件。不要覆盖已发布文件或移动旧标签。

签名作业通过 `ORBIT_ARCHIVE` 生成发布归档，保留 `dev.spaceorbit.app` 及其两个扩展标识和原发布 App Group。正式版只保留最小主程序依赖，官方模块作为独立 `.orbit` 附件发布，不执行开发版的 App Group 自动安装。归档检查拒绝开发版标识或模块组。未设置该变量的本地脚本构建并安装完整的 SpaceOrbit Dev。

本地与 CI 使用相同的签名脚本，证书来源分别为本机钥匙串和 CI 临时钥匙串。签名检查成功不能证明两者证书相同，也不能替代 Developer ID、公证或 Finder 验收。遇到恶意软件、将损坏电脑、证书异常等提示时停止启动，记录脱敏原文，参阅 [Apple 安全提示说明](https://support.apple.com/zh-cn/102445)。

## 发布后核对

1. 用 `gh release view "$tag" --json tagName,isDraft,isPrerelease,assets --jq '[.tagName,.isDraft,.isPrerelease,.assets[].name]'` 对照以上清单，核对标签指向本次提交。
2. 对公开版本验证下载、大小、摘要及随包许可材料。更新 README 的下载入口与支持范围。旧版本记录保留在 GitHub Releases 和 Git 历史中。
3. 将自动检查与[用户手动验收](development.md#manual)分开报告。发布操作本身不包含安装、启动或更改系统登记。
