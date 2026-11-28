# Feature Ledger — ChaiChaiEmbyTV v0.3.2-alpha5 → Flutter parity

Paths relative to `/root/work/chaichai-ref/jadx/sources/` (`dp/` = `defpackage/`). Compose UI is obfuscated; screens were located by
Chinese UI strings and nav routes (`dp/nz.java` NavHost). Settings keys → `settings-ledger.md`; HTTP → `api-contracts.md`;
QR pages → `phone-config-routes.md`. "UNVERIFIED" = inferred from strings, layout/order not statically proven.

Phases: P2 servers/login · P3 browse · P4 player · P5 danmaku · P6 extensions (proxy, ASSRT, Trakt, WebDAV, DLNA, live TV, app update, settings, intro/outro, aggregate search, multi-server versions).

## Navigation routes (dp/nz.java:296-923, dp/pz1.java:423-429)
`server_list` (start) · `add_server` · `edit_server/{serverId}` · `home` · `library/{libraryId}?sortScopeLibraryId=` · `collection/{collectionId}` ·
`person/{personId}?personName=&personImageTag=` · `detail/{itemId}?episodeId=` · `player/{itemId}?mediaSourceId=&engine=` · `aggregate_search` ·
`danmaku_settings` · `dlna_settings`. (Other "*_settings" names are DataStore files, not routes; decoder/engine/trakt/webdav/theme etc. are **dialogs** opened from 设置.)

## A. App shell
| id | module/screen | behavior | evidence | phase | acceptance |
|---|---|---|---|---|---|
| F-001 | Launcher | Leanback + phone launcher activity, banner `@drawable/chaichai_b`, landscape, touch optional, `configChanges` keyboard/orientation | `chai_res/AndroidManifest.xml:10-61` | P2 | Appears in Android TV launcher row with banner; launches in landscape |
| F-002 | Start routing | Start at `server_list`; if `last_used_server` has valid token → auto-enter `home`; `last_used_aggregate_hub` → resume 聚合视界 | `ServerPreferences`, `UserPreferences.KEY_LAST_USED_AGGREGATE_HUB`, `dp/id1.java` ("该服务器需要重新登录，已返回服务器列表") | P2 | Cold start with saved server lands on home; with bad token returns to list with toast |
| F-003 | Exit confirm | Back at root → dialog "是否退出" [退出软件 / 退回服务页 / 取消] | `dp/xf1.java`, `dp/s7.java`, `dp/li0.java` "是否退出软件" | P2 | Back on home shows 3 options; 退回服务页 goes to server list |
| F-004 | Crash notice | After a crash/mpv native crash, show "上次运行发生错误" with details (stack, signal, time); ASS-enhance auto-rollback after abnormal exit | `MyEmbyApp.java` crash_log, `dp/hf0.java`, `dp/hx3.java` | P6 | Force crash → next launch shows dialog once |
| F-005 | Silent re-login | 401 on active server → re-authenticate with stored username/password; give up on bad creds | `data/api/UnauthorizedNotifier.java`, `dp/bn3.java` | P2 | Revoke token server-side → next call re-logins transparently |

