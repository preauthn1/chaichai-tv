# Settings Ledger — ChaiChaiEmbyTV v0.3.2-alpha5

Every persisted value found in the decompiled APK. Store = Android SharedPreferences file (`SP:<name>`) or
Jetpack DataStore Preferences file (`DS:<name>`). Paths relative to `/root/work/chaichai-ref/jadx/sources/`.
"Screen" = where the user edits it (see feature-ledger ids). Secrets (tokens/passwords) must go to secure storage in our port.

## 0. Store inventory
| Store | Owner class (evidence) | Content |
|---|---|---|
| SP:`emby_prefs` | `com/dh/myembyapp/data/preferences/UserPreferences.java` | global UI/player prefs + legacy login |
| SP:`server_configs` | `data/preferences/ServerPreferences.java` | server list JSON, order, last used |
| SP:`emby_device_prefs` | `data/DeviceIdManager.java` | `device_id` |
| SP:`subtitle_preferences` | `data/SubtitlePreferences.java` | subtitle memory + display |
| SP:`danmaku_prefs` | `data/preferences/DanmakuPreferences.java` | danmaku API config, visibility |
| SP:`danmaku_memory` | `data/DanmakuMemory.java` | episode/season/movie danmaku match memory |
| SP:`intro_outro_memory` | `data/IntroOutroMemory.java` | manual intro/outro marks per season |
| SP:`playback_memory_preferences` | `defpackage/au2.java` | video-version & audio-track memory |
| SP:`aggregate_search_history` | `data/preferences/AggregateSearchHistoryPreferences.java` | `history` JSON list |
| SP:`online_subtitle_settings` | `defpackage/qk2.java` | ASSRT config |
| SP:`trakt_settings` | `defpackage/u74.java` | Trakt tokens + options |
| SP:`trakt_episode_id_cache` | `defpackage/r74.java` | Trakt id cache |
| SP:`webdav_sync_settings` | `defpackage/xf4.java` | WebDAV creds + scope |
| SP:`library_sort_settings` | `MyEmbyApp.java:554` → `defpackage/hf0.java` | library sort |
| SP:`episode_sort_settings` | `MyEmbyApp.java:551` → `defpackage/af0.java` | episode list sort |
| SP:`home_snapshot_cache` | `defpackage/n3.java`, `pm1.java` | `home_snapshot_<server>` JSON (`defpackage/zf1.java`: schemaVersion, serverId, userId, libraries, libraryContents, resumeItems, hidePlayed, sortFingerprint, savedAtMillis) |
| SP:`dlna_prefs` | `dlna/DlnaService.java` | `device_uuid` |
| SP:`crash_log` | `MyEmbyApp.java`, `defpackage/ta0.java` | `last_crash`, `crash_time`, `last_native_crash` |
| SP:`strict_request_mode_logs` | `ServerPreferences` | legacy; cleared on start |
| DS:`theme_settings` | `defpackage/s44.java`, keys `k44.java`, reader `m7.java` default case | theme |
| DS:`danmaku_settings` | `data/DanmakuSettingsManager.java`, reader `m7.java` case 4 | danmaku rendering |
| DS:`decoder_settings` | `data/DecoderSettings.java` | decoders |
| DS:`intro_outro_settings` | `data/IntroOutroSettings.java` | skip intro/outro |
| DS:`proxy_settings` | `data/ProxySettings.java`, reader `m7.java` case 11 | proxy |
| DS:`dlna_settings` | `dlna/DlnaSettings.java`, reader `m7.java` case 5 | DLNA |
| DS:`buffer_settings` | `defpackage/ov.java`, keys `hv.java`, reader `m7.java` case 1 | buffer |
| DS:`player_engine_settings` | `defpackage/jz2.java`, keys `cz2.java`, reader `m7.java` case 9 | engine/mpv |
| DS:`library_visibility_settings` | `defpackage/f02.java`, keys `e02.java` | hidden libraries |
| DS:`subtitle_font_settings` | `defpackage/xv3.java`, keys `wv3.java` | imported fonts |
| files | `filesDir/subtitle_fonts/`, `cacheDir/updates/`, `cacheDir/image_cache`, `cacheDir/http_image_cache` (50 MB) | |

