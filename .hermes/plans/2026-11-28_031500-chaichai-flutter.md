# ChaiChai Flutter（Emby Android TV 客户端）实施计划

> 状态：计划稿，未开始实施。实施时每阶段结束做一次“对照原版验收”，再进入下一阶段。

**目标**：用 Flutter 重写一个 Android TV 客户端，界面结构和功能对齐 ChaiChaiEmbyTV `v0.3.2-alpha5`（原版为 Kotlin + Compose TV）。由 GitHub Actions 产出固定签名的 APK。

**参照物**：
- `/root/Downloads/ChaiChaiEmbyTV-0.3.2-alpha5-arm64-v8a.apk`
  - SHA-256 `31468ab1…1dfb02bc7`
  - 包名 `com.dh.myembyapp`
- 原仓库只公开 README 和 Release，源码不公开。

**原则**：
- 依据原版的**行为**重新实现：页面、接口、设置项、交互流程。
- 不搬运反编译代码，不使用原版的图标和素材。

---

## 0. 现状

**`/root/work/chaichai-flutter`**
- 没有 git 仓库，只有 `lib/main.dart`，302 行。
- 已有功能只有三项：
  - 服务器模型；
  - 登录（`Users/AuthenticateByName`）；
  - `Views` 和 `Items/Latest` 列表。
- 播放用的是 `video_player`。
- 结论：只能当草稿，按本计划重建目录结构，现有代码迁入 `data/emby`。

**REA 工具包**：`/root/work/morluto/rea` 位于 `/root/work/rea`。
- 需要 Node ≥ 22.23.4，本机是 22.23.2，要先升级 Node。
- 依赖尚未安装。
- 用途：静态分析原版 APK（DEX、Manifest、资源），产出取证结论。
- 原版 APK 不放进新仓库。

**已从 APK 取得的证据（字符串和类名层面）**

Emby 接口：
- `Users/{id}/Views`、`Users/{id}/Items`、`Items/Latest`、`Items/Resume`、`Users/{id}/Items/{itemId}`
- `Shows/{id}/Seasons`、`Shows/{id}/Episodes`
- `Items/{id}/Similar`、`Items/{id}/PlaybackInfo`、`Items/Counts`
- `Sessions/Playing`、`Sessions/Playing/Progress`、`Sessions/Playing/Stopped`
- `Users/{id}/Configuration`

弹幕（弹弹play 兼容接口）：
- `api/v2/match`、`api/v2/search/episodes`、`api/v2/bangumi/{animeId}`、`api/v2/comment/{episodeId}`
- 配置类 `DandanplayAuthConfig`

手机扫码配置（基于 NanoHTTPD）：
- 服务器、备用线路、弹幕 API、弹幕手动搜索、搜索输入
- 在线字幕配置和搜索、代理、服务器图标库、字幕字体上传、WebDAV 同步

其他模块：
- 聚合搜索与“聚合视界”（AggregateHub，跨服务器）
- 多服版本（`OtherServerResource*`）
- Trakt：设备码授权、scrobble、历史同步
- 片头片尾：外部 API、手动或自动标记、跳过
- ASSRT 在线字幕
- DLNA 投屏，作为接收端（`DlnaService`/`DlnaHttpServer`）
- 应用内更新安装
- 直播频道（`LiveTvProgram`）

播放器：
- Media3 + FFmpeg，以及 mpv（`MPVLib`）两种内核，libass 渲染字幕。
- 涉及的模型有 `DeviceProfile`/`CodecProfile`，以及转码质量、版本、音轨和字幕优先级规则。
- 记忆功能：音轨、视频版本、弹幕、片头片尾、播放位置。

外观：
- 主题预设：子夜深蓝、曜石暗紫、余烬暗橙、松影暗绿、石墨深灰、纯黑、樱语柔粉、晨雾蔚蓝、春芽薄荷、杏霞晨光、珊瑚轻霞、鸢尾晴岚、夜幕品红、素白等。
- 卡片尺寸等级。
- 系统时间和网速显示，及其位置。

---

## 1. 技术栈与架构

**技术栈**

