# cue-native-deps

为 Cue 构建 FFmpeg 和 libmpv。源码提交由 [versions.json](versions.json) 固定，项目不使用 Git 子模块。编译、检查和发布均在 GitHub Actions 上进行。无需在开发机运行构建脚本。

## 发布与下载

`main` 上修改版本、构建脚本、补丁、mise 配置或工作流会触发完整矩阵。手动运行 **Cue native runtimes** 时，`scope=all` 构建全部默认目标。仅在 main 上且所有必需任务成功后才会发布。取消 `publish` 可仅保留 Actions 产物。`clean` 跳过编译缓存。单平台构建只输出 Actions 产物，不覆盖 Release。

| 平台 | 默认架构 | 分发包 |
| --- | --- | --- |
| Windows | x86_64、aarch64 | 每架构一个 tar.zst |
| Android | arm64-v8a、armeabi-v7a、x86_64 | 每 ABI 一个 AAR，另有 universal AAR |
| Linux GNU | x86_64、aarch64 | 每架构一个 tar.zst |
| macOS | arm64、x86_64 | 每架构一个 tar.zst，另有 universal 包 |
| iOS / iPadOS | arm64 真机、arm64 模拟器 | FFmpeg 和 Libmpv 两个 XCFramework，与 tvOS 共用 |
| tvOS | arm64 真机、arm64 模拟器 | 同上 |

可按需运行 `windows-x86`、`musl`、`intel-simulators`、`visionos`。这些是实验目标，不影响默认发布，也不代表对应设备已经验证。常规平台可单独选 `windows`、`android`、`linux`、`apple`、`macos` 或 `mobile`。

使用方应固定 Release 标签和哈希，按 `manifest.json` 中的 `targets` 获取资源，校验 `SHA256SUMS`。升级时检查各 FFmpeg 组件版本和 FFI 结构体布局。每个目标只加载一份 FFmpeg。FFmpeg 关闭命令行程序、编码器、封装器和设备，保留广泛的解码与解封装支持。

## Cue 接入

- Windows 同时携带 `libmpv-2.dll` 和 `ffmpeg.dll`，放在应用目录。不要保留旧版独立 av* 和 sw* DLL。
- Android 用本地 `cue-native-android-universal.aar` 替换 jdtech AAR，保留 Media3。按打包目标过滤 ABI。新库为 `libmpv.so` 和 `libffmpeg.so`。注册 JVM 时从后者获取 `av_jni_set_java_vm`，旧 Cue 自建包可回退到 `libavcodec.so`。应用负责设置 minSdk 26、targetSdk 36 以及 APK 的 16 KiB 对齐。AAR 只提供 C API，不包含 jdtech Java 封装。
- Linux 同目录放置 `libmpv.so.2` 与 `libffmpeg.so`。构建环境为 Ubuntu 24.04，需提供系统依赖，包括 libass、dav1d、GnuTLS、音视频和窗口系统库。用 `ldd` 检查部署环境，不保证兼容旧 glibc。
- macOS 将 `libmpv.2.dylib` 与 `libffmpeg.dylib` 一同嵌入并随应用签名。最低版本目标为 macOS 13。
- iOS 和 tvOS 以 16.0 为部署目标。将两个 XCFramework 同时添加至 Xcode，选择 Embed & Sign。应用需提供渲染上下文和音频会话。模拟器与真机即使同为 arm64 也不可互换。

## 构建与许可

[工作流](.github/workflows/build-windows.yml) 优先使用 mise use 管理开发工具，系统 SDK 与系统开发包由 runner 提供或使用平台包管理器安装。Windows 复用 [mpv-winbuild-cmake](https://github.com/zhongfly/mpv-winbuild-cmake) 的静态依赖配方，Android 使用 [mpv-android](https://github.com/mpv-android/mpv-android) 脚本，Linux 和 Apple 直接使用上游 configure 和 Meson。缓存按架构隔离。修改依赖或编译参数后需要复核缓存键。

FFmpeg 禁用 GPL 和 nonfree。Android 使用 mbedTLS，要求 LGPL 3.0+，其他默认平台要求 LGPL 2.1+。mpv 检查 `-Dgpl=false`。发布包含源码、构建脚本及收集到的许可文件。请核对实际分发组合、动态替换或重新链接要求、商店条款及签名约束，参见 [FFmpeg 许可](https://ffmpeg.org/legal.html) 和 [mpv Copyright](https://github.com/mpv-player/mpv/blob/master/Copyright)。

CI 的二进制检查与加载测试不能替代 Cue 集成、真实设备硬解、HDR、字幕和网络媒体测试。
