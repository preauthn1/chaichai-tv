# 柴柴TV · Android TV 代码审计

分支 `codex/tv-audit`，基线 `afd22892c9b533031a072a34b3d54ae1f55674e3`，修复代码截至 `5a74ed0`。基线逐文件读取 66 个文件、13,401 行。交付范围共有 69 个文件，其中新增图片请求处理、凭据脱敏和集成回归测试三个文件。原版行为以 `docs/parity/*.md` 和 `.hermes/plans/*.md` 交叉核对。

## 审计结果

共 41 项发现，P0 阻断 1 项、P1 主要 27 项、P2 次要 13 项，均已在下列提交中修复。位置使用基线文件和行号，便于对照原问题。同一问题涉及多个路径时，列出一个定位入口。设备相关结果见文末真机验收项。

| ID | 严重性 | 基线位置 | 电视用户的体验 | 原因 | 修复 | 修复提交 |
|---|---|---|---|---|---|---|
| TV-01 | P0 | `lib/features/player/playback.dart:238` | 播放第三方直链或跳转 CDN 时，外部服务可能收到媒体服务器的登录凭据。 | 播放器全局复用了 Emby 请求头。 | 只给服务端自有的源站和路径附加 URL 认证，播放器跨主机请求只带通用头。 | `a1695a3` |
| TV-02 | P1 | `lib/features/settings/mihomo_service.dart:36` | 订阅地址、完整代理配置和 Trakt 授权留在普通偏好文件。 | 这些值绕过安全设置存储。 | 启动时迁入安全存储，写入成功后删除旧值。 | `a1695a3` |
| TV-03 | P1 | `lib/features/player/player_page.dart:392` | 播放报错、请求 URL 或日志可能在客厅屏幕显示令牌。 | 不同错误出口使用原始异常或只遮盖一种查询参数。 | 显示、通知和日志缓冲统一脱敏，并限制诊断缓存。 | `a1695a3`、`490aee9` |
| TV-04 | P1 | `lib/app/app_state.dart:115` | 选了代理却可能直连，海报和 WebDAV 也可能走错出口。 | 未就绪与直连共用 null，部分客户端独立创建，生成的规则总是绕过私网。 | 按请求和设置选代理，客户端打开连接前检查可用性，图片跳转重新选路。 | `a1695a3`、`8869a64` |
| TV-05 | P1 | `android/app/src/main/kotlin/io/chaichai/tv/MainActivity.kt:187` | 导入代理配置可能留下额外入站项，控制接口也占用第二个 TCP 端口。 | 逐项删除配置键，控制器监听 TCP。 | 原生只保留允许的出站配置，强制认证的 IPv4 回环 mixed 端口、私有 Unix 控制套接字、无 TUN 和仅 IP 的 DNS。 | `a1695a3`、`8869a64` |
| TV-06 | P1 | `android/app/src/main/kotlin/io/chaichai/tv/MainActivity.kt:220` | 代理校验失败后可能遗留配置，提供者错误也可能写入磁盘日志。 | 临时文件清理在正常路径，核心输出写入文件。 | 校验结束用 finally 清理，诊断返回固定文案，核心输出丢弃，兼容旧 Android 的进程 API。 | `a1695a3`、`8869a64` |
| TV-07 | P1 | `lib/data/emby/emby_client.dart:406` | 带路径前缀或显式端口的服务器能登录却无法播放；部分 Jellyfin 地址登录失败。 | 绝对媒体 URL 直接返回、端口和前缀处理不一致，首次探测只走 Emby 入口。 | 保留规范端口与 IPv6，处理同源路径、认证参数及 Jellyfin 的 404 探测回退。 | `a1695a3`、`8869a64` |
| TV-08 | P1 | `lib/features/servers/server_edit_page.dart:89` | 修改服务器地址或账户后，旧登录可能被用于新目标。 | 使会话失效的条件没有覆盖全部端点变化。 | 电视编辑及手机编辑按主地址、路径和账户变化清除旧会话。 | `a1695a3` |
| TV-09 | P1 | `lib/features/player/media_relay.dart:46` | 长时间代理播放可能积压内存，或在离开后留下连接。 | 拷贝未等下游排空，连接可在关闭过程中完成，认证比较也忽略了大小写。 | 逐块等待写入、关闭期间丢弃迟到连接，精确匹配凭据并替换每次 HTTP 请求的代理认证。 | `a1695a3`、`8869a64` |
| TV-10 | P1 | `lib/app/ui/tv_widgets.dart:53` | 禁用控件仍可能抢焦点，混用 Enter 和 OK 的两次事件也可能激活。 | 按下状态只存时间，子控件可能独立获焦；设置行使用另一套激活逻辑。 | 匹配同一控件和逻辑键的按下／松开，隔离子焦点，禁用项移出遍历，保留长按。 | `5e3bbf1` |
| TV-11 | P1 | `lib/app/ui/tv_widgets.dart:408` | 打开长列表时当前选项可能不在屏内；退出编辑弹窗期间可能访问已释放的控制器。 | 选项未定位到选中项，控件销毁早于路由退场。 | 懒加载侧栏定位并聚焦当前项，等待根导航器弹窗退场再释放；长文支持方向键翻阅。 | `5e3bbf1` |
| TV-12 | P1 | `lib/app/ui/tv_widgets.dart:293` | 方向键导航可能误入编辑，完成输入后焦点可能消失。 | 输入插件接管激活及焦点，部分原生输入路径忽略 Flutter 的焦点控制。 | 静态输入框接收完整 OK 后挂载编辑器，提交或退出回到原位，兼容原生 EditText。 | `8869a64`、`5e3bbf1` |
| TV-13 | P1 | `lib/features/home/home_page.dart:185` | 根导航器覆盖首页时可能出现退出提示；删除最后一项后遥控器可能找不到下一目标。 | 嵌套导航存在两个当前路由，旧的焦点修复只在换页后运行。 | 校验根和内层路由及返回栈，在焦点退回 scope 时重新定位，最后一个服务器删除后聚焦“添加服务器”。 | `5e3bbf1`、`490aee9` |
| TV-14 | P1 | `lib/features/library/library_page.dart:43` | 快速更改筛选时结果会空白或显示旧数据，下一页失败时难以重试。 | 旧请求占用加载标记或覆盖新请求，出错后分页状态不完整。 | 按请求代次隔离结果和加载状态，保留筛选入口，已载入部分可单独重试。 | `5e3bbf1` |
| TV-15 | P1 | `lib/features/home/home_data.dart:67` | 换账号启动时可能看到上一位用户的观看数据，大型库会拖慢首页。 | 快照使用整份 API 数据，仅按服务器区分，每个库同时发起请求。 | 按账号校验，只持久化卡片字段，单份限 512 KiB，最多三个库并行加载。 | `8869a64`、`5e3bbf1` |
| TV-16 | P1 | `lib/features/detail/detail_page.dart:48` | 从聚合搜索打开人物或合集可能进入错误的服务器；返回详情可能丢失原选中位置。 | 部分子路由依赖活动服务器，已删除的服务器会回退或强制解包；未等待播放页返回。 | 携带来源服务器，详情独立持有客户端，回到浏览层后恢复启动控件并刷新进度，兼容中途更换集数。 | `5e3bbf1`、`490aee9`、`5a74ed0` |
| TV-17 | P1 | `lib/features/search/search_view.dart:97` | 扫码输入可能跳走或重复搜索，稍早的慢搜索可能覆盖最后输入。 | 手机和页面都负责导航，异步搜索缺少代次。 | 打开扫码的页面接收一次返回值，搜索只显示最新请求。 | `8869a64`、`5e3bbf1` |
| TV-18 | P1 | `lib/app/router.dart:29` | 系统回收后会丢失浏览位置；直接恢复外部媒体链接会把签名 URL 带进路由状态。 | 路由没有恢复作用域，推送链接直接放在路由参数。 | 启用根、Shell 和应用恢复作用域；媒体库播放按条目保存后台进度，推送链接仅用内存标识。 | `8869a64`、`490aee9` |
| TV-19 | P1 | `lib/features/player/player_page.dart:572` | 返回可直接离开有控制栏的播放器，也可能多按一次才退出。 | 二次退出逻辑与浮层各自处理返回，未协调 seek 预览、长按和菜单。 | 当前弹层优先，依次收起提示或控制栏再离开，清理待处理长按与预览。 | `490aee9` |
| TV-20 | P1 | `lib/features/player/player_page.dart:492` | 快速连按方向键会造成跳进度，长按 OK 后失焦可能停在倍速。 | 重复事件没有频率限制，倍速状态依赖松键。 | 限制重复频率、合并 seek、长按加速；失焦或后台时恢复所选倍速。 | `490aee9` |
| TV-21 | P1 | `lib/features/player/player_page.dart:137` | 按 Home 后可能继续出声，退出后服务端播放或直播会话可能未及时关闭。 | 加载完成时未考虑后台，异步停止上报与释放客户端竞争。 | 后台暂停并记录位置，控制 wakelock，管理上报定时器，释放与换流共享同一个停止上报任务。 | `490aee9`、`5a74ed0` |
| TV-22 | P1 | `lib/features/player/playback.dart:255` | 可以直放的片源可能进入错误分支，串流被报为直放，选中的音轨或续播点可能无效。 | 缺少能力区分，媒体流对象按实例比较；恢复偏好未执行，转码使用另一条时间轴。 | 按能力和选择生成播放方案，回报真实方法，按流索引选轨，续播或从头播放统一使用完整时间轴。 | `a1695a3`、`8869a64`、`490aee9` |
| TV-23 | P1 | `lib/features/player/media3_engine.dart:93` | Media3 播放尚未退出，Flutter 就释放客户端；媒体代理也可能被绕过。 | 启动 Activity 的 Future 被当成播放结束，插件没有应用代理入口。 | 等待销毁事件并回收会话，配置媒体代理时改用 mpv 并提示。 | `490aee9` |
| TV-24 | P1 | `lib/features/player/player_page.dart:49` | 手机推送链接或 DLNA 播放可能报初始化错误，投屏端暂停或停止与实际播放不同步。 | 推送没有服务器对象，控制命令只更新 DLNA 状态字段。 | 支持无服务器播放，传递播放、暂停、停止和音量，向投屏端报告实际进度。 | `8869a64`、`490aee9` |
| TV-25 | P1 | `lib/features/phone_config/console_server.dart:106` | 显式指定监听地址时可偏离局域网约束；隐私浏览模式下扫码可能无法使用。 | 默认选址已经筛选私网，但显式地址绕过同一检查；网页假设 sessionStorage 总是可用。 | 限制私有 IPv4；会话存储失败可退回内存；重新扫码可完成配对，撤销立即生效。 | `8869a64` |
| TV-26 | P1 | `lib/features/settings/fonts.dart:30` | 手机上传大字幕字体时，低内存电视可能卡住或留下半个文件。 | 上传数据先在内存拼接、直接写目标文件；编码后的文件名被重复解码。 | 限制输入并流式写入临时文件，完成后重命名，异常清理临时文件。 | `8869a64` |
| TV-27 | P1 | `lib/data/danmaku/danmaku_api.dart:220` | 第三方弹幕匹配可能收到媒体链接的签名参数。 | 用斜线切分完整地址，最后一段包含查询串。 | HTTP 媒体地址只用 URL 路径中的文件名做匹配。 | `8869a64` |
| TV-28 | P1 | `lib/data/store/server_store.dart:106` | 恢复默认的无密码备份可能让本机已登录的服务器掉线。 | 导入会用缺少凭据的新对象覆盖现有安全存储条目。 | 仅在账户、主地址和所选线路一致且备份省略凭据时复用本机会话，保存经过同一写入队列。 | `8968483` |
| TV-29 | P2 | `lib/app/router.dart:161` | 看静态首页时外壳每秒重建；4K 的安全边距占比太小，长服务器名会挤压工具栏。 | 时钟在 Shell 调用 setState，边距写死，标题宽度未约束。 | 独立刷新时钟，为角标留空间，按屏幕计算 overscan，限制长标题及卡片文字。 | `5e3bbf1`、`490aee9` |
| TV-30 | P2 | `lib/app/ui/tv_widgets.dart:196` | 海报墙解码接近原图，同一图片路径在不同登录下可能复用旧缓存。 | 解码未按显示尺寸限制，默认缓存键不区分鉴权。 | 限定解码宽度、总缓存和并行下载数，按认证上下文区分键，清缓存仅清图片缓存。 | `a1695a3`、`5e3bbf1` |
| TV-31 | P2 | `lib/features/aggregate/aggregate_search.dart:39` | 跨服搜索显示首屏前要等待许多额外网络请求。 | 对每服最多三十个命中逐个取详情以显示版本信息。 | 搜索直接请求所需字段，按需建立传输客户端。 | `8869a64`、`5e3bbf1` |
| TV-32 | P2 | `lib/features/settings/mihomo_page.dart:255` | 订阅较大时节点页卡顿，部分组中的节点点了无法切换。 | Wrap 一次创建全部节点，单节点选择只查主策略组。 | 用可定位、懒加载的选择器浏览；匹配含该节点的可选组，保留显式策略组选择。 | `5e3bbf1` |
| TV-33 | P2 | `lib/features/livetv/livetv_page.dart:40` | 直播频道超过首批或演员作品超过首批时，后面的内容无法访问。 | 页面只请求固定大小的第一页，无后续入口。 | 增加分页和重试，直播支持数字键选台，按需继续查找。 | `8869a64`、`5e3bbf1` |
| TV-34 | P2 | `lib/features/dlna/dlna_service.dart:56` | 部分 Wi-Fi 盒子发现不了电视；切换投屏设置可能遗留套接字。 | 未持有 Android 多播锁，设备标识不符合 UUID 格式，启停并发和部分失败未清理。 | 按接收器生命周期取得及释放多播锁，生成有效 UUID，串行启停，限制读取请求大小。 | `8869a64` |
| TV-35 | P2 | `lib/data/extra/update.dart:55` | 更新可能下载错误架构的 APK，清缓存还可能删除正在下载的安装包。 | 找不到匹配 ABI 就取第一个附件，安装共享目录和缓存清除范围过大。 | 仅选择匹配或 universal APK，将安装路径限制为专用文件，缓存清理仅针对缓存管理器。 | `a1695a3` |
| TV-36 | P2 | `android/app/src/main/AndroidManifest.xml:9` | 电视专用应用仍声明可供普通启动器使用；代码校验任务也持有仓库写权限。 | Leanback 可选并注册手机启动器，工作流全局权限为写。 | 仅注册必需的 Leanback 入口，保留 banner 和无触屏支持；构建投递任务单独取得写权限。 | `a1695a3`、`8869a64` |
| TV-37 | P2 | `assets/console/app.js:91` | 手机难以准确输入代理端口，部分布局样式被控制台自己的 CSP 拒绝。 | 五位端口用滑块，网页采用内联样式，下载后的对象 URL 未回收。 | 提供数字键盘输入，样式放进本地 CSS，下载结束释放对象 URL。 | `8869a64`、`5e3bbf1` |
| TV-38 | P2 | `lib/app/services.dart:82` | 启动时的网速取样可能重复订阅，服务结束后异步回调或定时器仍在工作。 | 服务启动、监听器、计数器和套接字的寿命未统一管理。 | 按所有权启动和关闭服务，停止取样及网络监听，注销回调，防止重复释放。 | `8869a64`、`490aee9` |
| TV-39 | P2 | `lib/data/store/settings.dart:366` | 选择半秒弹幕延迟会被取整；批量设置的中间状态也可能触发多次代理重启。 | 数字设置用整数默认值决定类型，批量写入逐项通知。 | 修正小数默认值并在校验和写完一批设置后统一通知。 | `8869a64` |
| TV-40 | P2 | `lib/features/player/player_page.dart:1187` | 长播放错误在电视上难以读全，自动续集、在线字幕及弹幕层还可能在过时页面回调。 | 仅附加详情可滚动，错误主文截为三行；弹幕屏销毁后驱动仍引用旧控制器。 | 长日志用方向键滚动，限定缓存；处理续集及预载、字幕选择和弹幕控制器销毁。 | `5e3bbf1`、`490aee9` |
| TV-41 | P2 | `lib/data/extra/trakt.dart:89` | 同时上报进度和读取云进度时，授权刷新可能竞争；直播也会发起无关查询。 | 每个请求独立刷新，云进度分支把非电影当成剧集。 | 合并并发刷新，检查旧授权仍有效，只对电影与剧集同步。 | `8869a64` |

