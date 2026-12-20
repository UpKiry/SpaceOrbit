# Point Cloud

LAS、LAZ 和 PCD 在本地只读解析。坐标采用 Z 向上，转换到 SceneKit 的 Y 向上坐标系。为减轻大地坐标的浮点误差，读取时以首个有效点为局部原点。RGB 使用顶点颜色，无颜色时使用暖白色。

## 限制

- 输入文件最大 512 MiB，最多扫描一亿点，均匀步进采样至最多一百万点。
- SceneKit 按屏幕大小切换三档点密度，远距离使用较大的点。点云没有重建网格。
- LAS 支持 1.2–1.4 的点格式 0–10。LAZ 受 laz-perf 限制，支持点格式 0–3 和 6–8。
- PCD 支持 ASCII、binary 和 LZF binary_compressed，坐标字段为 x、y、z，颜色字段为 rgb 或 rgba。压缩展开最大 512 MiB。
- LAZ 顺序解压后采样，大文件首次读取可能较慢。忽略强度、分类、透明度和其他附加字段。

## 开发检查

运行 `sh Tests/Scripts/check-pointcloud.sh` 独立编译解析器，测试合成 LAS、真实 LAZ 压缩往返、三种 PCD 编码及截断输入。运行 `python3 Scripts/build-pointcloud.py <输出目录> -` 编译临时签名的独立库。正式打包需传入有效开发签名身份。

依赖为 [laz-perf 3.4.0](https://github.com/hobuinc/laz-perf/tree/b7bbe26109dc986f42d4fc80b8de3d2b6ca634ce)，主许可见 [Apache 2.0](../Modules/PointCloud/vendor/LICENSE-laz-perf.txt)。保留源码中的版权和附加许可声明。部分文件采用 BSD 三条款许可，在[随包第三方许可](third-party-notices.md)中保留其许可声明及固定版本源码链接。构建不联网。

预览与缩略图需分别用未缓存样本验收。选取带 RGB 和无 RGB 的 LAS、LAZ、PCD，按空格检查点的位置与颜色，缩放检查密度变化。关闭预览后在 Finder 图标视图检查缩略图。异常时记录格式、点数和提示。
