# CFFmpeg

Apple 播放器用的本地 Swift Package，支持 macOS、iOS、tvOS 和两个模拟器平台。仓库根目录就是包目录，`Package.swift` 和 `Sources/` 只有一份。构建脚本和版本清单放在 `Scripts/`。

## 安装

在 Xcode 中添加本地包时选择包含 `Package.swift`、`Sources/` 和 `Frameworks/` 的 **CFFmpeg 根目录**，应用只需链接 `CFFmpeg` 产品。相邻项目的 SwiftPM 依赖写作 `.package(path: "../CFFmpeg")`。

`Frameworks/` 不提交到 Git。如果根目录已有 16 个 XCFramework，可直接运行 `swift build`。否则请选择一种方式准备框架：

- **只使用包**：从 GitHub Actions 的 **Build CFFmpeg** 工作流下载 `CFFmpeg-9.1-swift-package`，解开外层 artifact 后，用 `ditto -x -k CFFmpeg.zip CFFmpeg` 解到一个新的空目录，保留 macOS 动态框架的符号链接。
- **已有源码仓库**：将同版本发布包解到临时目录，只把 `Frameworks/` 移到仓库根目录，把 `Scripts/manifest.txt` 放入仓库的 `Scripts/`。更换版本时整体替换框架目录，不要合并覆盖，也不要覆盖本地源码。
- **从源码构建**：在安装 Xcode 和构建依赖后，从仓库根目录运行 `./Scripts/build.sh`。依赖版本集中在脚本顶部，运行 `./Scripts/build.sh version` 可查看 FFmpeg 版本。中间文件放入 `Scripts/build/`，所有切片组装完毕后更新根目录的 `Frameworks/`。

在包根目录验证二进制文件及 SwiftPM 构建：

```sh
grep -E '^[0-9a-f]{64}  ' Scripts/manifest.txt | shasum -a 256 -c -
swift build
```

## 使用

- `import CFFmpeg`：FFmpeg 9.1、字幕渲染接口以及 `curl_shim.h` 的 FTP/FTPS 会话和流式回调。`libavfilter.a` 和直接渲染接口共同链接单独的 `libass.a`，没有把字幕依赖再归档到滤镜库。
- `libcurl:https://…`：显式选择 FFmpeg 的 libcurl 协议。普通 `https://…` 保留 FFmpeg 的原生路径，不会因打开新协议而自动切换。libcurl 的 HTTP、HTTPS、FTP、FTPS 共用一份库。没有为每个协议各打包 TLS 实现。
- `import libsmb2`：同一包里的 libsmb2 动态框架，仅使用上游公开 API，支持目录、共享枚举和异步读取。请保留应用内嵌的 `libsmb2.framework`。SMB 不经过 libcurl。

## TLS 与验证

libcurl 通过 OpenSSL 兼容 API 链接 **AWS-LC**。`--with-openssl`、`USE_OPENSSL` 以及 `libssl.a` 和 `libcrypto.a` 的名称是该 API 的约定，不表示包含上游 OpenSSL。构建采用 AWS-LC `MinSizeRel` 和 `OPENSSL_SMALL`，不打包命令行工具或测试程序。`--with-apple-sectrust` 使用 Apple 系统信任设置，未附带 CA 文件。调用 `sp_curl_*` 时应传 `verifyTLS=1`，使用证书匹配的主机名；私有 CA 须先在设备上建立信任。

GitHub Actions 分别构建 8 个架构切片，再合并成 5 个平台变体。打包前检查框架架构、libsmb2 动态库安装名称和 FFmpeg 版本。静态归档大小不是最终应用体积，请在同一 Xcode、架构与 Release 配置下比较链接后的程序及动态框架。