## 行为与兼容性

- 首页根路由按 Back 可打开退出确认，浮层、选择器及详情上的 Back 逐层返回。播放器收起控制栏后，下一次 Back 离开。原有“二次返回退出播放”设置由这条固定行为取代。
- mpv 是默认引擎。用户选择 Media3 且媒体请求需要代理时，使用能接入本应用代理的 mpv 播放。手机和投屏发送的临时链接仅存于内存，系统回收后返回浏览页，需要重新推送。媒体库条目可按已保存的进度恢复。
- Android 原生层根据活动网络 DNS 和固定 IP 后备项生成配置。mihomo 在应用私有目录使用运行所需的配置及提供者文件；启动配置在停止时删除。自定义 HTTP 代理仍按用户填写的服务器工作，SOCKS5 由本地 mihomo 转接。服务器 API 拒绝自动跳转，要求填写最终服务地址。
- 动态配置的 HTTP 局域网服务器、手机控制台及 DLNA 需要明文局域网连接。Manifest 保留对应策略和更新安装权限；安装器仅可取得应用缓存中的更新 APK。手机控制台自动选用私有 IPv4 地址，配对有效码放在 URL fragment。
- 电视端与手机端共用设置注册表。编辑、搜索、弹幕、订阅和上传仍可从手机完成。保留原架构和发布签名配置。