## B. Servers (P2)
| id | screen | behavior | evidence | phase | acceptance |
|---|---|---|---|---|---|
| F-010 | 服务器列表 `server_list` | Grid/list of server cards: custom icon or default logo, alias, "上次使用" badge, route "线路：<alias>", proxy status (代理已启用 / 代理已禁用（仅直连）/ 代理已禁用（局域网不代理）), live ping chip (GOOD≤100ms…BAD, HTTP_ERROR, 不通). Empty: "还没有保存的服务器" + "+ 添加服务器". Optional 聚合视界 entry card. Top: 设置 button (yellow dot when update found). | `dp/hm3.java`, `dp/g40.java`, `dp/dc3.java`, `data/model/ServerPingState.java`, `dp/nm3.java` | P2 | D-pad across cards; OK enters server; ping shows ms colors |
| F-011 | Server card long-press / menu → 服务器操作 | Options: 服务器配置 (edit), 更换图标, 备用线路管理, 服务器排序, 删除 (confirm "确定要删除服务器 "X" 吗？此操作无法撤销。") | `dp/lc1.java:237-253`, `dp/s2.java`, `dp/ul3.java` | P2 | Menu key/long-OK opens menu with 5 items |
| F-012 | 添加/编辑服务器 `add_server`, `edit_server/{id}` | Form: 服务器别名, 备注（可选）(例如：家里主服、走专线、朋友共享), 协议 HTTP/HTTPS, 服务器地址 (placeholder `192.168.1.100 或 emby.example.com`; full URL paste auto-splits), 端口, 路径（可选）"常用于反向代理", 用户名, 密码, 仅直连（不使用代理）, 信任所有SSL证书（不安全）(⚠ 仅用于自签名证书), STRM直链播放 (warning text). Right/side panel QR "📱 手机扫码配置" (phone port 8764↓) live-fills form. 保存 → "正在验证连接，请稍候..." login → save. Duplicate alias error "服务器别名「X」已存在". Validation: 别名/地址非空, 端口 1–65535. Emby vs Jellyfin type stored per server. | `dp/mv.java`, `dp/l2.java`, `dp/m2.java`, `dp/q4.java`, `dp/u2.java`, `dp/w2.java` title 编辑服务器/添加服务器, `server/ConfigServer.java` | P2 | Add server with URL paste → saved, verified, appears in list; phone QR submission fills TV fields |
| F-013 | 备用线路管理 | Per-server backup routes (≤50): list left (主线路 + routes, 当前启用 badge, 仅直连), select → 启用该线路/启用主线路/编辑/删除 ("主线路不可编辑或删除"); 新增备用线路/编辑备用线路 form (别名, 协议, 地址, 端口, 路径, 仅直连, 预览地址); 清空备选线路 confirm; QR "手机扫码导入" page (8771); "获取备选线路" from `System/Ext/ServerDomains` with 全部导入 / 手动选择 (checkbox list "已选择 N 条") | `dp/p60.java`, `dp/up.java`, `dp/cq.java`, `dp/bq.java`, `dp/tp.java`, `dp/s2.java`, `dp/d5.java`, `server/BackupRouteConfigServer*.java` | P6 | Create route, enable it → API base switches; import from Ext endpoint works on Emby, Jellyfin shows "不支持" |
| F-014 | 切换备选线路 (runtime) | From home 媒体菜单 → 切换备选线路 lists routes; switching shows "线路已切换到 X" | `dp/f2.java`, `dp/a2.java`, `dp/si0.java` "切换线路" | P6 | Switching route reloads home against new host |
| F-015 | 更换图标 | Pick server icon from icon library JSON (URL entered on TV or via QR 8780), filter "按名称过滤", confirm "是否将图标「A」设置为「B」的服务器图标？", download+validate image; exit confirm "是否退出更换图标界面？" | `dp/dl3.java`, `dp/gl3.java`, `dp/cl3.java`, `dp/fl3.java`, `dp/ml3.java`, `dp/ql3.java`, `data/repository/a.java` | P6 | Load library, pick icon → card shows new icon |
| F-016 | 服务器排序 | "调整服务器卡片和首页切换服务器弹窗中的显示顺序。" up/down (上移/下移) list | `dp/e6.java`, `dp/bc3.java`, `dp/af0.java` | P2 | Reorder persists to `server_order` |

