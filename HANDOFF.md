# SpaceOrbit 开发交接

## 开发环境 · 2026-12-20

只使用项目内的 `.build/Development/SpaceOrbit.app`。不再安装到 /Applications，不保留其他构建副本。Xcode Debug、Release 和本地脚本统一输出到该目录。优先退出旧进程后运行 `bash Scripts/build-local.sh`，脚本会在后台打开开发版并核对两个扩展的登记路径。不要同时运行两种构建。

0.1.0 已从该路径启动。系统设置中仅一行 SpaceOrbit，预览和缩略图均指向该开发构建。已移除旧安装和构建副本、注销旧路径，复查后台项目未见残留。Finder 实际路由尚未验证。

旧证书已吊销。脚本自动选取唯一未标记错误的 Apple Development 身份，存在多个候选时用 SIGN_IDENTITY 指定有效身份的完整 SHA-1 指纹。发布到开发目录前逐一检查 OCSP 和签名。Xcode 与 iLoader 共用 Apple 账户，不撤销其他证书，不修改配对数据。

## 产品与实现

Finder 按空格离线验收创作文件。主程序使用原生 SwiftUI 管理模块，不常驻、不编辑文件。优先保留原材质，无材质时使用暖白哑光。参考 [预览概念图](docs/concepts/preview.png) 和 [设置概念图](docs/concepts/settings.png)。

按 [A+B 分层设计](docs/distribution.md) 推进。系统入口按三维、二维、文档划分，领域内按解析依赖提供官方模块。首版只有 Spatial，预览和缩略图共享内置 Mesh。详见 [工程说明](README.md)。

用户实测初版（81fe97f）预览运行正常、流畅，反馈打开时 GPU 占用偏高。后续调整保持屏幕原生节奏和按需重绘，降低抗锯齿采样并简化缩略图。四种格式的解析检查及 GPU 离屏出图通过。优化后的 Finder 实际负载、缩略图及与其他提供者共存仍待实测。CAD 等尚未发布，未声明接管其格式。外部加载、更新与回滚仍在设计阶段。
