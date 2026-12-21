# CFFmpeg

Apple 播放器用的本地 Swift Package。构建产物针对 macOS、iOS、tvOS 和两个模拟器平台，版本锁定在 `Scripts/versions.sh`。源码仓库不包含预编译框架；请使用 **Build CFFmpeg** 工作流的 `CFFmpeg-9.1-swift-package` 产物。

## 安装

下载并解开 GitHub Actions 的外层 artifact，得到 `CFFmpeg.zip`。在空目录用 `ditto -x -k CFFmpeg.zip .` 解包，保留 macOS 动态框架的符号链接。检查 `dist/manifest.txt`，将整个 `dist` 目录作为本地 Swift 包安装（StarPlayer 约定路径为 `../CFFmpeg/dist/CFFmpeg`）。不要把新文件覆盖到旧框架目录中。应用只需添加 `CFFmpeg` 产品。

- `import CFFmpeg`：FFmpeg 9.1、字幕渲染接口以及 `curl_shim.h` 的 FTP/FTPS 会话和流式回调。`libavfilter.a` 和直接渲染接口共同链接单独的 `libass.a`，没有把字幕依赖再归档到滤镜库。
- `libcurl:https://…`：显式选择 FFmpeg 的 libcurl 协议。普通 `https://…` 保留 FFmpeg 的原生路径，不会因打开新协议而自动切换。libcurl 的 HTTP、HTTPS、FTP、FTPS 共用一份库。没有为每个协议各打包 TLS 实现。
- `import libsmb2`：同一包里的 libsmb2 动态框架，支持目录、共享枚举和异步读取。请保留应用内嵌的 `libsmb2.framework`。SMB 不经过 libcurl。私有结构只在构建框架时用于只读诊断，不属于 Swift ABI。

## TLS 与验证

libcurl 通过 OpenSSL 兼容 API 链接 **AWS-LC**。`--with-openssl`、`USE_OPENSSL` 以及 `libssl.a` 和 `libcrypto.a` 的名称是该 API 的约定，不表示包含上游 OpenSSL。构建采用 AWS-LC `MinSizeRel` 和 `OPENSSL_SMALL`，不打包命令行工具或测试程序。`--with-apple-sectrust` 使用 Apple 系统信任设置，未附带 CA 文件。调用 `sp_curl_*` 时应传 `verifyTLS=1`，使用证书匹配的主机名；私有 CA 须先在设备上建立信任。

GitHub Actions 分别构建 8 个架构切片，再合并成 5 个平台变体。检查每个架构上的 FFmpeg 配置、AWS-LC 和 SecTrust 探测结果，并以 SwiftPM 消费者身份验证 macOS 运行时和 TLS。CI 使用独立的命令行工具临时生成不受信任的测试证书；该工具不与应用链接。静态归档大小不是最终应用体积，请在同一 Xcode、架构与 Release 配置下比较链接后的程序及动态框架。
