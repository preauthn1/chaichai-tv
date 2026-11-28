# Phone-config HTTP servers (QR "手机扫码") — ChaiChaiEmbyTV v0.3.2-alpha5

All servers are embedded **NanoHTTPD** instances in `com/dh/myembyapp/server/*.java` (+ DLNA in `com/dh/myembyapp/dlna/`).
The TV shows a QR code of `http://<lan-ipv4>:<port>/`. IP chosen by `defpackage/pq0.java#r` (QrNetworkAddressResolver):
user-selected interface (`emby_prefs/qr_network_interface_name`, screen "扫码网络") else the active network's IPv4, else first IPv4;
fallback display `http://192.168.1.1:<port>`.

Common conventions (every server below):
* `GET /` → `text/html; charset=UTF-8` single page (inline CSS+JS, `lang="zh-CN"`, mobile viewport). Values are HTML-escaped (`& " < >`).
* Submit is `fetch(POST, JSON, 'Content-Type: application/json; charset=UTF-8')` unless noted. Body read via `session.parseBody(map)` → `map["postData"]`.
* Any other path/method → `404 text/plain "Not Found"`. Exceptions → `500 "Error: <msg>"`.
* On success the TV-side callback runs on the main dispatcher; the TV dialog that showed the QR updates its form/state live.
* Port selection: try DEFAULT, on `EADDRINUSE` increment up to MAX (inclusive), any other IOException aborts; returns null → TV shows "配置服务启动失败".
* Server is stopped when the TV dialog closes (`stopServer()`).

| # | Server class (manager) | Purpose / TV entry | Port(s) | Routes |
|---|---|---|---|---|
| 1 | `ConfigServer` (`ConfigServerManager`) | Add/Edit Emby server form ("📱 手机扫码配置", `defpackage/u2.java`) | 8764 → **down** to 8750 (loop `for i=8764; i>8749; i--`; const DEFAULT_PORT 8765 unused for loop) | `GET /`, `POST /config` |
| 2 | `DanmakuConfigServerManager.DanmakuConfigServer` | 弹幕配置 (danmaku API list) | fixed **8766** | `GET /`, `POST /config` |
| 3 | `SearchInputServerManager.SearchInputServer` | 影片搜索 keyboard (search page "扫码搜索") | 8767 → 8799 | `GET /`, `POST /search` |
| 4 | `DanmakuSearchInputServerManager.DanmakuSearchInputServer` | 弹幕搜索 keyword (player danmaku manual search) | fixed **8768** | `GET /`, `POST /search` |
| 5 | `OnlineSubtitleSearchInputServerManager` | 在线字幕搜索 keyword (ASSRT) | fixed **8769** | `GET /`, `POST /search` (form-urlencoded) |
| 6 | `OnlineSubtitleConfigServer` (`OnlineSubtitleConfigServerManager`) | 在线字幕配置 (ASSRT key/host/protocol/proxy) | 8770 → 8799 | `GET /`, `POST /save` |
| 7 | `BackupRouteConfigServer` (`BackupRouteConfigServerManager`) | 备用线路管理 (≤50 backup routes) | 8771 → 8799 | `GET /`, `POST /save` |
| 8 | `WebDavSyncConfigServer` (`WebDavSyncConfigServerManager`) | WebDAV 同步 config | 8772 → 8799 | `GET /`, `POST /save` (JSON reply) |
| 9 | `ProxyConfigServer` (`ProxyConfigServerManager`) | 代理配置 | 8760 → 8764 | `GET /`, `POST /save` |
| 10 | `ServerIconLibraryInputServer` (`ServerIconLibraryInputServerManager`) | 图标库 URL | 8780 → 8799 | `GET /`, `POST /save` |
| 11 | `SubtitleFontUploadServer` (`SubtitleFontUploadServerManager`) | 上传字幕字体 (.ttf/.otf) | 8768 → 8799 | `GET /`, `POST /upload` (multipart) |
| 12 | `dlna/DlnaHttpServer` (`DlnaService`) | DLNA MediaRenderer (not a phone form) | 49152 → 65535 | UPnP routes, see §12 |

Note: #4 (8768 fixed) and #11 (8768 first) can collide; #11 increments, #4 just fails ("弹幕搜索服务器启动失败"). Our port: keep ranges but always increment.

---------------------------------------------------------------------------------------------------

## 1. Emby server config — `server/ConfigServer.java`
Page title "Emby 服务器配置" / h1 "📺 Emby 服务器配置". Pre-filled from the server being edited (`serveHtmlPage`): protocol select, port default 8096.