| 领域 | 选型（均为公开依赖） | 说明 |
|---|---|---|
| 状态与依赖注入 | `flutter_riverpod` | 每个页面一个 Notifier，对应原版的 ViewModel |
| 路由 | `go_router` | 对应原版的页面栈；返回键语义统一处理 |
| 网络 | `dio` | 统一注入 Emby `X-Emby-Authorization`；支持代理和忽略证书错误（逐个服务器开关） |
| 模型 | `freezed` + `json_serializable` | 对应原版 `data/model` 的 121 个类，按需实现 |
| 本地存储 | `shared_preferences`、`flutter_secure_storage`、`drift`（SQLite） | 设置、令牌、播放与弹幕记忆分开存 |
| 图片 | `cached_network_image` | 海报、背景图、Logo 按 tag 缓存 |
| 播放器 | `media_kit` + `media_kit_video` + `media_kit_libs_android_video` | libmpv 内核，对应原版 mpv 引擎；ASS/SSA 由 libass 渲染，支持音轨、字幕、倍速、字幕延迟 |
| 弹幕 | `canvas_danmaku`；不满足时用自绘 `CustomPainter` | 对应原版快手 AkDanmaku（滚动、顶部、底部，密度和速度可调） |
| 手机扫码配置 | `shelf` + `shelf_router` + `qr_flutter` | 电视端只在局域网内起服务，用一次性 token；网页随 APK 内置，不依赖 CDN |
| WebDAV | `webdav_client` | 备份和同步设置 |
| DLNA 接收 | 自研：SSDP（`RawDatagramSocket`）+ `shelf` 实现 AVTransport | 放到最后一个阶段 |
| 字体 | `chinese_font_library` | 中文字重和字体回退 |

播放内核说明：
- 原版有 Media3 和 mpv 两个内核；Flutter 端以 media_kit（mpv）为主。
- 第二内核 Media3（`flutter_tv_media3`）作为可选项，在 P4 末尾评估。如果评估不过，设置页如实只提供 mpv。

**目录结构**

```
lib/
  app/        router.dart, theme/（主题预设）, focus/（D-Pad 焦点组件）
  data/
    emby/     api/, models/, auth, device_profile.dart
    danmaku/  dandanplay 客户端, matcher
    trakt/  subtitles/assrt/  introoutro/  webdav/  proxy/
    store/    prefs, secure, drift 数据库（各类记忆）
  features/
    servers/  home/  library/  detail/  search/  aggregate/  person/
    player/   danmaku/  settings/  phone_config/  dlna/  update/  livetv/
assets/phone/           手机配置网页（HTML/JS/CSS）
test/                   单元测试和 widget 测试
.github/workflows/android.yml
```

---

## 2. 阶段与任务

每个阶段的验收都包括：
- 对照原版录屏或截图的同一流程；
- `flutter analyze` 无问题；
- 本阶段新增测试通过；
- CI 出包。

### P0：取证台账（REA 工具包）

**目标**：拿到一份“原版功能 → 证据 → 本项目实现位置”的对照表，作为后续验收的唯一依据。

1. 升级 Node 到 ≥ 22.23.4，在 `/root/work/rea` 安装依赖，执行 `node scripts/rea.mjs --help` 确认可用。
2. 用 REA 对 APK 跑以下分析：Manifest、权限和组件；DEX 类与方法清单；字符串和资源；NanoHTTPD 路由表；Retrofit 注解（接口路径和参数）。
3. 将结果整理为 `docs/parity/feature-ledger.md`，每个功能一行：页面或模块、原版证据（类名、字符串、接口）、优先级（P1–P6）、验收方式。
4. 将结果整理为 `docs/parity/settings-ledger.md`：原版所有设置项，包括名称、取值和默认值。
5. 将结果整理为 `docs/parity/phone-config-routes.md`：每个扫码页的字段和提交格式。
6. 准备一台 Emby 测试服务器：用 docker 起 `emby/embyserver`，挂载少量合法测试视频（片源见 §5 开放问题 4）。也可以用你提供的服务器。

**验收**：三份台账完成。台账里的每个功能都有明确归属：属于某个阶段，或标注“不做 + 理由”。

### P1：工程骨架与发布链

1. `git init`，新建 GitHub 仓库（名称待确认），加入 `.gitignore`，不提交原版 APK 和任何密钥。
2. 新建 Flutter 工程配置：
   - `applicationId` 用新的包名（待确认），`minSdk 21`。
   - Manifest 声明 `LEANBACK_LAUNCHER`、`android.software.leanback`（`required=false`）和 banner。
3. 主题系统：
   - 14 套主题预设，配色参照原版名称自行设计；
   - 卡片尺寸 3 档；
   - 支持深色和浅色背景风格。
4. 焦点组件：
   - `TvFocusable` 负责放大、描边和自动滚动到可见；
   - `TvRow` 是横向海报行，左右移动时保持记忆位置；
   - 统一处理返回键，首页双击返回才退出。