## C. Home `home` (P3)
| id | screen | behavior | evidence | phase | acceptance |
|---|---|---|---|---|---|
| F-020 | Top bar | Buttons left→right: **服务器** (switch server popup), **媒体**, **收藏**, **搜索**, **设置**; aggregate mode adds **聚合视界**/**历史**. Focus switches tab immediately unless `disable_top_nav_focus_refresh` (default ON → needs OK). Transparent background when unfocused (`enable_transparent_top_nav_buttons`, default ON). Optional system time + network speed overlay. | `dp/ho1.java` strings ("服务器 / 媒体 / 收藏 / 搜索 / 设置"), `dp/w42.java` "服务器", `dp/s7.java` (媒体/历史/收藏/搜索/聚合视界), `dp/r54.java`/`m54.java` "设置" | P3 | D-pad up from content reaches top bar; OK on 媒体/收藏/搜索 switches view |
| F-021 | 切换服务器 popup | "切换服务器" dialog listing servers (ordered, current marked "当前服务器", icons), route info ("主线路"/"未命名线路"), "查看、添加或编辑服务器" link → server_list; switching relogins if needed ("已切换到 X") | `dp/xf1.java`, `dp/pc1.java`, `dp/id1.java` | P3 | Switch server from home without leaving app |
| F-022 | 媒体 tab rows (order) | 1) **我的媒体** row: library tiles (Views, hidden ones excluded, order from server `OrderedViews`); 2) **继续观看** row (Resume, Thumb/Backdrop images, progress bar; series show "SxEy - title"); 3) per-library **latest** rows "<library>" (Items/Latest, or library sort if `home_follow_library_sort`; unplayed-only if `enable_home_unplayed_only`); Live TV library row shows channels "频道 N". Bottom: counts block (电影 N / 剧集 N / 集数 N from Items/Counts). | `dp/xf1.java` keys `media_section_我的媒体`, `resume_section_继续观看`, `library_`, `header_`, `more_`, `counts`; `dp/hx0.java`, `dp/m4.java` "继续观看兜底", `dp/pw0.java` 首页媒体栏目, `dp/rw0.java` 整服统计 | P3 | Home shows 我的媒体, 继续观看, latest-per-library, counts; images load |
| F-023 | Row behaviours | Section title clickable → library (`enable_clickable_library_section_title`); LEFT on first card shows vertical "更多内容" button → library (`enable_library_row_more_button`); BACK first scrolls to top/server button (`enable_home_back_focus_server_button`); home snapshot cache shows last data instantly ("加载首页失败，继续显示已有首页内容") | `dp/ho1.java`, `dp/mv.java` "更\n多\n内\n容", SP `home_snapshot_cache`, `dp/og1.java` | P3 | Toggle each pref and observe |
| F-024 | Card context menu (继续观看) | Long-OK/menu on resume card: 标记已观看, 删除播放记录 (HideFromResume), 收藏/取消收藏 | `dp/tx0.java`, `dp/px0.java`, `dp/hw0.java`, `dp/rx0.java`, `dp/gy0.java` | P3 | Removing item from 继续观看 updates row |
| F-025 | 媒体菜单 (home menu key) | Menu: 切换备选线路, 隐藏媒体库 (checkbox per library, DS library_visibility), 媒体库排序 (server-side order, needs server support: "需要服务器支持媒体库顺序配置") | `dp/f2.java`, `dp/cw1.java`, `dp/fz1.java`, `dp/iy0.java` | P3 | Hide library → disappears from 我的媒体 & rows; reorder writes `OrderedViews` |
| F-026 | 收藏 tab | Favorites grouped " - 电影" / " - 剧集" rows; empty "这个服务器暂无剧集或电影收藏。" | `dp/s7.java`, `dp/j4.java` | P3 | Favorite on detail → appears here |
| F-027 | 搜索 tab/page | Text field "点击输入搜索名称"/"输入影片名称" (OK opens IME, keyboard monitor closes IME when focus leaves), 云端联想 suggestions from iQiyi, 搜索历史 + 清空搜索历史, QR 扫码搜索 (8767) "手机扫码输入更方便"; results grid (Movie/Series/Episode/BoxSet); "未找到相关内容"; aggregate search if `enable_aggregate_search_in_server_search` | `dp/sb3.java`, `dp/dc3.java`, `dp/tk0.java`, `dp/dc0.java`, `data/api/IqiyiSuggestApi.java`, `AggregateSearchHistoryPreferences` | P3 | Type via phone → TV searches; suggestions appear while typing |

## D. Browse screens (P3)
| id | screen | behavior | evidence | phase | acceptance |
|---|---|---|---|---|---|
| F-030 | 媒体库 `library/{id}` | Paged poster grid ("分页加载", "正在加载更多结果...", "共 N 项"), sort dialog "选择排序方式": 最新内容添加/最新发布/加入时间/标题名称/发行年份/IMDb评分 + 正/倒序, per-library memory (`per_library_sort_enabled`); empty "此媒体库为空"; Live TV library → channel grid ("暂无直播频道") | `dp/pz1.java`, `dp/xz1.java`, `dp/lo0.java`, `dp/oy1.java`, `dp/az1.java`, `dp/k31.java` | P3 | Sort change re-queries; scroll loads next page |
| F-031 | 合集 `collection/{id}` | BoxSet items grouped 电影/剧集, header "包含 N 个项目"; empty "这个合集还没有可显示的电影或剧集" | `dp/t00.java`, `dp/e40.java` | P3 | Open BoxSet from detail 所属合集 |
| F-032 | 人物 `person/{id}` | Photo, name, 生日：, overview, filmography grid (getItemsByPerson); back restores actor focus on detail | `dp/bs2.java`, `dp/tn0.java` | P3 | OK on cast member → person page → back keeps focus |
| F-033 | 详情 `detail/{itemId}?episodeId=` | Backdrop + Logo (fallback text title), meta (year, rating "评分", runtime "N分钟"/"N小时N分", resolution/HDR tags), overview (暂无简介; focusable/expandable if pref). **Buttons**: 播放/继续 (继续 S?E? / 播放第N集 / 重播), 选择版本 (multi-version), 选择音轨 (默认音轨 auto), 选择字幕 (自动字幕 auto), 收藏, 标记已观看, 搜索其他版本 (multi-server), 跳转播放 (external player, optional), 内核 (engine pick). **Sections**: 选择季 tabs + episode row (已观看 badge, progress), 演职人员, 类似作品, 所属合集, 多服版本 rail (optional), 媒体信息 (video/audio/subtitle streams). Trakt 已看同步 dialog. Episode dialog (单集弹窗). | `dp/xo0.java` (strings: 选择季, 继续, 播放第, 重播, 类似作品, 媒体信息, 多版本, 已观看, 默认音轨, 自动字幕, 选择音轨, 选择字幕, 标记已观看, 搜索其他版本, 视频版本, 音频选择, 字幕选择, 演职人员, 所属合集, 播放直播, 版本选择, 多服版本), `dp/el0.java`, `dp/aq0.java`, `dp/ok0.java`, `dp/km0.java`, `dp/p72.java` | P3 | All sections render for Movie and Series; play button uses resume position |
| F-034 | Episode sort | 标题正序/标题倒序 toggle on detail episodes (SP episode_sort_settings) | `dp/ok0.java`, `dp/aq0.java` | P3 | Toggle reverses episode order and persists |
| F-035 | Version picker | "选择版本" dialog listing MediaSources sorted by video priority rules (label: resolution/HDR/bitrate/size, "默认版本"); remembers choice per movie/season ("已记住视频版本选择") | `data/model/MediaSourcePriorityKt.java`, `dp/au2.java`, `dp/t13.java` | P4 | Pick version → playback uses that MediaSourceId |
| F-036 | 外部播放器 | "选择外部播放器" chooser, ACTION_VIEW with direct URL; warning; "未找到可打开视频的外部播放器" | `dp/df4.java`, `dp/e7.java` | P6 | Only when `enable_detail_external_player` |

## E. Player `player/{itemId}?mediaSourceId=&engine=` (P4)
| id | area | behavior | evidence | phase | acceptance |
|---|---|---|---|---|---|
| F-040 | Engines | Media3 (default) or mpv; per-play override in dialog ("播放内核：X，按确认切换，仅本次播放有效"); mpv unavailable on unsupported ABI; mpv 2 consecutive failures → Media3 for 30 min; auto-fallback to mpv on Media3 300x/400x if enabled; SOCKS5 → Media3 | `dp/fb0.java`, `dp/dz2.java`, `dp/li0.java`, `dp/da2.java`, `dp/qt2.java`, `dp/e.java` | P4 | Engine toggle honoured; failure fallback works |
| F-041 | Startup | Poster shown until first frame (`enable_playback_startup_poster`); PlaybackInfo → choose DirectPlay/DirectStream/Transcode; STRM direct; resume position; Trakt cloud-progress prompt ("发现 Trakt 云端播放进度 / 使用云端进度播放 / 使用本地进度") | `dp/o81.java`, `dp/nx0.java`, api-contracts §1.7 | P4 | Resume prompt/seek correct |
| F-042 | OSD / control bar | OK toggles OSD; seek bar with time; bottom buttons: **下一集**, **选集**, **字幕选择**, **音轨选择**, **更多** (+ status chips "弹" danmaku toggle, "解码" decoder); top-right system time / network speed (modes off/menu_only/always) | `dp/hw2.java:58-180`, `dp/ux2.java:4353-4425`, `dp/q2.java` "当前网速" | P4 | D-pad left/right across 5 buttons + chips |
| F-043 | Seek / speed keys | LEFT/RIGHT seek by `seek_interval_sec` ("快进 N 秒"/"快退 N 秒"); long-press OK = temporary speed (`confirm_key_fast_forward_speed`, default 3×, release restores); "当前视频不支持拖动进度" | `dp/gw2.java`, `dp/hl0.java` "确认键长按触发临时倍速", `dp/on2.java` | P4 | Hold OK → 3× then normal on release |
| F-044 | 更多 menu | Items (conditional): **视频版本**, **转码质量**, **片头片尾**, **其他配置** | `dp/p60.java:162-171`, `dp/o8.java` (MoreMenu logs) | P4 | Menu shows 4 items |
| F-045 | 视频版本 | Switch MediaSource → reopen player ("切换版本并重开播放器") | `dp/d33.java` | P4 | |
| F-046 | 转码质量 | List 自动 / 关闭转码 / 4K-…/1080p-…/480p-… Mbps (bounded by source); selecting → transcode HLS URL (`master.m3u8`) | `data/model/TranscodeQualityOptionKt.java`, `dp/yc2.java`, `dp/dw0.java` (user transcode permission) | P4 | Choose 1080p-8Mbps → server transcodes |
| F-047 | 片头片尾 | Shows auto marks (Emby chapters/markers) & manual: 片头结束/片尾(距结束); 标记片头/标记片尾 at current position, 取消; 下面为全局设置: 标记优先级 自动标记优先, 跳过片头, 跳过片尾, 跳过片头需确认, 跳过片尾需确认, 第三方补充 IntroDB/TheIntroDB; runtime skip toast "已跳过片头"/"已跳过片尾，保留后续内容"; skip-confirm buttons 跳过片头/跳过片尾 | `dp/ti0.java`, `dp/zi0.java`, `dp/pp1.java`, `dp/gp1.java`, `IntroOutroSettings`, `ExternalIntroOutroApi` | P6 | Mark intro on S1E1 → S1E2 auto-skips |
| F-048 | 其他配置 (播放杂项 + 解码) | 播放杂项: 视频优先级调整 / 音频优先级调整 / 字幕优先级调整, 系统时间常驻, 系统网速, 网速位置, 网速与时间文字大小, 快进/快退间隔, 自动播放下一集, 长按确认键倍速, 音频偏移, 全屏方式, 默认模式渲染, 自动匹配帧率; 解码: 视频解码 自动/硬/软, 音频解码 FFmpeg, 音频直通优先, DV7 兼容播放; 倍速 0.5/1.0/1.2/1.5/1.7/2.0/2.5/3.0 | `dp/on2.java`, `dp/w2.java`, `dp/e40.java`, `dp/f.java`, `dp/fy2.java`, `dp/wv2.java`, `dp/mv2.java`, `dp/n03.java`, `dp/vm2.java`, `dp/jn2.java` | P4 | Each toggle applies live ("播放设置变更") |
| F-049 | 字幕选择 menu | Items: 字幕选择 (tracks: embedded/外挂/强制 labels, 关闭字幕, API字幕), 在线字幕搜索 (ASSRT), 字幕设置 (字幕颜色 8 colors, 大小缩放, 垂直偏移, 时间偏移（+延后，-提前）, 图形字幕亮度, 重置当前字幕设置, 保存时间偏移), 字幕开关 开/关, ASS 增强渲染（实验） 开/关; font selection (管理字体); remembers choice per movie/series | `dp/cx3.java:303`, `dp/g40.java`, `dp/pw3.java`, `dp/rw3.java`, `dp/lw3.java`, `SubtitlePreferences` | P4 | Change color/size visible; memory restored next episode |
| F-050 | 音轨选择 | Track list (language name, channels 单声道/立体声/5.1声道/7.1声道, codec), auto default by audio priority; remember ("已记住音轨选择") | `dp/go.java`, `dp/u13.java`, `data/model/AudioStreamDetectionKt.java` | P4 | |
| F-051 | 选集 / 下一集 | Episode picker overlay (seasons, episodes); 下一集 button; auto next at end if `auto_play_next_episode` ("播放结束，自动播放下一集"); "当前内容没有下一集" | `dp/hw2.java`, `dp/x33.java`, `dp/q13.java`, `dp/r13.java`, `dp/j70.java` | P4 | End of episode → next starts |
| F-052 | Errors | Error dialog with cause text (HTTP status, decoder, network) + actions: 返回详情, 转码播放, 用 mpv 播放 / 用 Media3 播放, 重试播放; 错误详情 expandable | `dp/yz2.java`, `dp/st2.java`, `dp/fl3.java` | P4 | Kill server mid-play → error dialog with retry |
| F-053 | Reporting | Sessions/Playing start/progress/stopped; refresh server recent time on exit; Trakt scrobble if enabled | `dp/zx0.java`, `dp/xx0.java`, `dp/by0.java`, `dp/k53.java`, `dp/k33.java` | P4 | Emby dashboard shows now-playing & resume saved |
| F-054 | Frame-rate & display | AFR seamless/always via `preferredDisplayModeId`; resize default/stretch/crop; Surface/Texture view | `dp/o81.java:1584-1596`, `dp/q6.java` "AFR 积极匹配" | P4 | 24p content switches display mode on supported TV |
| F-055 | Buffer | Buffer size MB / duration s (先达到哪个就停止); next-episode preload (Media3) | `dp/jv.java`, `dp/wu2.java` | P4 | |

## F. Danmaku (P5)
| id | area | behavior | evidence | phase | acceptance |
|---|---|---|---|---|---|
| F-060 | Player 弹幕 menu | Items: 显示弹幕 开/关, 开启自动匹配 开/关, 搜索弹幕, 弹幕设置; hint "提示：可在“弹幕设置”里调整速度、大小、延迟等参数"; loaded info "来源: / 弹幕池: / 已加载 N 条弹幕" with 删除 | `dp/ob.java:1471`, `dp/je1.java`, `dp/m.java` | P5 | Toggle visibility instantly |
| F-061 | Auto match | memory (episode/movie) → season memory → API match over configured APIs (fallback 备用API) → none ("所有方式均未匹配到弹幕") | `dp/ja0.java`, `dp/eb0.java`, `DanmakuMemory` | P5 | Known anime episode auto-loads comments |
| F-062 | 搜索弹幕 | Dialog with keyword (prefilled series name), QR keyword input (8768), results anime → episode list, 手动搜索(备用API), select → load & remember | `dp/eb0.java`, `server/DanmakuSearchInputServerManager.java` | P5 | Manual pick persists to memory |
| F-063 | 弹幕设置 route `danmaku_settings` | 弹幕功能配置: 启用弹幕功能, 弹幕API地址（最多5个，按顺序轮询） (name+url+使用代理 each, 测试 button), QR 使用手机扫码配置 (8766); rendering: 弹幕引擎, 速度, 大小, 显示区域, 透明度, 延迟, 顶部弹幕, 底部弹幕 | `dp/e40.java`, `dp/he0.java`, `dp/o2.java`, `dp/id0.java`, `dp/be0.java` | P5 | Settings change rendering live |
| F-064 | Renderer | Parse `p` (time,mode,color); scroll/top/bottom; HTML entity decode; sampling cap 2k–20k | `dp/ka0.java` | P5 | 10k comments render without OOM |

## G. Settings (设置 dialog) — P6
Groups/items exactly as `dp/lc3.java:158` (`ho3` enum, `zn3` groups):
| id | group → item | behavior | evidence | acceptance |
|---|---|---|---|---|
| F-070 | 配置 → 功能按钮 | Global toggles page with sections 聚合 (聚合视界, 搜索页使用聚合搜索, 聚合视界显示版本标签, 聚合结果排序, 详情页显示横向聚合版本), 详情 (简介可聚焦, 跳转播放 ⚠), 首页 (媒体库标题可点击, 列表左端显示更多按钮, 媒体首页隐藏已观看, 每个媒体库单独记忆排序, 首页横向列表跟随媒体库排序), 导航 (切换顶部按钮不刷新, 顶部按钮透明背景, 返回键先回到顶部), 播放 (播放前海报展示), 系统 (启动时检查应用更新, 特殊功能). Footer "以下设置为整个软件全局生效，不区分服务器。" | `dp/ho1.java`, `dp/nc1.java`, `dp/p44.java` | Every toggle persisted & effective |
| F-071 | 播放 → 播放内核 | Pick media3/mpv ("选择下次播放默认使用的播放器内核。切换后重新进入播放页生效。"); mpv 扩展选项: 视频输出模式 (gpu/gpu-next/硬件直通), 解码模式 (自动/hw+/hw/sw), 渲染分辨率 (1080p/跟随/720p/540p), 失败时自动尝试 mpv | `dp/dz2.java`, `dp/hz2.java`, `dp/iz2.java`, `dp/li0.java` | |
| F-072 | 播放 → 弹幕设置 | navigates `danmaku_settings` (F-063) | `dp/nz.java:300` | |
| F-073 | 播放 → 缓冲设置 | F-055 dialog (shows 最大堆内存) | `dp/jv.java` | |
| F-074 | 播放 → 管理字体 | 字幕字体管理: list imported fonts / 使用系统默认字体, delete ("确定要删除字体 "X" 吗？"), 手机扫码上传字体 (QR 8768+, ttf/otf), 暂无已导入字体 | `dp/v21.java`, `dp/fz2.java`, `dp/fj3.java`, `dp/ka3.java` | Upload from phone → selectable |
| F-075 | 播放 → 在线字幕配置 | ASSRT: 启用在线字幕, 接口协议 HTTPS(默认推荐)/HTTP(老电视证书不全时可用), API Key, API 替代域名, 使用内置代理, QR (8770) | `dp/x2.java`, `dp/b40.java`, `dp/q2.java` | |
| F-076 | 外观 → 主题 | 主题 深色/亮色; 深色背景模式 (7 styles) / 亮色背景模式 (7); 色雾位置 左上/中上/右上; 界面选项: 界面强调色 跟随背景模式, 悬浮边框; 媒体卡片尺寸 1–12 级 | `dp/fz1.java`, `dp/jj.java`, theme enums | Theme switch applies app-wide without restart |
| F-077 | 网络 → 代理配置 | 启用代理, 代理协议 HTTP/HTTPS/SOCKS5, 代理服务器, 端口, 用户名/密码（可选）, 局域网不代理, 测试 (网络测试结果: 谷歌/百度 reachability, 外网IP, 所属国家或地区; auto-close 5s), QR (8760–8764) | `dp/ti0.java`, `dp/h40.java`, `dp/ll0.java`, `dp/z93.java`, `dp/ba3.java` | Proxy applied to API+video |
| F-078 | 网络 → 扫码网络 | Choose NIC for QR addresses (自动 / list with "当前活动网络") | `dp/d6.java` | |
| F-079 | 网络 → DLNA 投屏 `dlna_settings` | 启用 DLNA 投屏, 设备名称（在控制端显示）, 默认使用代理播放, 信任所有证书, status "✓ 服务运行中，设备「X」可被发现" | `dp/li0.java`, `dp/mk0.java`, `dp/ed2.java` | Phone DLNA app discovers & casts |
| F-080 | 同步 → WebDAV 同步 | Fields 服务器地址/账号/密码, 同步服务器配置 / 同步应用设置 toggles, 测试连接, 保存配置, 上传配置 (confirm "确认上传配置"), 下载配置 (preview 远端快照: 上传设备/应用版本/导出时间/远端服务器数, 覆盖提醒), QR (8772); after server sync may return to server list | `dp/ob.java`, `dp/yz1.java`, `dp/df4.java`, `dp/ll0.java`, `dp/wf4.java`, `dp/jf1.java`, `dp/kf4.java`, `dp/sf4.java` | Upload then download on 2nd device restores servers |
| F-081 | 同步 → Trakt 同步 | Trakt 配置 (Client ID/Secret — ours), Trakt 授权 (device code QR "Trakt 授权二维码", 已授权/未授权/等待授权中, 退出授权), 启用 Trakt 同步, 播放前询问云端进度, 上传本地进度到 Trakt, 提示阈值; 使用说明 | `dp/sb3.java`, `dp/s64.java`, `dp/a84.java`, `dp/b84.java`, `dp/r74.java`, `dp/l74.java` | Authorize via phone; scrobble appears on trakt.tv |
| F-082 | 关于 → 清除缓存 | Clears 更新包缓存 / 在线字幕缓存 / 转码字幕缓存 / image cache ("正在清除缓存"→"缓存已清除完毕") | `dp/n3.java`, `dp/y30.java` | |
| F-083 | 关于 → 检查更新 | GitHub latest release; dialog with notes (scroll via D-pad), 下载更新 with progress (取消下载), 安装方式 优化安装/普通安装 (切换安装方式), install session handling (继续安装确认, 刷新状态, 取消安装会话), 发布页 link | `dp/hk.java`, `dp/jk.java`, `dp/o93.java`, `dp/tk.java`, `dp/wj.java`, `dp/r8.java`, `dp/bl.java`, `dp/h2.java` | Older build detects newer tag and installs |
| F-084 | 关于 → 请作者喝奶茶 | 赞赏二维码 dialog ("软件功能不会受到打赏而影响") | `dp/e40.java` | Optional in our port |

## H. Aggregate / multi-server (P6)
| id | area | behavior | evidence | acceptance |
|---|---|---|---|---|
| F-090 | 聚合视界 `aggregate_search` | Cross-server hub: top bar 返回服务器列表页 / 聚合视界; tabs 搜索/媒体/历史/收藏 across all logged-in servers; servers needing login marked " · 需重新登录"; aggregate search "正在搜索 N 个服务器..." / "还有 N 个服务器搜索中..." results merged with version tags (resolution/bitrate) sorted by `aggregate_result_sort_mode` | `dp/dc3.java`, `dp/s7.java`, `dp/ih4.java`, `dp/p4.java`, `AggregateResultSortMode` | Search returns items from 2 servers, de-duplicated with tags |
| F-091 | 多服版本 / 其他服资源 | On detail: "搜索其他版本" → match by TMDB/IMDB ProviderIds (`AnyProviderIdEquals`), list per server ("一共搜索到 N 个", failures count); play other server's version; series: cross-server season/episode match ("跨服季列表/跨服剧集列表"); live TV excluded; missing TMDB → "当前资源缺少 TMDB 标识" | `dp/xo0.java`, `dp/hl0.java`, `dp/qm2.java`, `dp/tk0.java`, `data/model/OtherServerResource*.java` | Same movie on 2 servers shows both versions |

## I. Live TV (P6)
| id | area | behavior | evidence | acceptance |
|---|---|---|---|---|
| F-095 | 直播频道 | LiveTv/Channels paged (AddCurrentProgram), channel cards "频道 N" with current program; 播放直播 opens player with AutoOpenLiveStream, closes LiveStream on exit; no Trakt / cross-server | `dp/dx0.java`, `dp/az1.java`, `dp/r53.java`, `dp/fw0.java`, `data/model/LiveTvProgram.java` | Channel plays; LiveStreams/Close called on exit |

## J. DLNA receiver (P6)
| id | area | behavior | evidence | acceptance |
|---|---|---|---|---|
| F-097 | DLNA renderer | Foreground service, SSDP, AVTransport/RenderingControl/ConnectionManager; play/pause/stop/seek commands bridge to player | phone-config-routes §12 | BubbleUPnP / 手机投屏 can push & control |

## K. Open questions / UNVERIFIED
* Periodic progress-report interval (no constant found; assume 10 s).
* Exact on-screen ordering of detail sections and top-bar items beyond the strings listed.
* `dlna_auto_play=false` behaviour (prompt vs ignore).
