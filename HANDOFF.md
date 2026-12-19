# SpaceOrbit · 头脑风暴交接

2026-12-20 · 产品讨论阶段。用户恢复的是空目录，目前只有交接记录和两张概念稿，没有可运行的项目。

**新窗口先读这里。** 用户因 macOS 反复报告恶意软件而叫停实验。恢复目录不代表授权重试。继续做纸面设计和公开文档调研。未经用户明确重新授权，不编译、签名、安装、注册或运行测试扩展，不改系统设置，不动 Peek3D，不绕过安全保护。警告原因未知。

## 已确定的体验

用户想快速验收 AI 和创作工具产出的文件。以通用 Quick Look 扩展架构起步，首发做好 3D，长期覆盖更多产出物。Finder 选中文件，空格查看，再按空格关闭。只预览，不编辑、转换、修复或切片。避免独立悬浮窗、常驻后台、菜单栏、账号和广告。文件本地离线处理，联网仅用于扩展目录、下载和更新。

- 直接使用系统 Quick Look 容器，内容尽量透明，接受系统实际背景。无需全透明桌面悬浮效果。
- 有材质时尽量保留原始颜色、纹理、材质。无材质时以用户认可的下图右侧为基准，暖白哑光、柔和环境光、细节阴影、无网格和坐标轴。建议自动居中适配、拖动旋转、缩放平移、重置视角。高级控件未定。
- 主程序做成克制的 SwiftUI 设置窗口。使用系统默认控件、字体、间距、强调色和材质，随 macOS 演进，不手绘 Liquid Glass。设置稿仅参考布局，系统默认样式优先。建议按名称或后缀搜索，区分已安装和可下载，展示体积。实际启用权以系统为准。

![左侧原始材质，右侧白模，均为概念稿](docs/concepts/preview.png)
![扩展管理布局参考，非实机截图](docs/concepts/settings.png)

## 架构共识

按底层依赖划分扩展，用专业用户能理解的名字。只允许官方发布。Mesh 随主程序提供，遵循同样的接口，其余按需下载、独立升级和卸载。尽量减少重复依赖。逻辑复用和磁盘共享要分别评估。

- App 管理设置、扩展和更新。Core 管注册、依赖、生命周期与信任校验，不依赖 3D。
- Integration 隔离 Quick Look 和 Finder 缩略图入口。解析器输出统一场景数据，渲染器负责材质、光照、相机与交互。Metal 是候选。
- Renderers 和 Extensions 两侧都按 Spatial、Document、Canvas 分类。首期只做 Spatial，文档和二维仅保留方向。下表为候选覆盖，未做兼容性验证。

| Spatial 扩展 | 格式 | 分发 |
|---|---|---|
| Mesh | STL、OBJ、PLY、OFF | 内置 |
| CAD | STEP、STP、IGES、IGS、BREP | 按需 |
| Scene | FBX、DAE、3DS | 按需 |
| glTF | glTF、GLB | 按需 |
| 3MF | 3MF | 按需 |
| G-code | GCODE、GCO | 按需 |
| Point Cloud | LAS、LAZ、PCD | 按需 |

## 分发未定，实验已停止

- A 独立宿主应用包携带 Quick Look 扩展。macOS 27.3 上用本地开发签名、专属后缀 sora928 和 sorb928 测试。mdls 识别两种类型，pluginkit 一度列出 dev.spaceorbit.lab928.preview。未取得预览回调执行证据，不能认定空格预览、自动启用或完整安装卸载通过。
- B 预声明文件类型，由预览扩展加载外部同签名解析库。测试库完成编译和开发签名，未证实加载成功或失败。沙盒、库验证、未装组件时的路由仍待研究。两条路径共用测试宿主，未验证真实在线分发。
- 用户报告反复恶意软件警告，测试包及工作目录曾消失，原因未定。上次收尾检查未见测试应用、外部组件目录和注册项，未全面核查缓存或容器。Peek3D 与 Hydra 注册状态前后一致。
- Peek3D 已勾选接管 STL、OBJ、PLY，界面提示会简化 USD/USDZ。二进制含 pluginkit 和 HydraQLPreviewExtension 字符串，系统 Hydra 预览扩展当时已停用。仅为线索，不能证明动态新增类型或具体开关机制。不要照搬禁用系统扩展的做法。

下一步建议仅查公开资料，比较 A、B 的注册、权限、更新回滚和磁盘成本。官网或 GitHub Releases、签名清单、哈希校验、Developer ID 与公证均为候选，未定案。不要承诺一键静默启用。

参考 [Quick Look UI](https://developer.apple.com/documentation/QuickLookUI) · [App Extensions](https://developer.apple.com/documentation/technologyoverviews/app-extensions) · [公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) · [系统扩展设置](https://support.apple.com/zh-hans/guide/mac-help/mtusr003/27/mac/27)
