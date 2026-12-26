# G-code

GCODE 和 GCO 模块读取本地 UTF-8 打印路径，支持 G0、G1、G90、G91、G92、M82 和 M83。橙色为挤出路径，灰色为空移。预览滑块可限制显示层数。时间按进给速度与直线路径估算，耗材按正向挤出量统计，未计加速度、加热和固件等待。圆弧与宏暂不解析。

运行 `sh Tests/Scripts/check-gcode.sh` 检查解析和异常输入。使用 `bash Scripts/package-gcode.sh` 生成本地模块，构建时传入 `GCODE_CATALOG=.build/modules-gcode/GCode.plist`，同时传入其余可用模块清单。

手动验收由用户安装模块后，在 Finder 打开 [GCode-LayeredTower.gcode](../Tests/Manual/Showcase/GCode/GCode-LayeredTower.gcode) 并按空格。应显示分层打印路径，拖动滑块时可逐层隐藏上方路径。左下角显示估计时间和耗材。关闭预览后在图标视图单独检查缩略图。