5. 发布链：
   - CI（`actions/checkout@v7`、`upload-artifact@v7`，均为 Node 24 版本）执行 analyze、test、`flutter build apk --split-per-abi`，产出 arm64-v8a 和 armeabi-v7a。
   - 新生成固定 keystore，存入 GitHub Secrets；CI 校验签名证书 SHA-256，不一致就失败。
   - 产物超过 50 MB 时，用 Release 链接交付。

**验收**：空壳 App 在 960×540dp 截图审查通过，CI 产出两个已签名 APK。

### P2：服务器管理与登录

1. 服务器列表页：
   - 多服务器的添加、编辑、删除、排序；
   - 测延迟（`ServerPingState`），显示通、不通和耗时；
   - 每个服务器可设别名和图标，图标库可以扫码导入。
2. 字段：协议、主机、端口、路径、用户名、密码、忽略证书错误。地址统一规范化（参照 `NormalizedServerEndpoint`）。
3. 备用线路：一个服务器可配置多条线路，可手动切换，主线路失败时自动回退。
4. 登录用 `AuthenticateByName`，令牌存 secure storage。收到 401 时提示重新登录，对应 `UnauthorizedNotifier`。
5. 扫码配置（共用基础）：
   - `phone_config` 服务只绑定局域网 IP，用一次性 token，空闲超时后关闭；
   - 网页适配手机，内容随 APK 打包。
   - 本阶段先做“服务器”和“备用线路”两个配置页。

**验收**：用测试服和备用线路完成添加、登录、切换线路；手机扫码添加服务器成功；断网时提示正确。

### P3：浏览

1. 首页：
   - 继续观看（`Items/Resume`）；
   - 我的媒体（`Views`）；
   - 每个媒体库的最新（`Items/Latest`）；
   - 收藏；
   - 顶部显示服务器切换、搜索、设置、时间和网速。
2. 媒体库页：
   - 海报网格分页加载（`Users/{id}/Items`）；
   - 排序：标题正序和倒序、添加时间、发行年份、评分；
   - 合集。
3. 详情页：
   - 背景图、Logo、评分（IMDb 和社区评分）、简介、媒体信息（分辨率、编码、动态范围、音轨、字幕）；
   - 多版本选择、季和选集、演职人员、类似作品（`Similar`）、所属合集；
   - 已观看和收藏标记（`UserData`）。
4. 人物页：作品列表。
5. 搜索：
   - 输入方式有三种：遥控器、扫码输入（`SearchInputServer`）、云端联想（`IqiyiSuggestApi`，可关闭）；
   - 保留搜索历史。
6. 聚合搜索和聚合视界：
   - 对所有服务器并发查询，结果合并；
   - 排序方式见 `AggregateResultSortMode`；
   - 详情页里提供“多服版本”入口。

**验收**：在测试服上逐项对照原版截图；焦点在任何页面都不会丢失；翻页到 500 个条目以上保持流畅，用 profile 模式实测。

### P4：播放器

1. PlaybackInfo：
   - 按 `DeviceProfile` 判断直接播放、直连 Path 或转码；
   - 转码质量可选（原画到各档码率）。
2. 版本、音轨、字幕的优先级规则：
   - 按语言、编码、格式、分辨率排序（台账中的各个 `*PrioritySettings`）；
   - 记住用户上次的选择。
3. 播放界面：
   - 进度条、快进快退、倍速、音轨和字幕选择、版本切换、章节；
   - 显示模式：自动、拉伸、裁切；
   - 状态信息：网速、时间、媒体信息面板。
4. 字幕：
   - 外挂字幕和内封字幕；
   - 延迟、大小、颜色、垂直偏移；
   - 字体导入（扫码上传）。
5. 进度上报：`Sessions/Playing`、`Progress`（定时）、`Stopped`。续播位置和“播放第 N 集”都按服务器端状态。
6. 下一集：自动连播，并提前预加载（`NextEpisodePreloadTarget`）。
7. 片头片尾：
   - 支持手动标记、自动标记和外部 API；
   - 跳过提示的时间阈值可设置；
   - 标记按剧集记忆。
8. 错误恢复：
   - 失败后可重试、切换线路、改为转码播放；
   - 错误详情面板显示请求 URL、状态码等调试信息。
9. 第二内核（Media3）可行性评估，见 §1。

**验收**：覆盖以下片源并逐项实测：H.264、HEVC 10bit、HDR、多音轨、ASS 特效字幕、SRT 外挂字幕，以及需要转码的格式。进度在 Emby 网页端可见；连播、跳过片头和续播都正确。

### P5：弹幕

