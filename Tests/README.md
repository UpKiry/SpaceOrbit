# 手动预览样本

在 Finder 打开 [Manual](Manual)，进入对应模块的子目录，选中模型按空格，用方向键切换。缩略图请在图标视图中单独检查。每种格式保留一个正常样本，STP 与 STEP、IGES 与 IGS 共用样本。

| 模块 | 样本 | 预期画面 |
| --- | --- | --- |
| Mesh | [Ring.stl](Manual/Mesh/Ring.stl) | 中间镂空的圆环 |
| Mesh | [Pyramid.obj](Manual/Mesh/Pyramid.obj) | 四棱锥 |
| Mesh | [Diamond.ply](Manual/Mesh/Diamond.ply) | 上下对称的八面体 |
| Mesh | [Prism.off](Manual/Mesh/Prism.off) | 三棱柱 |
| CAD | [ColoredAssembly.step](Manual/CAD/ColoredAssembly.step) | 红、蓝、绿、暖白四个箱体 |
| CAD | [Box.igs](Manual/CAD/Box.igs) | 暖白长方体 |
| CAD | [Box.brep](Manual/CAD/Box.brep) | 暖白长方体 |
| 3MF | [ThreeMFMultiPlate.3mf](Manual/3MF/ThreeMFMultiPlate.3mf) | 左盘红蓝两块，右盘绿红两块 |
| Sculta | [Parts.sculta](Manual/Sculta/Parts.sculta) | 分离的长方体和正方体 |
| glTF | [Showcase.glb](Manual/glTF/Showcase.glb) | 层级、贴图金属材质、透明与遮罩、顶点色、蒙皮、形变、动画、线、点、相机与灯光，84 个三角面 |
| glTF | [PaletteEmbedded.gltf](Manual/glTF/PaletteEmbedded.gltf) | 内嵌缓冲区和贴图的独立方片 |
| glTF | [Palette.gltf](Manual/glTF/Palette.gltf) | 引用同目录 `Palette.bin` 与 `Palette.png` 的贴图方片，贴图按 2×2 变换重复 |

[Checks](Checks) 存放自动检查代码。[Fixtures](Fixtures) 存放专项回归数据，包括故意损坏和超限的 3MF 文件。自动检查也直接读取 Manual 中的样本。运行方法见[开发与验证](../docs/development.md)。
