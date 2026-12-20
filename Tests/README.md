# 手动预览样本

在 Finder 打开 [Manual](Manual)，选中模型按空格，用方向键切换。缩略图请在图标视图中单独检查。每种格式保留一个正常样本，STP 与 STEP、IGES 与 IGS 共用样本。

| 模块 | 样本 | 预期画面 |
| --- | --- | --- |
| Mesh | [Ring.stl](Manual/Ring.stl) | 中间镂空的圆环 |
| Mesh | [Pyramid.obj](Manual/Pyramid.obj) | 四棱锥 |
| Mesh | [Diamond.ply](Manual/Diamond.ply) | 上下对称的八面体 |
| Mesh | [Prism.off](Manual/Prism.off) | 三棱柱 |
| CAD | [ColoredAssembly.step](Manual/ColoredAssembly.step) | 红、蓝、绿、暖白四个箱体 |
| CAD | [Box.igs](Manual/Box.igs) | 暖白长方体 |
| CAD | [Box.brep](Manual/Box.brep) | 暖白长方体 |
| 3MF | [ThreeMFMultiPlate.3mf](Manual/ThreeMFMultiPlate.3mf) | 左盘红蓝两块，右盘绿红两块 |
| Sculta | [Parts.sculta](Manual/Parts.sculta) | 分离的长方体和正方体 |

[Checks](Checks) 存放自动检查代码。[Fixtures](Fixtures) 存放专项回归数据，包括故意损坏和超限的 3MF 文件。自动检查也直接读取 Manual 中的样本。运行方法见[开发与验证](../docs/development.md)。