1. 弹幕 API：最多 5 个弹弹play 兼容 API，可分别启用、调整顺序和测试连接；扫码配置。
2. 匹配：
   - 自动匹配：用文件名、时长、hash 调 `api/v2/match`；
   - 积极匹配和手动搜索：`search/episodes`，支持扫码输入关键字；
   - 匹配结果按剧集记忆（`DanmakuMemory`）。
3. 渲染：
   - 滚动、顶部、底部三种弹幕；
   - 可调大小、速度、透明度、显示区域、密度；
   - 可调延迟，可简繁转换，可按类型屏蔽。
4. 播放器里的弹幕菜单：开关、来源信息（弹幕池、条数）、重新匹配。

**验收**：一部番剧连续播放 3 集都能自动匹配；1080p 下 3000 条弹幕的片段帧率不低于 50（用 profile 实测）；暂停、拖动和倍速时弹幕同步。

### P6：扩展功能

按台账逐项实现；不做的条目在台账标注理由。

1. 代理：HTTP 和 SOCKS5，可为全局或单个服务器开启，扫码配置。
2. 在线字幕：ASSRT 搜索和下载，扫码配置 API 和输入关键字。
3. Trakt：设备码授权、播放时 scrobble、历史和进度同步。
4. WebDAV：备份和恢复全部设置，冲突时提示覆盖。
5. DLNA 接收端：SSDP 广播，AVTransport 的 SetURI、Play、Pause、Seek、Stop，投屏内容交给本播放器播放。
6. 直播频道：频道列表、节目单、播放。
7. 应用内更新：检查 GitHub Release，下载后调起系统安装（`REQUEST_INSTALL_PACKAGES`）。
8. 设置页对齐原版：外观、播放、解码、缓冲、字幕、弹幕、跳过、网络、关于，以及清除缓存。

### P7：总验收与交付

1. 用功能台账逐行勾选，附截图或录屏作为证据。
2. 真机或模拟器（Android TV API 30、1080p）完成全流程实测。
3. 性能：首页冷启动、海报滚动、播放起播时间、弹幕帧率，每项都给出可复算的数据。
4. 安全：
   - 扫码服务只在局域网可达，token 只能用一次；
   - 日志不输出令牌和密码；
   - 推送前扫描仓库，确认没有凭据和真实服务器地址。
5. 发 Release：附 APK SHA-256 和签名证书 SHA-256。

---

## 3. 验证方式（遵守资源规则）

- 禁止 pytest，包括通过任何包装或间接方式运行。
- 本地允许：`flutter analyze`、单文件的 `flutter test`（单并发）、`dart format`。
- Emby 测试服用 docker 起一个容器，用完即停。
- 每次在本地跑测试或测试服之前，先说明范围并取得同意。
- APK 只在 GitHub Actions 构建，因为本机没有 Android SDK。
- 推送和触发 CI 都要你明确同意。
- 真机或模拟器的 D-Pad、播放、弹幕实测要有截图或录屏为证；做不到的标注“未实测”。

---

## 4. 风险

| 风险 | 影响 | 对策 |
|---|---|---|
| Flutter 的 Compose 风格还原度不足 | 视觉差异 | P1 先定视觉规范，用截图对照，让你过目确认后再铺开 |
| media_kit 在低端电视上硬解兼容性差 | 部分片源卡顿或黑屏 | 提供硬解和软解切换；评估 Media3 第二内核 |
| 弹幕在 Flutter 渲染时掉帧 | 高密度时卡顿 | 只用 CustomPainter 加文字缓存；P5 设性能门槛 |
| 原版功能多（P6 量大） | 工期长 | 按优先级分批发布，每阶段都可单独使用 |
| APK 体积（libmpv 约 30 MB） | 超过 Telegram 50 MB 附件上限 | 按 ABI 分包；用 Release 链接交付 |
| 本机 Node 版本过旧，REA 无法运行 | P0 受阻 | 先升级 Node；不行就退回 apktool 加 dex 字符串分析，并在台账里注明 |

---

## 5. 开放问题（开工前需要你确认）

1. **仓库与签名**：新建 `preauthn1/chaichai-tv`，新生成一把固定签名 keystore，可以吗？
2. **应用名、包名、图标**：沿用“柴柴TV”这个名字，还是另起名字？包名建议 `io.chaichai.tv`，图标自己设计。
3. **ABI**：同时出 arm64-v8a 和 armeabi-v7a 吗？原版建议电视优先用 v7a。
4. **测试服**：你有可用的 Emby 服务器和弹幕 API 吗？没有的话我用 docker 起一个 Emby，片源用公开授权的测试视频，比如 Big Buck Bunny。
5. **P6 优先级**：DLNA、Trakt、WebDAV、直播、在线字幕都做，还是有些可以砍掉？