| id | type | label | notes |
|---|---|---|---|
| alias | text, required | 服务器别名 | |
| note | text | 备注（可选） | |
| protocol | select http/https | 协议 | |
| host | text, required | 服务器地址 | JS `parseUrl`: on input, strips `http(s)://` → sets protocol; trailing `/`; `:port` → sets port field |
| port | number | 端口 | default 8096 |
| path | text | 路径（可选） | |
| username | text | 用户名 | |
| password | password | 密码（可选） | |
| directOnly | checkbox | 仅直连（不使用代理） | |
| enableStrmDirectPlay | checkbox | STRM直链播放 | |
| trustAllCerts | checkbox | ⚠️ 信任所有SSL证书（不安全） (red) | |

`POST /config` body:
```json
{"alias":"","note":"","protocol":"http|https","host":"","port":8096,"path":"","username":"","password":"",
 "directOnly":false,"enableStrmDirectPlay":false,"trustAllCerts":false}
```
Headers also `Accept-Charset: UTF-8`. Server: missing body → `400 "No data"`; Gson → `ConfigData`; callback `onConfigReceived(ConfigData)`; `200 text/plain "OK"`.
TV: fills the add/edit form on the right in real time ("扫码后填写的内容会实时同步到右侧表单"); user then presses 保存 which verifies connection (login) and saves.

## 2. Danmaku config — `server/DanmakuConfigServerManager.java` (port 8766)
Title "弹幕配置" / "🎯 弹幕配置". Fields: `enabled` checkbox "启用弹幕功能"; for n=1..5: `apiName{n}` text "弹幕API n 名称", `apiUrl{n}` text "弹幕API n 地址", `useProxy{n}` checkbox (使用代理). Pre-filled from current `DanmakuConfig`.
Body:
```json
{"enabled":true,"apiUrl":"<first non-empty url or ''>","apiUrls":["u1","u2","u3","u4","u5"],
 "apiNames":["name1|'弹幕API1'",...],"apiUrlsUseProxy":{"0":false,"1":false,"2":false,"3":false,"4":false}}
```
(`autoMatch` not sent → Gson default.) Server: `400 "No data"` if empty; Gson → `DanmakuConfig`; `200 application/json {"success":true}`.
TV: saves `danmaku_prefs/danmaku_config` and re-initializes `DanmakuApiClient`. Success toast on phone 3 s, error 5 s.

## 3. Movie search input — `server/SearchInputServerManager.java` (8767–8799)
Title "影片搜索" / "🔍 影片搜索". Input `searchInput` + button `searchBtn` "📺 发送到电视"; Enter submits. Phone keeps history in
`localStorage['searchHistory']` (max 10, shows 5, click to resend). Body `{"keyword":"..."}`.
Server: parses JSON `keyword` (falls back to raw body), `200 {"success":true}`. TV: sets search box text and runs search (server search or aggregate search).

## 4. Danmaku search input — `server/DanmakuSearchInputServerManager.java` (8768)
Same page as #3, title "弹幕搜索" / "🎬 弹幕搜索", history key `danmakuSearchHistory`. Body `{"keyword":"..."}` → `200 {"success":true}`.
TV: runs dandanplay `search/episodes?anime=<kw>` in the danmaku search dialog.

## 5. Online subtitle search input — `server/OnlineSubtitleSearchInputServerManager.java` (8769)
Title "在线字幕搜索" / h1 "字幕搜索". Body **form-urlencoded** `keyword=<encodeURIComponent>`. Server reads `session.getParameters()["keyword"]`;
blank → `400 "Keyword is required"`; ok → `200 text/plain "OK"`; error → `500 "Internal Server Error"`.
TV: ASSRT search dialog ("在线字幕搜索 (ASSRT)", "暂无搜索结果，扫码重新输入").

## 6. Online subtitle (ASSRT) config — `server/OnlineSubtitleConfigServer.java` (8770–8799)
Title "在线字幕配置". Intro text: "字幕服务由 assrt.net 提供。可直接启用并使用内置 Key；若你有自己的 API Key，填写后会优先使用你的配置。"
Fields: `apiKey` text (assrt API Key（可选）), radio `protocol` = `https` "HTTPS（默认）" | `http` "HTTP（兼容老电视证书问题）",
`apiHost` text "API 替代域名（可选）" (hint: 留空使用 api.assrt.net，可含端口，不要填写接口路径), `enabled` checkbox "启用在线字幕",
`useProxy` checkbox "在线字幕使用内置代理".
Body `{"apiKey":"","enabled":true,"protocol":"https","apiHost":"","useProxy":false}`.
Server: missing body `400 "Missing body"`; `enabled` default true, `useProxy`/`apiHost` default to current; host validated by
`defpackage/rk2.a` (domain[:port] only) else `400 "API 域名无效，请仅填写域名（可含端口），不要包含路径、参数或账号"`; bad JSON `400 "Invalid JSON"`; ok `200 {"success":true}`.
TV: persists `online_subtitle_settings` (see settings ledger). Phone message "保存成功，请返回电视确认".

