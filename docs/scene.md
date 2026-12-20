# Scene 模块

Scene 使用固定的 [Assimp 6.0.2](https://github.com/assimp/assimp/tree/v6.0.2) 静态库，仅启用 FBX、COLLADA 和 3DS 导入器。源码归档 [SHA-256](../Scripts/build-scene.py) 在构建前校验。主程序不包含 Assimp。模块通过独立的 `libOrbitScene.dylib` 加载，最低部署目标为 macOS 14。

## 支持范围

- 保留节点层级、局部变换、漫反射色和可读取的内嵌漫反射贴图。
- 预览循环播放首段节点动画，按每秒 24 帧采样。支持最多四个骨骼权重，取较大权重并归一化。缩略图使用初始姿态，不播放动画。
- 外部文件、贴图和网络资源不读取。复杂材质、形变动画、相机和灯光不显示。仅显示三角网格，线和点不显示。
- 单文件最大 64 MiB，最多 100 万面、300 万顶点、10 万节点，层级深度最多 256。动画最多 120 秒，合计最多 20 万个采样矩阵。单张内嵌图片最多 16 MiB，解码尺寸最多 8192 × 8192 且总像素不超过 1600 万。第三方解析器在返回场景前会分配内存，上述网格限制无法约束解析阶段的全部内存消耗。

## 独立检查

需要 CMake、Ninja 和完整 Xcode。以下命令只生成模块库和运行命令行检查，不安装模块或打开应用。

```sh
python3 Scripts/build-scene.py .build/scene-checks -
xcrun swiftc Tests/Scene/Checks.swift -o .build/scene-checks/check
.build/scene-checks/check "$PWD/.build/scene-checks/libOrbitScene.dylib" "$PWD/.build/scene/assimp-6.0.2/test/models"
```

测试使用固定源码归档中的样本。覆盖 FBX、DAE、3DS、骨骼与动画回传和损坏输入。指定 `ORBIT_SCENE_CACHE` 时，源码与构建缓存路径随之改变，测试样本路径也需调整。签名模块时将 `-` 替换为开发签名身份。

## 许可

Assimp 使用 BSD 3-Clause。随模块分发时应将 [Assimp 许可](../Modules/Scene/LICENSE-Assimp.txt)及同目录的依赖许可包含在模块包的许可材料中。发布正文应提供固定版本源码链接与许可说明。