## 文件清单

行数为文本物理行数，含空行。基线栏的「新增」表示修复中新建。表内包含指定的全部 Dart、Android 文本资源、构建配置、控制台、工作流与测试。图片、第三方前端代码、锁文件及只读参考文档按指定范围排除。

| 路径 | 基线行数 | 交付行数 | read |
|---|---:|---:|---|
| `.github/workflows/android.yml` | 114 | 116 | yes |
| `android/app/build.gradle.kts` | 79 | 79 | yes |
| `android/app/proguard-rules.pro` | 4 | 4 | yes |
| `android/app/src/main/AndroidManifest.xml` | 57 | 54 | yes |
| `android/app/src/main/kotlin/io/chaichai/tv/MainActivity.kt` | 268 | 299 | yes |
| `android/app/src/main/res/drawable-v21/launch_background.xml` | 12 | 12 | yes |
| `android/app/src/main/res/drawable/launch_background.xml` | 12 | 12 | yes |
| `android/app/src/main/res/values-night/styles.xml` | 18 | 18 | yes |
| `android/app/src/main/res/values/styles.xml` | 18 | 18 | yes |
| `android/app/src/main/res/xml/data_extraction_rules.xml` | 5 | 5 | yes |
| `android/app/src/main/res/xml/network_security_config.xml` | 10 | 10 | yes |
| `android/app/src/main/res/xml/update_paths.xml` | 4 | 4 | yes |
| `assets/console/app.css` | 233 | 246 | yes |
| `assets/console/app.js` | 423 | 427 | yes |
| `assets/console/index.html` | 19 | 19 | yes |
| `lib/app/app_state.dart` | 309 | 336 | yes |
| `lib/app/image_cache.dart` | 新增 | 69 | yes |
| `lib/app/redaction.dart` | 新增 | 8 | yes |
| `lib/app/router.dart` | 351 | 440 | yes |
| `lib/app/services.dart` | 107 | 136 | yes |
| `lib/app/theme.dart` | 302 | 308 | yes |
| `lib/app/ui/material_bridge.dart` | 86 | 86 | yes |
| `lib/app/ui/tv_widgets.dart` | 511 | 685 | yes |
| `lib/data/danmaku/danmaku_api.dart` | 231 | 234 | yes |
| `lib/data/emby/emby_client.dart` | 416 | 459 | yes |
| `lib/data/emby/models.dart` | 265 | 266 | yes |
| `lib/data/emby/server_config.dart` | 221 | 222 | yes |
| `lib/data/extra/assrt.dart` | 68 | 68 | yes |
| `lib/data/extra/intro_outro.dart` | 116 | 116 | yes |
| `lib/data/extra/trakt.dart` | 187 | 203 | yes |
| `lib/data/extra/update.dart` | 87 | 95 | yes |
| `lib/data/extra/webdav_sync.dart` | 60 | 78 | yes |
| `lib/data/store/memory_store.dart` | 81 | 81 | yes |
| `lib/data/store/server_store.dart` | 111 | 135 | yes |
| `lib/data/store/settings.dart` | 592 | 629 | yes |
| `lib/features/aggregate/aggregate_page.dart` | 47 | 47 | yes |
| `lib/features/aggregate/aggregate_search.dart` | 134 | 122 | yes |
| `lib/features/common/media_card.dart` | 253 | 260 | yes |
| `lib/features/detail/detail_page.dart` | 528 | 568 | yes |
| `lib/features/dlna/dlna_service.dart` | 198 | 256 | yes |
| `lib/features/home/home_data.dart` | 85 | 117 | yes |
| `lib/features/home/home_page.dart` | 567 | 613 | yes |
| `lib/features/library/library_page.dart` | 169 | 200 | yes |
| `lib/features/livetv/livetv_page.dart` | 124 | 185 | yes |
| `lib/features/person/person_page.dart` | 104 | 127 | yes |
| `lib/features/phone_config/console_server.dart` | 673 | 697 | yes |
| `lib/features/phone_config/phone_page.dart` | 156 | 157 | yes |
| `lib/features/player/danmaku_layer.dart` | 104 | 115 | yes |
| `lib/features/player/danmaku_loader.dart` | 112 | 112 | yes |
| `lib/features/player/media3_engine.dart` | 95 | 129 | yes |
| `lib/features/player/media_relay.dart` | 159 | 166 | yes |
| `lib/features/player/playback.dart` | 318 | 310 | yes |
| `lib/features/player/player_page.dart` | 1280 | 1413 | yes |
| `lib/features/search/search_view.dart` | 257 | 265 | yes |
| `lib/features/servers/server_edit_page.dart` | 319 | 314 | yes |
| `lib/features/servers/server_list_page.dart` | 279 | 301 | yes |
| `lib/features/settings/danmaku_sources_page.dart` | 175 | 175 | yes |
| `lib/features/settings/fonts.dart` | 61 | 82 | yes |
| `lib/features/settings/mihomo_page.dart` | 350 | 297 | yes |
| `lib/features/settings/mihomo_service.dart` | 340 | 373 | yes |
| `lib/features/settings/settings_page.dart` | 346 | 371 | yes |
| `lib/features/settings/tools_pages.dart` | 460 | 454 | yes |
| `lib/main.dart` | 19 | 19 | yes |
| `pubspec.yaml` | 55 | 55 | yes |
| `test/back_nav_test.dart` | 54 | 54 | yes |
| `test/core_test.dart` | 77 | 77 | yes |
| `test/media_relay_test.dart` | 71 | 75 | yes |
| `test/tv_audit_test.dart` | 新增 | 406 | yes |
| `test/tv_focus_test.dart` | 55 | 108 | yes |
| **合计** | **13401** | **14997** | **69 个文件** |