## 1. SP:`emby_prefs` (UserPreferences.java; getter line numbers ≈ 597-784)
| Key | Type | Default | Allowed / normalisation | UI label (screen) |
|---|---|---|---|---|
| server_url | String? | null | legacy | – |
| user_id / username / access_token | String? | null | legacy single-server login | – |
| is_logged_in | bool | false | | – |
| enable_aggregate_search | bool | false | | 聚合视界 "开启后，服务器列表和切换弹窗会显示聚合视界入口。" (功能按钮) |
| last_used_aggregate_hub | bool | false | resume into aggregate hub on start | – |
| enable_aggregate_search_in_server_search | bool | false | | 搜索页使用聚合搜索 (功能按钮) |
| enable_aggregate_search_version_tags | bool | false | | 聚合视界显示版本标签 (功能按钮) |
| enable_detail_aggregate_version_rail | bool | false | | 详情页显示横向聚合版本 (功能按钮) |
| aggregate_result_sort_mode | String enum name | BITRATE_DESC | BITRATE_DESC 码率从高到低 / SERVER_ORDER 服务器顺序 / RESOLUTION_DESC 分辨率从高到低 / VIDEO_PRIORITY 跟随视频优先级 (`data/model/AggregateResultSortMode.java`) | 聚合结果排序 (功能按钮) |
| enable_detail_overview_focus | bool | false | | 简介可聚焦 (功能按钮/详情) |
| enable_detail_external_player | bool | false | ⚠ risk warning | 跳转播放 (功能按钮/详情) |
| enable_clickable_library_section_title | bool | false | | 媒体库标题可点击 (功能按钮/首页) |
| enable_library_row_more_button | bool | false | | 列表左端显示更多按钮 (功能按钮/首页) |
| enable_home_unplayed_only | bool | false | | 媒体首页隐藏已观看 |
| disable_top_nav_focus_refresh | bool | **true** | | 切换顶部按钮不刷新 (导航) |
| enable_transparent_top_nav_buttons | bool | **true** | | 顶部按钮透明背景 (导航) |
| enable_home_back_focus_server_button | bool | false | | 返回键先回到顶部 (导航) |
| enable_playback_startup_poster | bool | **true** | | 播放前海报展示 (播放) |
| enable_app_update_check_on_startup | bool | false | | 启动时检查应用更新 (系统) |
| enable_special_features | bool | false | placeholder | 特殊功能 ("预留的调试入口…暂无实际效果") |
| admin_debug_features_unlocked | bool | false | toggled by hidden gesture ("已开启管理员调试功能", `defpackage/h6.java`) | – |
| app_update_startup_last_check_time_ms / _last_has_update / _last_checked_version | long/bool/String | 0/false/null | startup check cache (yellow dot on settings button) | – |
| app_update_install_mode | bool | **true** | true = 优化安装 (APK+DM), false = 普通安装 | 检查更新 dialog "切换安装方式" |
| playback_speed | float | 1.0 | coerce 0.5–3.0; menu options 0.5,1.0,1.2,1.5,1.7,2.0,2.5,3.0 (`defpackage/ux2.java:925`) | player 倍速 |
| auto_play_next_episode | bool | **true** | | 自动播放下一集 (播放杂项) |
| audio_delay_ms | int | 0 | round to 100 ms, clamp −10000…10000 | 音频偏移 (播放杂项) "（+延后，-提前，步长 0.1 秒，默认 0）" |
| seek_interval_sec | int | 10 | clamp 5–60, step 5 | 快进/快退间隔 (播放杂项) |
| confirm_key_fast_forward_speed | float | 3.0 | options 1.5/2.0/2.5/3.0 (round to 0.5) | 长按确认键倍速 (播放杂项) |
| player_resize_mode | String | `default` | `default` 默认 (保持原始比例，必要时显示黑边) / `stretch` 拉伸 / `crop` 裁切 (`PlayerResizeMode.java`) | 全屏方式 (播放杂项) |
| player_default_view_mode | String | `surface` | `surface` SurfaceView / `texture` TextureView | 默认模式渲染 (仅在全屏方式为默认时生效) |
| player_frame_rate_matching_mode | String | `seamless_only` | `seamless_only` 自动模式 / `always` 积极匹配 | 自动匹配帧率 |
| system_time_display_mode | String | `menu_only` | `off` 完全关闭 / `menu_only` 关闭常驻 / `always` 开启常驻 | 系统时间常驻 (播放杂项) |
| system_network_speed_display_mode | String | `menu_only` | same 3 | 系统网速 |
| system_network_speed_position | String | `top_right` | `top_center` 顶部居中 / `top_right` 顶部右侧 / `bottom_right` 底部右侧 | 网速位置 |
| player_status_text_size | String | `normal` | `smallest` −2 (0.8) / `small` −1 (0.9) / `normal` 正常 (1.0) / `large` +1 (1.1) / `largest` +2 (1.2) | 网速与时间文字大小 |
| enable_ass_subtitle_enhancement | bool | **true** | | 字幕菜单 "ASS 增强渲染（实验）" |
| ass_subtitle_enhancement_guard_active/_media_id/_subtitle_label/_time_ms | bool/String/String/long | false/null/null/0 | crash guard → auto-disable after abnormal exit | – |
| qr_network_interface_name | String? | null (=自动) | NIC name | 扫码网络 |
| server_icon_library_url | String? | null | http/https only | 图标库 URL (更换图标) |
| video_priority_rules | JSON list<VideoPriorityRule> | [] | rule = {sortType NONE/QUALITY/BITRATE/FILE_SIZE/RESOLUTION (空/画质标准/码率大小/文件大小/分辨率大小), qualityPriorities{DOVI,HDR,SDR → int (default 1 each)}, direction DESCENDING 大->小 / ASCENDING 小->大}; normalized | 视频优先级调整 (播放杂项) |
| audio_priority_sort_types | CSV | `language,format` | AudioPrioritySortType `language` 语言类型 / `format` 音频格式 | 音频优先级调整 |
| audio_preferred_language | String | `default` | default 默认, chinese 中文, english 英语, korean 韩语, japanese 日语, cantonese 粤语, french 法语, german 德语, spanish 西班牙语, russian 俄语, italian 意大利语, thai 泰语 | 音频语言优先 |
| audio_priority_aac/ac3/eac3/dts/truehd/flac | int | 1 each | smaller = higher priority; all equal → skip format compare | 音频格式顺序 |
| subtitle_priority_sort_types | CSV | `language,format` | SubtitlePrioritySortType language 语言类型 / format 字幕格式 | 字幕优先级调整 |
| subtitle_language_priorities | encoded map | defaults: simplified_chinese 1, simplified_chinese_bilingual 2, chinese 3, chinese_bilingual 4, traditional_chinese 5, traditional_chinese_bilingual 6, english/japanese/korean 7, other 8 | `SubtitleLanguagePriorityType.java` | 字幕语言顺序 |
| subtitle_format_priorities | encoded map | ass_ssa, srt, vtt, pgs, dvb, sub, other (labels ASS/SSA,SRT,VTT,PGS,DVB,SUB,其他) | `SubtitleFormatPriorityType.java` | 字幕格式顺序 |