## 7. Backup routes — `server/BackupRouteConfigServer.java` (8771–8799)
Title "备用线路管理". Server injects `escapedServerAlias` and `initialRoutesJson` (Gson of current routes, `</`→`<\/`, max 50) into JS `let routes = [...]`.
Phone UI: list of entries "备用线路 N" with 删除 button; fields per route: 服务器别名 (alias), 协议 select http/https, 服务器地址 (host; pasting a full URL auto-splits protocol/host/port/path),
端口 (digits only, default 443), 路径（可选） (placeholder "如 emby 或 media"), 仅直连 checkbox. "+ 新增线路" adds
`{id: crypto.randomUUID()|route-<ts>-<n>, alias:"备用线路<n>", protocol:"https", host:"", port:443, path:"", directOnly:true}`; max 50 ("最多只能配置 50 条备用线路").
Client validation: alias required, host required, port 1–65535 ("第 N 条线路缺少服务器别名/缺少服务器地址/端口无效").
Body `{"routes":[{id,alias,protocol,host,port,path,directOnly}, ...]}`.
Server: blank `400 "Missing body"`; take first 50; re-validate same messages (IllegalArgumentException → 500 with message); normalize via `ServerConfigKt.normalizeBackupRouteConfig`;
`200 {"success":true}`. TV: replaces the server's `backupRoutes` (toast "已通过手机扫码导入 N 条备用线路", `defpackage/oq.java`).

## 8. WebDAV sync config — `server/WebDavSyncConfigServer.java` (8772–8799)
Title "WebDAV 同步". Text: 固定使用目录 `ChaiChaiEmby`，同步文件名为 `sync-config.json`.
Fields: `serverUrl` 服务器地址, `username` 账号, `password` 密码; toggle switches `syncServersBtn` "同步服务器配置" (包含服务器地址、账号、密码、Token、备用线路和最后使用服务器) and
`syncSettingsBtn` "同步应用设置" (包含弹幕源配置、代理、在线字幕、图标库 URL、主题、缓冲、DLNA、排序和 Trakt 基础配置；不包含字幕字体文件、播放器相关偏好和 Trakt 授权 Token). Initial values injected as JS literals (escapeJson).
Body `{"serverUrl":"","username":"","password":"","syncServerConfigurations":true,"syncAppSettings":true}`.
Server: blank `400 "Missing body"`; non-object `400 "Invalid payload"`; trims strings; defaults true; replies **`200 application/json` with the saved config echo** `{serverUrl,username,password,syncServerConfigurations,syncAppSettings}` which the page re-renders.
TV: updates `webdav_sync_settings` ("已通过扫码回填 WebDAV 地址、账号、密码与同步范围。", `defpackage/ec0.java`).

## 9. Proxy config — `server/ProxyConfigServer.java` (8760–8764)
Title "代理配置". Fields: `enabled` checkbox, radio `protocol` HTTP | HTTPS | SOCKS5, `host` "代理服务器", `port` "端口", `username` "用户名（可选）", `password` "密码（可选）", `bypassLan` checkbox (局域网不代理).
Client validation: port 1–65535 ("请输入有效的端口号（1-65535）").
Body `{"enabled":false,"protocol":"HTTP","host":"","port":7890,"username":"","password":"","bypassLan":true}`.
Server: blank `400 "Missing body"`; `optBoolean("enabled",false)`, `optString("protocol","HTTP")` → `ProxyProtocol.valueOf` (fallback HTTP), host/username trimmed, `optInt("port",7890)`, `optBoolean("bypassLan",true)`;
`200 {"success":true}`. TV: fills proxy dialog ("已通过扫码导入代理配置", `defpackage/nz.java`), saving updates `proxy_settings` + `RetrofitClient.updateProxy`.

## 10. Server icon library URL — `server/ServerIconLibraryInputServer.java` (8780–8799)
Title "图标库 URL". Text "输入图标库 JSON 地址并保存，电视会立即加载图标列表。支持直接粘贴 http/https 链接。" Field `url`, button "保存到电视".
Body `{"url":"..."}`; client requires non-empty ("请输入图标库 URL"). Server: `400 "Missing body"` / `400 "Missing url"`; `200 {"success":true}`.
TV: saves `emby_prefs/server_icon_library_url` and loads the library (validation in `defpackage/ql3.java`: http/https only).

## 11. Subtitle font upload — `server/SubtitleFontUploadServer.java` (8768–8799)
Title "上传字幕字体". Text "支持 .ttf / .otf。上传后会自动同步到电视。" `<input type=file id=file>` + label "选择字体文件".
`POST /upload` multipart FormData: `fontfile` (file), `fontname` (encodeURIComponent(file.name)).
Server: temp file from `files["fontfile"]` (missing → `400 "No file"`); filename from `fontname` param (URL-decoded) else original; extension must be `ttf|otf` else `400 "Unsupported format"`;
saved to `filesDir/subtitle_fonts/<name>.<ext>` (default name prefix "字体_"); `200 text/plain "OK"`. TV: registers font in `subtitle_font_settings/fonts` ("字体上传成功：").

