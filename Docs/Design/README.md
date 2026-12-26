# SpaceOrbit 品牌与图标

历史资料 · [主界面与 Quick Look 设计稿（过时）](SpaceOrbit-界面设计（过时）.fig) · [界面与交互说明（过时）](Interface.md)

SpaceOrbit 使用点云球体和轨道作为图形标志，字标采用 Avenir Next Demi Bold。浅色与深色背景分别使用对应的 SVG。

![Icon Composer 的 macOS 图标预览](Icon-Preview.png)

## 文件

- [Banner.png](Banner.png) 为仓库首页横幅，使用点云星环标志和从实体过渡到线框的三维结形插图。
- [Logo.svg](Logo.svg) 和 [Logo-Light.svg](Logo-Light.svg) 为横向标志，文字可编辑，依赖系统字体。
- [Mark.svg](Mark.svg) 为独立图形标志。
- [IconSources](IconSources/) 保存点云与连续星环的矢量源文件。
- 原生 Icon Composer 工程位于 [AppIcon.icon](../../Sources/App/AppIcon.icon/)。工程包含星环和点云两层图形、紫色渐变背景和液态玻璃设置。Xcode 和本地打包脚本均编译该工程。

## 更新图标

用 Icon Composer 打开 `Sources/App/AppIcon.icon`，可调整图层的玻璃效果、阴影和背景。修改图形时先更新 `IconSources` 的 SVG，再将 1024 × 1024 透明图层导入对应图层。预览可通过 Icon Composer 的 `ictool` 导出。系统负责最终图标遮罩和外观。

本地构建使用 Xcode 的资源编译器生成 macOS 图标资源及旧系统所需的图标文件。最低部署版本保持 macOS 14。