## 2. SP:`server_configs` (ServerPreferences.java)
| Key | Type | Notes |
|---|---|---|
| servers | JSON list<ServerConfig> | fields (`data/model/ServerConfig.java` @SerializedName): id, alias, protocol, host, port, path(""), username, password, userId?, accessToken?, deviceId?, lastLoginTime(0), isVerified(false), directOnly(false), enableStrmDirectPlay(false), useEmbyPrefix(true, deprecated), trustAllCerts(false), backupRoutes([]: {id, alias, protocol, host, port, path, directOnly}), activeBackupRouteId?, customIconPath?, customIconSourceUrl?, customIconName?, note?, lastPlaybackAccessTime(0), serverType(null→EMBY; EMBY/JELLYFIN). Legacy field `strictRequestMode` stripped. Default alias "我的Emby服务器". |
| server_order | JSON list<String> | ids, edited via 服务器排序 |
| last_used_server | String | id; auto-enter on launch |

## 3. DataStore files
### DS:`theme_settings` (keys `defpackage/k44.java`, reader `m7.java`)
| Key | Type | Default | Values |
|---|---|---|---|
| theme_preset | String | `dark` | `dark` 深色 ("黑色系背景，白色系文字，适合夜间和影院环境。") / `light` 亮色 ("白色系背景，黑色系文字，适合白天和高亮环境。") (`AppThemePreset.java`) |
| dark_theme_style | String | `ember_orange` | pure_black 纯黑, ember_orange 余烬暗橙, obsidian_violet 曜石暗紫, midnight_blue 子夜深蓝, pine_green 松影暗绿, graphite 石墨深灰, noir_magenta 夜幕品红 (`DarkThemeStyle.java`) — label 深色背景模式 |
| light_background_style | String | `plain_white` | plain_white 素白, morning_blue 晨雾蔚蓝, sakura_blush 樱语柔粉, iris_breeze 鸢尾晴岚, spring_mint 春芽薄荷, apricot_dawn 杏霞晨光, coral_haze 珊瑚轻霞 (`LightThemeBackgroundStyle.java`) — 亮色背景模式 |
| dark_theme_glow_position | String | `left_top` | left_top 左上 / center_top 中上 / right_top 右上 — 色雾位置 |
| accent_follows_theme | bool | true | 界面强调色: 跟随背景模式 |
| detached_focus_border_enabled | bool | true | 悬浮边框 ("边框与卡片留白") |
| card_size_level | int | 5 | 1–12 (`AppCardSizeLevel` MIN 1, DEFAULT 5, MAX 12; `next()` wraps) — 媒体卡片尺寸 / 卡片大小等级 "N 级" |