---------------------------------------------------------------------------------------------------

## 12. DLNA renderer — `dlna/DlnaService.java`, `dlna/DlnaHttpServer.java`
* Foreground service (`foregroundServiceType=mediaPlayback`), notification channel `dlna_service_channel` "DLNA 投屏服务"; title "DLNA 投屏已开启", text "设备名称: <name>".
* Multicast lock `dlna_multicast_lock`; SSDP on `239.255.255.250:1900`. UUID persisted in `dlna_prefs/device_uuid`.
* SSDP: answers `M-SEARCH` for ST ∈ {`ssdp:all`, `upnp:rootdevice`, `urn:schemas-upnp-org:device:MediaRenderer:1`, `urn:schemas-upnp-org:service:AVTransport:1`, (RenderingControl, ConnectionManager, uuid)}; periodic `NOTIFY * HTTP/1.1` (`CACHE-CONTROL: max-age=1800`, `LOCATION: http://<ip>:<port>/description.xml`) for rootdevice, uuid, MediaRenderer:1, AVTransport:1, RenderingControl:1, ConnectionManager:1.
* HTTP port: first free in 49152–65535.

| Route | Method | Response |
|---|---|---|
| `/description.xml` | GET | device-1-0 XML: deviceType MediaRenderer:1, friendlyName=<deviceName> (default "柴柴TV"), manufacturer "ChaiChai", manufacturerURL/modelURL `https://github.com/chaichai`, modelName "ChaiChaiTV", modelNumber "1.0", UDN uuid, services AVTransport/RenderingControl/ConnectionManager (SCPDURL `/X.xml`, controlURL `/X/control`, eventSubURL `/X/event`) |
| `/AVTransport.xml`, `/RenderingControl.xml`, `/ConnectionManager.xml` | GET | SCPD XML |
| `/AVTransport/control` | POST (SOAP, action = SOAPACTION suffix after `#`) | `SetAVTransportURI` (reads `CurrentURI`, `CurrentURIMetaData`, title from `dc:title`; state STOPPED; → `DlnaService.handlePlayRequest` broadcast `com.dh.myembyapp.dlna.PLAY_REQUEST` extras uri/title/metadata), `SetNextAVTransportURI` (logged only), `Play` (PLAYING, broadcast CONTROL cmd=play), `Pause` (PAUSED_PLAYBACK, cmd=pause), `Stop` (STOPPED, cmd=stop), `Seek` (Unit REL_TIME/ABS_TIME `HH:MM:SS[.mmm]` → ms, cmd=seek, extra position), `GetTransportInfo`, `GetPositionInfo` (Track 1, TrackDuration, RelTime/AbsTime from player-reported state), `GetMediaInfo` (NrTracks 1, MediaDuration, CurrentURI, metadata), `GetTransportSettings` (PlayMode NORMAL), `GetDeviceCapabilities` (PlayMedia NETWORK,NONE), `GetCurrentTransportActions` (by state: NO_MEDIA_PRESENT→Play; STOPPED→Play,Seek; PAUSED_PLAYBACK→Play,Stop,Seek; PLAYING→Pause,Stop,Seek; else Play,Pause,Stop,Seek). Player pushes state via `DlnaHttpServer.updatePlaybackState(state, positionMs, durationMs)` |
| `/RenderingControl/control` | POST | `GetVolume` → 50, `SetVolume` ack, `GetMute` → 0, `SetMute` ack |
| `/ConnectionManager/control` | POST | `GetProtocolInfo`, `GetCurrentConnectionIDs`, `GetCurrentConnectionInfo` |
| `*/event` | SUBSCRIBE / UNSUBSCRIBE | 200 with `SID: uuid:<random>` / 200; other methods 405 |
| other | – | 404 |

TV action on PLAY_REQUEST (`MainActivity` receiver, `defpackage/o42.java`): stores a pending `lr0(uri,title,metadata)` request in MainActivity state which the nav host turns into a direct-URL player session (title from DIDL `dc:title`); `dlna_auto_play` controls whether it starts without confirmation (exact prompt UI UNVERIFIED);
uses proxy when `dlna_use_proxy_default`, trust-all when `dlna_trust_all_certs` (`RetrofitClient.getOkHttpClientForDlna`). Player reports position/duration back for GetPositionInfo.
Settings screen strings (`defpackage/li0.java`): "DLNA 投屏设置", "启用 DLNA 投屏", "默认使用代理播放", "信任所有证书", "设备名称（在控制端显示）", "✓ 服务运行中，设备「X」可被发现".
