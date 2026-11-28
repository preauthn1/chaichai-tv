<p align="center">
  <img src="readme/assets/hero.jpg" width="100%" alt="柴柴TV：Emby / Jellyfin 的 Android TV 客户端，遥控器优先，支持弹幕和手机扫码配置">
</p>

# 柴柴TV

柴柴TV 是 Emby 和 Jellyfin 的 Android TV 客户端。整个界面按遥控器方向键设计；需要打字的地方（服务器地址、订阅、弹幕源、WebDAV 等）都可以在电视上显示二维码，用手机打开网页填写。

[下载最新 APK](https://github.com/preauthn1/chaichai-tv/releases) · [功能对照表](docs/parity/feature-ledger.md)

> [!NOTE]
> 本项目参照 [ChaiChaiEmbyTV](https://github.com/dh374374/ChaiChaiEmbyTV) 的功能独立实现，不包含原版代码。应用图标沿用上游的柴犬图标。仓库里没有内置任何第三方服务的密钥：弹弹play、Trakt 和 ASSRT 都需要你填写自己的凭据。

## 能做什么

- **浏览与播放**：服务器列表与备用线路、首页（继续观看、我的媒体、各库最新）、媒体库排序筛选、详情页（选季、选集、版本、音轨、字幕）、演员页、直播频道。
- **播放器**：mpv 内核（media_kit），可在设置里切换为 Media3。支持直放、按码率转码、跳过片头片尾（章节、IntroDB、TheIntroDB 或手动标记）、自动下一集、按住确认键临时倍速。
- **弹幕**：兼容弹弹play v2 接口，最多配置 5 个弹幕源，按顺序匹配，会记住每部剧的匹配结果。
- **多服务器**：聚合搜索和跨服务器版本，可以用另一台服务器上的版本播放同一部影片。
- **手机控制**：电视显示一次性二维码。手机扫码后可以修改全部 129 项设置，管理服务器、弹幕源、字幕字体和节点，也可以把搜索词或播放地址推送到电视。
- **应用内 mihomo**：内置官方 mihomo v1.19.34 核心，只给本应用自己的请求使用。
- **其他**：Trakt 进度同步、WebDAV 备份恢复、DLNA 投屏接收、14 套深浅色主题、应用内更新。

## 安装

1. 在 [Releases](https://github.com/preauthn1/chaichai-tv/releases) 下载 APK。大多数电视和盒子用 `arm64-v8a`，老旧的 32 位盒子用 `armeabi-v7a`。
2. 通过 U 盘、局域网文件管理器或 `adb install` 安装到电视上。系统要求 Android 6.0（API 23）及以上。
3. 打开应用，选择「扫码添加」，用手机扫码后填写服务器地址和账号，电视会自动登录。

所有版本都用同一把签名，可以直接覆盖升级。证书 SHA-256：

```text
a9211d4bd95eb40d3800dba094ac35374586dc81cd192e11450925f4c503f2c2
```

## 电视和手机如何配合

<p align="center">
  <img src="readme/assets/architecture.svg" width="100%" alt="架构：手机浏览器扫码连接电视上的手机控制服务；柴柴TV 应用访问 Emby 或 Jellyfin 与弹幕 API，可选经由仅本机的 mihomo 出口">
</p>

手机只和电视上的手机控制服务通信，修改的是电视上的设置。柴柴TV 直接访问媒体服务器和弹幕 API。在「设置 › 网络与代理」把出口改为 mihomo 后，这些请求才会经过本机的 mihomo 核心。

## 手机控制

在设置、服务器列表、搜索页或播放器里选「用手机设置」或「扫码」，电视就会显示二维码。

- 每个二维码只能配对一次，用过后自动刷新。电视上可以随时断开所有手机。
- 连续失败会暂时锁定来源 IP。空闲 30 分钟后服务自动关闭（可在设置中改为 5 到 240 分钟）。
- 已保存的密码不会回显到手机上，只显示「已设置」。

> [!WARNING]
> 手机控制页使用明文 HTTP，只在可信的家庭局域网中开启。它默认不随应用启动。

## mihomo 节点

在手机控制页的「节点」里填写 Clash 订阅地址，或粘贴完整配置，然后在电视或手机上选择节点、测速。

- 核心以应用自带文件的形式安装，每次启动前都会核对 SHA-256，不一致就拒绝运行。
- 无论配置里写了什么，启动前都会改成只在本机监听、带随机密码的单个端口。其他端口、监听器、TUN、DNS 监听和局域网访问全部去掉，控制接口也只在本机，并使用随机密钥。
- 配置先用 `mihomo -t` 校验，通过后才替换当前配置；校验失败就继续用原来的。
- 不使用 VpnService，不修改系统代理。电视上的其他应用不受影响。

## 构建

APK 由 GitHub Actions 构建，见 [`.github/workflows/android.yml`](.github/workflows/android.yml)：

1. `flutter analyze` 和单元测试。
2. 下载 mihomo v1.19.34，按 [`tool/fetch_mihomo.sh`](tool/fetch_mihomo.sh) 里固定的哈希校验后放入 `jniLibs`。
3. 分 ABI 构建 release APK。核对签名证书、内置核心的哈希和清单中的电视启动项，任一项不符就失败。
4. 推送 `v*` 标签时发布 Release。

本地开发需要 Flutter 3.50 或更新版本：

```bash
flutter pub get
flutter analyze
flutter test
```

在本地构建 release 需要自己的 `android/key.properties`。缺少时 release 构建会直接报错，不会改用调试签名。

## 状态

早期预览版（`v0.1.0-alpha1`）。代码检查、单元测试和 CI 构建已经通过，但还没有在真实电视和真实 Emby 服务器上做完整的验收。已知缺口记录在[功能对照表](docs/parity/feature-ledger.md)中：

- 备用线路的扫码导入与自动获取
- 更换服务器图标
- 外部播放器
- 崩溃后的提示
