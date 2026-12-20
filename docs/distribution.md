# 模块分发设计提案

[项目首页](../README.md) · [当前架构](architecture.md) · [开发与验证](development.md)

**Alpha 3 支持 Sculta 模块，公开下载仍为 Alpha 2。** 签名候选包流程包含 CAD、3MF 和 Sculta 三个按需模块。仅 Mesh 内置。开发版支持从本机 HTTP 下载独立 CAD 与 3MF 包，通过 App Group 让两个入口共享一份库。见[实现](architecture.md)与[验证步骤](development.md#cad)。当前发布使用 Apple Development 签名、未公证，首次打开需用户手动放行，见[开发指南](development.md)。下文的通用签名目录、独立更新、回滚及跨领域能力仍为提案。

## 用户装什么

建议先让一个 SpaceOrbit.app 携带已发布领域的原生扩展。每个领域有自己的 Quick Look 预览入口，需要缩略图时另配缩略图入口。每个入口是独立的 .appex。原生入口随主程序更新，大型格式解析器按需下载。用户退出主程序后仍应能离线预览。

| 领域 | 原生入口 | 内部模块 | 输出 |
|---|---|---|---|
| Spatial 三维 | SpatialPreview、SpatialThumbnail | Mesh 内置，CAD、Sculta、Scene、glTF、3MF、G-code、Point Cloud 按需 | 场景、几何、材质、相机 |
| Canvas 二维 | 未来独立提供 | 按二维解析依赖划分 | 画布、图层 |
| Document 文档 | 未来独立提供 | 按文档解析依赖划分 | 页面、版面 |

[Apple 允许一个应用携带多个扩展](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/index.html)。多个同类 Quick Look 入口如何显示、能否分别启用、是否正确路由仍需验证。不要把领域开关画成已经生效的系统授权。

如果未来要求整套 Canvas 独立下载，可将该领域入口及渲染器一起放进独立宿主应用，继续使用相同的模块协议。代价是首次打开确认、额外应用可见性和启用流程可能按领域重复。[Apple 的站外扩展分发说明](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionCreation.html)属于归档文档，须复核目标版本。禁止向已签名的主应用追加 .appex。

## 从按空格到看到模型

1. 系统依据入口声明的 UTType 选择提供者。分别维护[预览声明](https://developer.apple.com/documentation/QuickLookUI)和[缩略图声明](https://developer.apple.com/documentation/quicklookthumbnailing/providing-thumbnails-of-your-custom-file-types)。从同一份格式表生成两份清单，允许缩略图只支持子集。拒绝跨领域重复声明，检查父子类型重叠，避免宽泛的 public.data。
2. Spatial 收到文件后在本地查格式表，选择唯一模块。Core 只管清单、版本和信任，领域层负责场景协议与渲染。预览和缩略图独立读取同一份已激活版本记录，不依赖主程序进程。
3. 以 STEP 为例，已装 CAD 时解析为场景并呈现。缺少 CAD 时，若系统已经选中 SpaceOrbit，显示文件名、格式、大小和「在 SpaceOrbit 中安装 CAD」。不联网、不自动安装、不把文件损坏误报为缺少模块。缩略图不画广告。模块异常时保留 Mesh 可用性，明确区分版本不兼容、验证失败和文件解析失败。
4. 关闭预览或快速切换时取消旧请求，丢弃过期结果。限制输入大小、解压总量、内存及处理时间。文件访问按请求结束，预览时不长期占用源文件。

**分层解决领域隔离，不能自动释放某一格式。** 下载 CAD 只改变内部能力。卸载 CAD 不会从 Spatial 的 Info.plist 移除 STEP。遇到系统尚未声明的新类型，安排入口更新。给用户展示「模块已安装」和「Finder 预览已验证」两种不同状态，不能据前者推断后者。

本机 macOS 27.3 SDK 的 QLPreviewingController.h 和[预览回调](https://developer.apple.com/documentation/QuickLookUI/QLPreviewingController/preparePreviewOfFile%28at%3AcompletionHandler%3A%29)没有保证报错后重选提供者。QLThumbnailProvider.h 明确说明错误或空结果不会绘制缩略图。[同类型竞争报告](https://developer.apple.com/forums/thread/817354)仅为个案。若基线已有可用预览，装入未配解析器的 SpaceOrbit 后变成提示页，判定为回归。该类型暂不随默认入口声明，可改成内置基础预览，或单独评估可选原生入口。提示页仅用于本来无可用预览的情况，不能假设运行时可查询所有竞争者。

## 内层如何加载

| 选择 | 作用 | 取舍 |
|---|---|---|
| [动态库](https://developer.apple.com/library/archive/documentation/DeveloperTools/Conceptual/DynamicLibraries/100-Articles/DynamicLibraryUsageGuidelines.html) | 进程内加载单个解析器 | 首次验证最小路径，原生崩溃会终止当前扩展进程 |
| [Bundle](https://developer.apple.com/documentation/foundation/bundle/load%28%29) | 组织可执行文件、资源与依赖 | 可作为正式包装，仍有同样的进程内风险和代码加载限制 |
| [XPC 服务](https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle) | 把解析放到独立进程 | 重型 CAD 候选。先证实两个扩展都能按需连接、传递受限输入、超时退出。服务仍需合法加载模块，不能假定可发现主应用内服务 |

候选共享位置由 [App Group 容器 API](https://developer.apple.com/documentation/xcode/accessing-app-group-containers) 取得。共享读写、可执行映射和系统信任是三项不同条件。[同 Team ID](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.disable-library-validation)满足库验证的一项要求。它不证明沙盒允许加载。保留沙盒、库验证和隔离属性。[Apple DTS 的下载案例](https://developer.apple.com/forums/thread/767612)说明下载者和用户确认路径会影响执行，案例不能直接证明动态库结果。

首版接口建议使用版本化 C ABI，传入只读数据及长度、取消回调和资源预算，返回带版本的领域数据与释放函数。模块自己释放其分配的内存，禁止跨边界传递 Swift 对象或 C++ 异常。XPC 如启用则传序列化数据，不传指针。进程内取消依赖解析器配合，不能承诺强制中断。

## 安装、更新与回滚

- 主程序只下载官方包。签名目录绑定领域、模块 ID、版本、目标架构、最低系统、ABI、依赖、大小和摘要。目录不能新增系统类型。下载到临时目录，限制展开大小并拒绝越界路径和符号链接。
- 候选站外发布采用 Developer ID 和[公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。校验目录签名、包摘要、[代码签名及指定要求](https://developer.apple.com/documentation/security/secstaticcodecheckvalidity%28_%3A_%3A_%3A%29)、嵌套依赖和兼容性。加载前再次验证，任何失败保持旧版本。真实下载和离线首次加载分别验收。
- 安装到按版本分开的目录，完整验证后同卷原子切换活动清单。每个进程固定已加载版本，避免热卸载。新进程读新版本，旧进程可能继续使用旧版。卸载先停止新请求，确认无占用再清理。更新失败只回退到仍受信任的兼容版本。
- 共享渲染器源码不保证磁盘只存一份。分别记录主包增量、各模块展开体积和更新峰值，包含旧版及暂存文件。

## 验收顺序

以下验收面向未来的独立分发实验。日常开发版按[开发指南](development.md)验证。试验额外宿主或外部代码前，先确认测试环境和授权范围，保留已有系统配置及其他提供者。

| 顺序 | 场景 | 通过条件 |
|---|---|---|
| 1 | 独立干净环境，专用测试类型，主程序退出 | Finder 空格触发真实回调，显示可辨认结果。缩略图单独检查，注册记录不计通过 |
| 2 | 同一应用内两个预览入口，各用不同测试类型 | 记录系统设置中的条目和确认次数，重启后两个类型均路由正确 |
| 3 | 用户点下载，走正式签名公证和真实下载链路 | 两个 Spatial 入口均读取新版本并解析新样本。记录有无二次确认、重启或重新启用。任一需要则不能宣传下载即用 |
| 4 | 缺装、安装、卸载，分别覆盖无其他提供者和有竞争者 | 记录前后预览及缩略图。已有功能不退化，使用未缓存的新文件区分缓存与路由 |
| 5 | 中断下载、错误签名、ABI 不符、解析失败、并发更新、断网冷启动 | 无未验证代码执行，旧版可恢复，Mesh 可用，无预览联网请求 |

出现系统安全警告立即停止，保留诊断信息。外部加载若不通过，先随主包交付已验证的内置解析器，保留两层接口，暂停独立下载承诺。
