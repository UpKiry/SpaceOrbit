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

- **macOS CI**：PR 和主分支提交运行两个独立检查：Apple Silicon Release 编译（校验 App 内含两个 arm64 Quick Look 扩展），以及自建固定版本 OCCT 后运行 Mesh、CAD、3MF、glTF、Scene、G-code、Point Cloud 解析检查，再串行执行 Sculta 专项测试和扩展声明检查。可在 Actions 页面手动重跑。构建作业上传 `SpaceOrbit-arm64-unsigned`，包含 ZIP、摘要和源码提交；它是编译验证用的未签名产物，不用于 Finder 验收或公开分发。
- **OCCT 缓存**：两个工作流共用 `.build/occt/install` 的精确匹配缓存。键包含 runner 架构、Xcode/SDK 和构建工具版本、固定源码校验和所在的构建脚本，以及缓存步骤本身；未命中才编译。PR 和 `main` 各受 GitHub 缓存分支隔离，PR 的结果不会被主分支的签名打包采用。
- **Package signed release candidate**：只在主分支手动运行。先在仓库设置建立 `release-signing` 环境，限制到 `main`，按仓库支持情况加审批；将有效 Apple Development 身份的 PKCS#12（包含私钥及所需证书链）以 Base64 保存到环境 Secret `SPACEORBIT_SIGNING_P12_BASE64`，密码放在 `SPACEORBIT_SIGNING_P12_PASSWORD`。不要把它们提交到 Git 或发到聊天。没有签名身份时只使用普通 CI。

### 自动创建 GitHub Release

在 Actions → [Package signed release candidate](../.github/workflows/signed-candidate.yml) → Run workflow 选择 `main`。输入未使用的 `release_tag`，并选择 `release_mode`。普通推送和 PR 不触发签名或发版。

| 模式 | 签名成功后的行为 |
| --- | --- |
| `draft`（默认） | 自动创建预发布草稿并上传允许的附件。核对版本说明、提交和附件后，在 Releases 编辑草稿并发布。草稿期间公开模块下载地址尚不可用 |
| 正式 Beta | 使用 `draft` 生成候选草稿。经用户明确授权并核对附件后，取消草稿与预发布标记，设为 Latest。发布后再次核对附件名称、大小与清单摘要 |
| `prerelease` | 直接公开预发布版，不设为 Latest。仅在确认可以公开时选择，不等待额外人工确认 |
| `artifact` | 仅保留 Actions 候选包，适合测试签名。不会创建标签或 Release |

签名作业复跑解析检查，签名主程序及六个原生模块，使用相同团队标识打包 Sculta WASM，并核对归档内三个目标的模块清单、下载地址及附件摘要。所有模式均保留 Actions 产物 14 天。独立的 Ubuntu 作业仅在创建 Release 时获得 `contents: write`，不接触签名环境。它核对同次运行的 `COMMIT` 与触发提交、附件白名单及文件大小、远端标签和已有 Release（含草稿），使用触发提交作为标签目标。更新 OCCT 时同步核对[第三方许可](third-party-notices.md)中的源码地址、摘要和构建说明。

若创建失败，先查看 Release 草稿、标签及作业日志。权限错误时检查仓库 Actions 写权限和标签规则。上传中断可能留下不完整草稿，核对同次产物后补齐缺失附件。不要覆盖已发布文件或移动旧标签。

本地与 CI 使用相同的签名脚本，证书来源分别为本机钥匙串和 CI 临时钥匙串。签名检查成功不能证明两者证书相同，也不能替代 Developer ID、公证或 Finder 验收。遇到恶意软件、将损坏电脑、证书异常等提示时停止启动，记录脱敏原文，参阅 [Apple 安全提示说明](https://support.apple.com/zh-cn/102445)。

## 发布后核对

1. 用 `gh release view "$tag" --json tagName,isDraft,isPrerelease,assets --jq '[.tagName,.isDraft,.isPrerelease,.assets[].name]'` 对照以上清单，核对标签指向本次提交。
2. 对公开版本验证下载、大小、摘要及随包许可材料。更新 README 的下载入口与支持范围。旧版本记录保留在 GitHub Releases 和 Git 历史中。
3. 将自动检查与[用户手动验收](development.md#manual)分开报告。发布操作本身不包含安装、启动或更改系统登记。
