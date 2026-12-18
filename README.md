# cue-native-deps

为 Cue 构建 Windows x86_64 播放运行库。仓库只保存版本、配方改动和流水线。所有编译与测试在 GitHub Actions 上运行，无需本机工具链、Git 子模块或个人访问令牌。

## 首次发布

在 GitHub 创建一个空仓库，保持 Actions 可用。在本目录执行以下命令，将 `OWNER` 替换为自己的账号或组织名。

```powershell
git add .
git commit -m "Build and publish Cue Windows native dependencies"
git remote add origin https://github.com/OWNER/cue-native-deps.git
git push -u origin main
```

首次推送包含构建文件，会触发 **Actions → Windows x86_64 runtime**。后续仅 `main` 上的版本清单、mise 配置、脚本、补丁或该工作流变更会触发自动发布。只改本文档不会触发。

- 手动运行时取消 `publish` 可只构建、测试并保留 Actions artifact。其他分支始终不发布。
- 勾选 `clean` 可跳过 SDK 缓存。要替换失效的已有缓存，请在 Actions → Caches 中删除对应条目后正常重跑。
- 仅发布任务申请 `contents: write`。如果组织限制令牌写权限或限制创建标签，请核对仓库规则。
- Linux 失败时查看日志及 `build-logs`。Windows 失败时查看 `Load DLLs and play WAV`。任一失败都会阻止发布。

## Release 内容

每次发布使用独立标签 `windows-x86_64-<短提交>-<运行 ID>-<尝试次数>`，可供 Cue 固定版本。

| 文件 | 用途 |
| --- | --- |
| `cue-native-windows-x86_64.tar.zst` | 根目录包含 7 个 DLL 及 `manifest.json` |
| `manifest.json` | 每个库的文件名、ABI 主版本、导入依赖、SHA256 和源码版本 |
| `SHA256SUMS` | 运行包、清单和两个源码包的校验值 |
| `static-sources.tar.zst` | 应用改动后的上游配方和静态依赖源码，含 libiconv 下载包 |
| `media-sources.tar.zst` | FFmpeg、mpv 源码及本项目的构建文件 |

建议 Cue 固定标签和运行包 SHA256，校验后解压至 `vendor/windows/x86_64/`。按 `libraries.avformat.file` 等字段读取文件名。主版本升级时还需核对 Rust FFI 的结构体布局和函数签名。

## 构建方式

1. `mise run bootstrap` 在 Linux runner 上用 `mise use` 将 Python、CMake、Ninja、uv 和 Meson 写入临时的 `mise.local.toml`。Autotools、NASM、pkgconf 等系统依赖通过 apt 补齐，Python 包由 uv 安装。Windows 测试同样通过 mise 安装 Python。仓库不要求在本地运行这些任务。
2. `mise run ci` 从 [LLVM-MinGW](https://github.com/mstorsjo/llvm-mingw/releases) 下载指定的 UCRT 工具链并验证 SHA256。`scripts/prepare.py` 按 [versions.json](versions.json) 浅取 [zhongfly/mpv-winbuild-cmake](https://github.com/zhongfly/mpv-winbuild-cmake) 和依赖提交。libiconv 版本与哈希由固定配方指定。
3. [静态依赖清单](patches/static.cmake) 复用上游 CMake 配方，保留 shaderc、SPIRV-Cross、Vulkan、libplacebo、libass、dav1d 等，使用 DirectWrite 查找字体。缓存包含工具链和静态库，排除 FFmpeg 与 mpv。变更静态依赖或配方会更换缓存键。
4. [媒体库脚本](scripts/build-windows.sh) 单独构建共享 FFmpeg，保留常用内置解码器、解封装器、网络、Schannel、DXVA2、D3D11VA 和 Vulkan，关闭程序、编码器、封装器和设备。mpv 只构建共享 libmpv，其他依赖优先静态链接。未启用单独的 libdovi、脚本引擎或 DVD 导航。
5. Linux 检查 PE 架构、关键导出和直接导入关系。要求 `libmpv-2.dll` 导入 avcodec、avformat、avutil、avfilter、swresample、swscale 六个 DLL。Windows 从压缩包加载所有库，检查依赖并通过空音频输出播放 WAV 到 EOF。此测试不覆盖真实显卡、音频设备或网络播放。

升级时修改 `versions.json` 中相应的完整提交 SHA。升级 LLVM-MinGW 时同时更新发行日期与 Linux x86_64 UCRT 压缩包的 SHA256。上游配方结构变化时需一并检查替换规则。版本固定覆盖主要源码和交叉工具链，runner、系统包和辅助 Python 包仍可能变化。

FFmpeg 关闭 GPL 和 nonfree，mpv 使用 `-Dgpl=false`。发布前仍需按实际链接组合核对各项目许可、声明和再分发要求。源码包保留各上游项目的许可文件。