### DS:`danmaku_settings` (`DanmakuSettingsManager.java`, `DanmakuSettings.java`, UI `defpackage/id0.java`)
| Key | Type | Default | Range (UI hint) | Label |
|---|---|---|---|---|
| engine | String (la0 name) | `AKDANMAKU` | `AKDANMAKU` / `CANVAS` (自研, experimental) | 弹幕引擎 |
| speed | float | 1.0 | 0.3–2.0 ("值越大滚动越快") | 弹幕速度 |
| size | float | 1.0 | 0.5–3.0 | 弹幕大小 |
| screen_part | float | 1.0 | 0.05–1.0 step 0.05 ("1.0 为全屏") | 弹幕显示区域 |
| opacity | int | 100 | 0–100 | 透明度 |
| time_offset_sec | int | 0 | ± ("正值延后，负值提前") | 弹幕延迟 |
| show_top | bool | true | | 顶部弹幕 |
| show_bottom | bool | false | | 底部弹幕 |

### SP:`danmaku_prefs`
| Key | Type | Default | Notes |
|---|---|---|---|
| danmaku_config | JSON DanmakuConfig | `{enabled:false, apiUrl:"", apiUrls:[], apiNames:[], apiUrlsUseProxy:{}, autoMatch:true}` | ≤5 APIs; display name fallback "弹幕API n" (`DanmakuConfig.java:271`). Edited in 弹幕配置 (TV + phone 8766). |
| danmaku_visible | bool | true | player 显示弹幕 开/关 |
SP:`danmaku_memory`: `episode_danmaku_memory` [{itemId, episodeId, animeTitle, episodeTitle, apiUrl, timestamp}], `season_danmaku_memory` [{seasonId, animeId, animeTitle, apiUrl, timestamp}], `movie_danmaku_memory`.

### DS:`decoder_settings` (`DecoderSettings.java`, UI `defpackage/w2.java`, `e40.java`, `jj.java`)
| Key | Type | Default | Values / label |
|---|---|---|---|
| decoder_mode | String | `auto` | `auto` 自动 / `hardware` 硬解码 (HW/GPU) / `software` 软解码 (SW/CPU) — 视频解码 |
| audio_decoder_mode | String | `auto` | `auto` / `force_ffmpeg` 强制FFmpeg解码音频 (PREFER 优先FFmpeg) — 音频解码 |
| audio_passthrough_priority_enabled | bool | false | 音频直通优先 ("外接功放/回音壁时尝试优先让系统直通"); disabled automatically when audio delay ≠0 |
| dv7_compatibility_enabled | bool | false | DV7 兼容播放 ("非杜比设备建议开启，若原生支持请关闭") |

