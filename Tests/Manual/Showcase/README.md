# SpaceOrbit 实机截图样本

这些文件专门用于制作 README 和发布页中的实机 Quick Look 截图。样本按视觉效果准备，每类都有一个主样本和一个可选的对照样本。它们放在 `Showcase` 子目录，不覆盖仓库现有的旧验收样本。3MF 的 exploded 样本保留用于资源上限回归，不作为展示首选。

| 分类 | 首选截图样本 | 可选对照 | 适合展示 |
| --- | --- | --- | --- |
| Mesh | `Mesh/Mesh-TorusKnot.stl` | — | 本体、锐边、叠加线框、仅线框、线宽和视角立方体 |
| CAD | `CAD/CAD-ColoredAssembly.step` | `CAD/CAD-FaceColor.step` | 零件色、实例色、装配布局、面色和尺寸信息 |
| 3MF | `3MF/3MF-ColorPalette.3mf` | `3MF/3MF-MultiPlate.3mf` | 多零件布局、构建变换、颜色和耗材映射 |
| Sculta | `Sculta/Sculta-Parts.sculta` | — | 自包含源码生成的阶梯式参数化零件 |
| glTF | `glTF/glTF-MaterialAnimation.glb` | `glTF/glTF-Palette.gltf` | PBR 材质、贴图、场景层级和动画播放条 |
| Scene | `Scene/Scene-Assembly.dae` | — | 多实例、空间变换和颜色对比 |
| G-code | `GCode/GCode-LayeredTower.gcode` | — | 分层滑块、橙色挤出路径、灰色空移和估计信息 |
| Point Cloud | `PointCloud/PointCloud-ColoredCanopy.pcd` | — | RGB 点云、旋转和点大小 |

## 截图建议

1. 在 SpaceOrbit 中安装对应的可选模块。
2. 在 Finder 选中首选样本，按空格打开 Quick Look。
3. 等待模型完全加载，再调整到最有层次的角度。
4. 对 Mesh 拍两张，一张本体，一张仅线框。对 glTF 拍一张材质状态，一张动画播放状态。
5. 对 G-code 拖动到中间层，对 Point Cloud 调整到能看见前后层次的点大小。
6. 所有类别尽量使用同一窗口尺寸和同一系统外观。

完整格式限制见 [文件格式与限制](../../../Docs/formats.md)。这些样本用于本地预览、缩略图和文档截图，不代表所有格式的完整兼容范围。