## 本机验证

Flutter widget 测试按物理像素和 DPR 组合运行首页返回及焦点恢复：1920×1080 @2、1280×720 @1、3840×2160 @2 和 @3。另有实际 ShellRoute 的恢复、连续换集后回到详情的播放按钮、设置弹层、原行焦点、删除末项、IME 提交、延迟请求覆盖、屏外选项、服务端前缀与权限范围测试。手机配对、修改设置和撤销会话使用真实回环 HTTP；代理中继测试也使用回环套接字。播放协商使用模拟的媒体 API，配置生成测试在 Dart 与原生平台通道的边界取样。

`flutter analyze --no-pub` 的末尾输出

```text
Analyzing chaichai-codex-audit...
No issues found! (ran in 2.9s)
```

`flutter test --no-pub` 的末尾输出

```text
00:07 +24: /root/work/chaichai-codex-audit/test/tv_audit_test.dart: actual settings rows activate on release, root picker Back returns to its row
00:08 +25: /root/work/chaichai-codex-audit/test/tv_audit_test.dart: changing a filter during an outstanding page load keeps the new items
00:08 +26: All tests passed!
```

`node --check assets/console/app.js` 退出码为 0。

## 真机验收

1. 用实际蓝牙及红外遥控器测试短按、混用 Enter/OK、长按倍速、连发快进、数字换台、遥控器 Back。分别用原生 EditText 和 Flutter 输入框打开厂商输入法，验证收起输入法后的焦点。
2. 在 720p 盒子和 4K 电视开启 overscan，检查长标题、角标、字幕与焦点环。在 1–2 GB 设备连续滚动高分辨率海报、浏览大型节点订阅，记录内存峰值、解码掉帧和三米观看可读性。
3. 分别连接 Emby、Jellyfin 和带路径前缀的反向代理。实播直放、直串、转码 HLS、STRM、直播及多音轨字幕；检查续播时间轴、拖动加速、弹幕、Media3 帧率切换及服务端停止记录。
4. 两个引擎各做一次 Home、恢复、系统回收和退出。检查后台静音、屏幕常亮释放、返回详情的焦点及下一集进度。覆盖 ARMv7 与 ARM64 的核心启动、DNS、私有控制套接字以及 LAN 直连开关。
5. 在有线和 Wi-Fi 下用实体手机扫码，撤销后重扫，上传字体、输入搜索词并投屏。验证 SSDP 发现、切换片源、暂停及停止；在 Android TV 启动器检查横幅并验证匹配 ABI 的更新安装。当前环境没有 Android SDK、电视或这些外部设备，原生层及手机浏览器显示效果尚待实测。

## 复核调整（Hermes）

- TV-36：保留普通 `LAUNCHER` 入口，`leanback` 维持 `required=false`。原版同样同时声明两者，不少国产电视盒子的桌面只识别普通启动器，去掉会导致图标消失。
- TV-07：API 请求不跟随跳转（避免凭据离开服务器）保持不变，但 3xx 现在提示跳转后的地址，提示用户改填，而不是只显示状态码。