### DS:`intro_outro_settings` (`IntroOutroSettings.java`, UI `defpackage/ti0.java`)
| Key | Type | Default | Label |
|---|---|---|---|
| auto_priority | bool | true | 标记优先级: 自动标记优先 |
| skip_intro | bool | false | 跳过片头 |
| skip_outro | bool | false | 跳过片尾 |
| skip_intro_confirm | bool | false | 跳过片头需确认 |
| skip_outro_confirm | bool | false | 跳过片尾需确认 |
| intro_db_enabled | bool | false | 第三方补充 IntroDB |
| the_intro_db_enabled | bool | false | 第三方补充 TheIntroDB |
SP:`intro_outro_memory` / `season_intro_outro_memory`: [{seasonId, manualIntroTime(ms)?, manualOutroRemainingMs?, timestamp}].
Validation (`defpackage/pp1.java`): 片头 ≤ half duration; 片尾 ≥ half; intro < outro; gap ≥ 10 s.

### DS:`proxy_settings` (`ProxySettings.java`, `ProxyConfig.java`)
| Key | Type | Default |
|---|---|---|
| proxy_enabled | bool | false |
| proxy_protocol | String | `HTTP` (HTTP / HTTPS / SOCKS5) |
| proxy_host | String | `<原作者局域网地址，已略>` (author's LAN default — ours should default empty) |
| proxy_port | int | 7890 |
| proxy_username / proxy_password | String | "" |
| proxy_bypass_lan | bool | true (局域网不代理) |

### DS:`dlna_settings` (`dlna/DlnaSettings.java`, `DlnaConfig.java`)
dlna_enabled false · dlna_device_name "柴柴TV" · dlna_auto_play false · dlna_use_proxy_default false (默认使用代理播放) · dlna_trust_all_certs false (信任所有证书).

### DS:`buffer_settings` (`hv.java`, reader `m7.java` case 1, UI `defpackage/jv.java`)
| Key | Type | Default | Range | Label |
|---|---|---|---|---|
| memory_buffer_size_mb | int | clamp(maxHeapMB/2, 30, 120) floored to 10 (`hh4.m()`) | 30–400 | 缓冲大小 ("建议不超过 1/2 最大堆内存") |
| buffer_time_seconds | int | 120 | 60–1800 | 缓冲时长 (秒; "先达到哪个就停止") |
| next_episode_preload_enabled | bool | false | Media3 only, ⚠ risk | 下一集预加载 |

### DS:`player_engine_settings` (`cz2.java`, reader `m7.java` case 9, UI `dz2.java`, `hz2.java`, `li0.java`)
| Key | Type | Default | Values |
|---|---|---|---|
| default_engine | String | `media3` | `media3` (默认内核，字幕/音轨/解码设置支持最完整) / `mpv` (兼容性内核…对硬件要求较高) |
| last_used_engine | String? | null | |
| remember_last_engine | bool | true | |
| auto_fallback_on_error | bool | false | 失败时自动尝试 mpv (Media3 错误码 300x/400x → mpv once) |
| mpv_consecutive_failures | int | 0 | ≥2 → mpv disabled 30 min |
| mpv_disabled_until_ms | long | 0 | |
| mpv_vo | String | `gpu` | `gpu` (经典 GL) / `gpu-next` (libplacebo) / `mediacodec_embed` 硬件直通（无字幕） — 视频输出模式 |
| mpv_hwdec | String | `hw_plus` | `auto` 自动 / `hw_plus` 硬解直连 hw+ / `hw` 硬解拷贝 hw / `sw` 软解 sw — 解码模式 |
| mpv_render_scale | String | `1080p` | `1080p` / `native` (跟随显示分辨率) / `720p` (推荐) / `540p` — 渲染分辨率 |

### DS:`library_visibility_settings` (`e02.java`)
hidden_library_pairs StringSet (serverId|libraryId) · hidden_library_ids StringSet. UI 隐藏媒体库 (媒体菜单).

### DS:`subtitle_font_settings` (`wv3.java`)
fonts StringSet (imported font entries) · selected_font_id String? (null = 使用系统默认字体). UI 管理字体 / 字幕字体管理.

## 4. Other SharedPreferences
### SP:`subtitle_preferences` (`SubtitlePreferences.java`)
| Key | Type | Default | Notes |
|---|---|---|---|
| subtitles_enabled | bool | true | 字幕开关 |
| bitmap_subtitle_brightness | int | 80 | 5–100 step 5 — 图形字幕亮度（全局） |
| bitmap_subtitle_brightness_enabled | bool | true | 图形字幕亮度增强（全局） |
| movie_subtitle_prefs_v2 | JSON [{itemId, mediaSourceId, currentTrackIndex, currentTrackTitle, currentApiStreamIndex?, memoryEnabled?, timestamp}] | | per movie |
| series_subtitle_prefs_v2 | JSON [{seriesId, currentLanguageType, currentSubtitleTitle?, displaySettings map, memoryEnabled?, timestamp}] | | per series |
| `subtitle_*` display | SubtitleDisplaySettings {verticalOffset 0.0, scale 1.0, timeOffsetMs 0, colorOrdinal 0} | | 垂直偏移 / 大小缩放 / 时间偏移（+延后，-提前） / 字幕颜色 |
SubtitleColor: WHITE 白色, YELLOW 黄色, CYAN 青色, GREEN 绿色, MAGENTA 洋红, RED 红色, BLUE 蓝色, ORANGE 橙色.

### SP:`playback_memory_preferences` (`defpackage/au2.java`)
movie_video_memories_v1 / season_video_memories_v1: VideoVersionMemory {key, itemId, mediaSourceId, quality, resolutionSortValue, stableMatchIndex, timestamp};
movie_audio_memories_v1 / season_audio_memories_v1: AudioTrackMemory {key, itemId, apiStreamIndex, titleKey, languagePreference, codecType, channelCount, timestamp}.
UI toasts "已记住视频版本选择/已取消视频版本记忆", "已记住音轨选择/已取消音轨记忆", "已记住字幕选择/已取消字幕记忆".

### SP:`online_subtitle_settings` (`defpackage/qk2.java`, model `rj2.java`)
online_subtitle_enabled true · online_subtitle_assrt_token "" (blank → built-in token, REDACTED; ours: no built-in) · online_subtitle_assrt_protocol `https` (`https`/`http`) · online_subtitle_assrt_use_proxy false · online_subtitle_assrt_api_host "" (domain[:port] only).

### SP:`trakt_settings` (`defpackage/u74.java`)
trakt_enabled false (启用 Trakt 同步) · trakt_access_token "" · trakt_refresh_token "" · trakt_access_token_expires_at_ms 0 · trakt_prompt_cloud_progress true (播放前询问云端进度) · trakt_sync_local_progress_to_trakt false (上传本地进度到 Trakt) · trakt_minimum_progress_difference_seconds 60 (提示阈值).
`trakt_client_id` / `trakt_client_secret` are **removed** by the original (built-in creds REDACTED); ours must store user-provided values.

### SP:`webdav_sync_settings` (`defpackage/xf4.java`)
webdav_server_url "" · webdav_username "" · webdav_password "" · webdav_sync_server_configurations true · webdav_sync_app_settings true.

### SP:`library_sort_settings` (`defpackage/hf0.java`)
sort_option `LAST_CONTENT_ADDED` (see api-contracts §1.4 table) · sort_descending true · per_library_sort_enabled false (每个媒体库单独记忆排序) · home_follow_library_sort false (首页横向列表跟随媒体库排序) · `lib_sort_option_<server|library>` / `lib_sort_descending_<…>` per-library overrides.

### SP:`episode_sort_settings` (`defpackage/af0.java`, `aq0.java`, `l01.java`)
sort_option `TITLE` (TITLE 标题 / added 添加时间) · sort_descending true. UI 标题正序/标题倒序 (`ok0.java`).

## 5. WebDAV snapshot scope (`defpackage/wf4.java`, `yf4.java`)
Snapshot `{schemaVersion, exportedAtMs, appVersionName, deviceModel, serverState?, appSettingsState?}` →
`ChaiChaiEmby/sync-config.json`. serverState = servers + order + last used (incl. passwords/tokens). appSettingsState includes
danmaku config, proxy, online subtitle, icon library URL, theme, buffer, DLNA, episode/library sort, Trakt basic config
(enabled/prompt/sync/threshold; not tokens), plus UserPreferences UI flags (aggregate*, enable*, disableTopNavFocusRefresh,
systemTime/NetworkSpeed modes, playerStatusTextSize, qrNetworkInterfaceName, serverIconLibraryUrl). Excludes fonts and player prefs.
