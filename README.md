![SpaceOrbit · 适用于 Mac 的三维模型快速查看](Docs/Design/Banner.png)

<p align="center">
  <strong>在 Finder 里选中模型，轻按 <kbd>空格</kbd>，从任意角度查看。</strong>
</p>
<p align="center">
  <a href="https://github.com/UpKiry/SpaceOrbit/releases/download/v0.2.0/SpaceOrbit-v0.2.0-arm64.zip"><strong>下载 SpaceOrbit v0.2.0 ↓</strong></a>　·　<a href="https://github.com/UpKiry/SpaceOrbit/releases/tag/v0.2.0">版本说明</a>　·　<a href="Docs/guide.md">使用指南</a>　·　<a href="Docs/README.md">文档</a>
</p>
<p align="center">
  <a href="https://github.com/UpKiry/SpaceOrbit/releases/latest"><img src="https://img.shields.io/github/v/release/UpKiry/SpaceOrbit?display_name=tag&style=flat-square&color=7654d6" alt="Latest release"></a>
  <a href="https://github.com/UpKiry/SpaceOrbit/actions/workflows/macos-ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/UpKiry/SpaceOrbit/macos-ci.yml?branch=main&style=flat-square&label=CI" alt="CI status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/UpKiry/SpaceOrbit?style=flat-square&color=7654d6" alt="Apache 2.0 license"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square&logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20Silicon-native-111111?style=flat-square&logo=apple&logoColor=white" alt="Apple Silicon native">
</p>

## 在 Finder 里看模型

SpaceOrbit 为 macOS 原生「快速查看」和 Finder 缩略图增加三维格式支持。模型只在本机读取，原文件保持不变。设置好扩展后，退出主程序也能继续预览。

- **对准一个角度。** 拖动模型自由旋转，点右下角立方体的面、棱或角，平滑转到对应方向。双击立方体回到初始视角。
- **看清每一条边。** 在同一视角下切换本体、锐边、叠加线框和仅线框。调好线宽，打开下一个文件时继续沿用。
- **核对尺寸。** 左下角显示包围盒尺寸、三角面数和文件大小。无法确定单位时，保留原始数值并标明「单位未知」。

## 第一次预览

1. [下载 arm64 ZIP](https://github.com/UpKiry/SpaceOrbit/releases/download/v0.2.0/SpaceOrbit-v0.2.0-arm64.zip)，解压并打开 **SpaceOrbit**。
2. 在 Finder 选中一个 STL 文件，或先保存仓库里的 [Mesh-TorusKnot.stl](Tests/Manual/Showcase/Mesh/Mesh-TorusKnot.stl)。
3. 按 <kbd>空格</kbd> 打开预览。左键拖动旋转，右键拖动平移，滚轮或双指捏合缩放。再按 <kbd>空格</kbd> 关闭。


## Quick Look 实机预览

<p align="center">
  <img src="Docs/Design/QuickLook-Mesh-Surface.png" width="48%" alt="Mesh 本体预览">
  <img src="Docs/Design/QuickLook-Mesh-Wireframe.png" width="48%" alt="Mesh 线框预览">
</p>

<p align="center">
  <img src="Docs/Design/QuickLook-CAD-Assembly.png" width="48%" alt="CAD 彩色装配预览">
  <img src="Docs/Design/QuickLook-glTF-Animation.png" width="48%" alt="glTF 材质与动画预览">
</p>

## 按文件格式选择扩展

**Mesh 已内置。** 其他格式在「扩展管理」里按 <kbd>⌘</kbd> <kbd>F</kbd> 搜索后缀，下载对应模块即可。

| 模块 | 文件后缀 | 可以查看 |
| :--- | :--- | :--- |
| **Mesh** | .stl · .obj · .ply · .off | 网格表面、锐边与三角线框 |
| **CAD** | .step · .stp · .iges · .igs · .brep | 实体、曲面与 STEP 零件色、面色 |
| **3MF** | .3mf | 多盘打印工程、部件布局与耗材颜色 |
| **Sculta** | .sculta | 自包含源码生成的零件组合 |
| **glTF** | .gltf · .glb | PBR 材质、贴图、蒙皮与首段动画 |
| **Scene** | .fbx · .dae · .3ds | 场景层级、内嵌贴图与首段动画 |
| **G-code** | .gcode · .gco | 逐层打印路径、预计用时与耗材 |
| **Point Cloud** | .las · .laz · .pcd | 彩色点云，可调整点的大小 |

[格式兼容性与大小限制](Docs/formats.md)　·　[扩展管理与目录授权](Docs/guide.md#modules)　·　[示例文件与预期效果](Tests/README.md)

## 从源码开始

使用完整的 Xcode 26 工具链。先按[开发指南](Docs/development.md#checks)准备依赖并运行检查，再按[完整构建步骤](Docs/development.md#development-build)生成 **SpaceOrbit Dev**。开发版与发布版各自保存模块、偏好和目录授权。

[项目架构](Docs/architecture.md)　·　[新增格式](Docs/development.md#new-format)　·　[路线图](Docs/roadmap.md)　·　[协作约定](AGENTS.md)

---

SpaceOrbit 自有代码采用 [Apache-2.0](LICENSE) 许可。详见 [NOTICE](NOTICE) 和[第三方许可与源码](Docs/third-party-notices.md)。
