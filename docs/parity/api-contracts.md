# API Contracts — ChaiChaiEmbyTV v0.3.2-alpha5 (com.dh.myembyapp)

Source: jadx output `/root/work/chaichai-ref/jadx/sources/`. Paths below are relative to that root
(`com/dh/myembyapp/...` = named classes, `defpackage/xx.java` = obfuscated). Every fact cites its file.
**Secrets policy**: embedded credentials (dandanplay AppId/AppSecret, Trakt client id/secret/api-key,
ASSRT built-in token) exist in the original. Values are **REDACTED** here. Our app must make all of them
user-configurable (settings + phone-config page), with no compiled-in secrets.

---------------------------------------------------------------------------------------------------

## 1. Emby / Jellyfin

### 1.1 Base URL rule — `data/api/MediaServerUrls.java#apiBaseUrl`
```
base   = trimEnd(serverFullUrl, '/') + "/"
if serverType == JELLYFIN                       -> base
elif last non-empty path segment == "emby" (ci) -> base
else                                            -> base + "emby/"
```
* `ServerConfig.getFullUrl()` (`data/model/ServerConfig.java`) = `protocol://host:port` + normalizeServerPath(path) + `/`.
  Default port for protocol: https→443, else 80 (`ServerConfigKt.defaultPortForProtocol`).
* Host field accepts a pasted URL; `ServerConfigKt.normalizeServerEndpoint` parses scheme/host/port/path out of it.
* Retrofit default baseUrl placeholder `http://127.0.0.1:8096/` (`RetrofitClient.java:83`).
* `tokenParameter(type)` = `ApiKey` for Jellyfin, `api_key` for Emby.
* `isServerUrl(url, base)`: same scheme+host+port and path == base path or startsWith base path + "/".
* `resolveMediaUrl(base, type, raw, token)`: relative paths starting `Videos|Audio|Items|emby` resolved against
  apiBaseUrl (strip duplicated base path / leading `emby/`); absolute URLs outside the server returned as-is.
  For Jellyfin URLs on the server: strip `/emby/` prefix, rename `api_key`→`ApiKey`, append `ApiKey=<token>` if absent.
* `ServerConfig.useEmbyPrefix` is serialized but marked "不再使用，保留仅为向后兼容" (`ServerConfig.java` string).

### 1.2 Auth headers — `data/api/RetrofitClient.java` (lines ~503-870)
```
X-Emby-Authorization / Authorization value:
MediaBrowser [Token="<token>", ]Client="chaichai", Device="AndroidTV", DeviceId="<deviceId>", Version="<appVersion>"
```
* `Token="…", ` segment only when token non-empty.
* Emby: header `X-Emby-Authorization` + `X-Emby-Token: <token>` (when non-empty).
* Jellyfin: remove `X-Emby-*`, send `Authorization: <same value>`.
* Every API request also: `Accept: application/json`, `Accept-Language: zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7`,
  `User-Agent: chaichai/<version>` (`buildUserAgent`); POST/PUT add `Content-Type: application/json`.
* Version constant used in places: `"0.3.2-alpha5"` (e.g. `server/BackupRouteConfigServerManager$fetchServerDomains$2.java`).
* DeviceId: SharedPreferences `emby_device_prefs` / `device_id` (`data/DeviceIdManager.java`); per-server `ServerConfig.deviceId` also stored.
* 401 on a same-server request (not `Users/AuthenticateByName`) → `UnauthorizedNotifier.notifyUnauthorized` → silent re-login
  (`defpackage/bn3.java` "ServerReloginManager": 缺少账号，无法静默重登 / 登录凭据无效，已停止自动重登).
* Media (ExoPlayer/DLNA) OkHttp clients inject the same auth headers only for URLs on the active server (`createMediaAuthInterceptor`).
* Timeouts: API 30s connect/read/write; server discovery callTimeout 5s; video client read 10s, callTimeout 0, pool(5, 5 min).
* Per-server `trustAllCerts` → trust-all SSL + hostname verifier true. Proxy: see §6.

### 1.3 Login
`POST Users/AuthenticateByName` body map (`defpackage/bw0.java:82`):
`{"Username": <username>, "Password": <password>, "Pw": <password>}` → `AuthenticationResult{AccessToken, ServerId, User:EmbyUser}`.
Public probe/ping: `GET <apiBase>System/Info/Public` (`defpackage/km3.java:74`) — latency buckets (`data/model/ServerPingState.java`):
≤100ms GOOD, ≤200 NORMAL, ≤300 WARNING, ≤500 HIGH, else BAD; non-2xx → HTTP_ERROR(code); failure → UNREACHABLE.

### 1.4 EmbyApiService endpoints — `data/api/EmbyApiService.java`
Defaults are from the `$default` bridges in the same file; "(D:…)" = default value.

| Method | HTTP | Path | Params (Query unless noted) | Returns |
|---|---|---|---|---|
| getPublicSystemInfo | GET | `System/Info/Public` | – | raw body |
| getItemCounts | GET | `Items/Counts` | – | ItemCounts |
| authenticateUser | POST | `Users/AuthenticateByName` | @Body Map<String,String> | AuthenticationResult |
| getLibraries | GET | `Users/{userId}/Views` | Fields | LibraryQueryResult |
| getLiveTvChannels | GET | `LiveTv/Channels` | UserId, Fields, EnableImages, ImageTypeLimit, EnableImageTypes, EnableUserData, AddCurrentProgram, SortBy, SortOrder, StartIndex, Limit | QueryResult |
| getUser | GET | `Users/{userId}` | – | JsonObject (Configuration used for library order) |
| updateUserConfiguration | POST | `Users/{userId}/Configuration` | @Body JsonObject (sets `OrderedViews`, `defpackage/iy0.java`) | Unit |
| getLatestMedia | GET | `Users/{userId}/Items/Latest` | Limit (D:20), Fields (D:`PrimaryImageAspectRatio,BasicSyncInfo,ProductionYear,PremiereDate,CommunityRating`), ParentId (D:null) | List<MediaItem> |
| getResumeItemsV2 | GET | `Users/{userId}/Items/Resume` | Limit, Recursive, Fields, ImageTypeLimit, EnableImageTypes, MediaTypes | QueryResult |
| getResumeItemsForSeries | GET | `Users/{userId}/Items/Resume` | ParentId, Limit, Recursive, Fields, MediaTypes | QueryResult |
| getLastPlayedEpisodeForSeries | GET | `Users/{userId}/Items` | ParentId, Limit, Recursive, IncludeItemTypes, SortBy, SortOrder, Filters, Fields | QueryResult |
| getResumeItems | GET | `Users/{userId}/Items` | Limit, Filters, Recursive, SortBy, SortOrder, Fields | QueryResult |
| getItems | GET | `Users/{userId}/Items` | ParentId, SortBy, SortOrder, Fields, Recursive, IncludeItemTypes, EnableImageTypes, Filters, Limit?, StartIndex? | QueryResult |
| getItemDetails | GET | `Users/{userId}/Items/{itemId}` | Fields | MediaItem |
| getSimilarItems | GET | `Items/{itemId}/Similar` | UserId, Limit, ImageTypeLimit, Fields, EnableTotalRecordCount | QueryResult |
| getContainingCollections | GET | `Users/{userId}/Items` | ListItemIds, IncludeItemTypes, Recursive, SortBy, Fields, EnableImageTypes, Limit | QueryResult |
| getItemsByIds | GET | `Users/{userId}/Items` | Ids, Fields, Recursive | QueryResult |
| getItemChapters | GET | `Users/{userId}/Items/{itemId}` | Fields (D:`Chapters`) | MediaItem |
| getPlaybackInfo | POST | `Items/{itemId}/PlaybackInfo` | UserId, AutoOpenLiveStream (D:false), IsPlayback (D:true), @Body PlaybackInfoRequest | PlaybackInfoResponse{MediaSources, PlaySessionId} |
| closeLiveStream | POST | `LiveStreams/Close` | LiveStreamId | Unit |
| getSeasons | GET | `Shows/{seriesId}/Seasons` | UserId, Fields (D:`PrimaryImageAspectRatio`) | QueryResult |
| getEpisodes | GET | `Shows/{seriesId}/Episodes` | UserId, SeasonId, Fields, SortBy, SortOrder | QueryResult |
| findItemsByProviderId | GET | `Users/{userId}/Items` | AnyProviderIdEquals, IncludeItemTypes, Recursive, GroupProgramsBySeries, EnableImageTypes, Fields, Limit | QueryResult (cross-server match) |
| getSeasonsForCrossServerMatch | GET | `Shows/{seriesId}/Seasons` | UserId, Fields (D:`BasicSyncInfo,CommunityRating,ProductionYear,EndDate,Container,IndexNumber`) | QueryResult |
| getEpisodesForCrossServerMatch | GET | `Shows/{seriesId}/Episodes` | UserId, SeasonId, IsMissing, EnableImageTypes, Fields, SortBy, SortOrder | QueryResult |
| getFavoriteItems | GET | `Users/{userId}/Items` | Filters, Recursive, SortBy, SortOrder, Fields, IncludeItemTypes, CollapseBoxSetItems, EnableImageTypes, Limit? | QueryResult |
| getRecentlyPlayedItems | GET | `Users/{userId}/Items` | Filters (D:`IsPlayed`), Recursive, SortBy, SortOrder, Fields, IncludeItemTypes, EnableImageTypes, Limit | QueryResult |
| searchItems | GET | `Users/{userId}/Items` | SearchTerm, Recursive, Fields, IncludeItemTypes, Limit? | QueryResult |
| getItemsByPerson | GET | `Users/{userId}/Items` | PersonIds, Recursive, IncludeItemTypes, SortBy, SortOrder, Fields, Limit? | QueryResult |
| getPersonDetails | GET | `Users/{userId}/Items/{personId}` | Fields (D:`Overview,PremiereDate`) | MediaItem |
| reportPlaybackProgress | POST | `Sessions/Playing/Progress` | @Body PlaybackProgressInfo | Unit |
| reportPlaybackStart | POST | `Sessions/Playing` | @Body PlaybackProgressInfo | Unit |
| reportPlaybackStopped | POST | `Sessions/Playing/Stopped` | @Body PlaybackProgressInfo | Unit |
| updatePlaybackProgress | POST | `Users/{userId}/PlayingItems/{itemId}/Progress` | PositionTicks | Unit |
| stopPlayingItem | DELETE | `Users/{userId}/PlayingItems/{itemId}` | PositionTicks | Unit |
| updateUserData | POST | `Users/{userId}/Items/{itemId}/UserData` | @Body UserDataRequest | Unit |
| markFavorite | POST | `Users/{userId}/FavoriteItems/{itemId}` | – | Unit |
| unmarkFavorite | DELETE | `Users/{userId}/FavoriteItems/{itemId}` | – | Unit |
| hideFromResume | POST | `Users/{userId}/Items/{itemId}/HideFromResume` | Hide (D:true) | Unit |
| markPlayedItem | POST | `Users/{userId}/PlayedItems/{itemId}` | – | Unit |
| deletePlayedItem | DELETE | `Users/{userId}/PlayedItems/{itemId}` | – | Unit |

Extra (non-Retrofit) Emby calls:
* `GET <apiBase>System/Ext/ServerDomains` with `X-Emby-Token` + `X-Emby-Authorization` → `{"ok":bool,"data":[{"name","url"}]}`
  (`server/BackupRouteConfigServerManager$fetchServerDomains$2.java`, `server/ExtServerDomainsResponse.java`, `ExtServerDomainItem.java`).
  Emby-only (Jellyfin → "Jellyfin 不支持获取备用线路，请手动添加"). Used for "获取备选线路" import.
* STRM: when `enableStrmDirectPlay`, fetch STRM file content and play its URL (`defpackage/nx0.java` errors: STRM文件内容为空 / 不是有效的URL).

Field sets observed (`defpackage/*.java` literals): home/library cards
`PrimaryImageAspectRatio,BasicSyncInfo,ProductionYear,PremiereDate,CommunityRating[,ChildCount,UserData]`;
episodes `BasicSyncInfo,CanDelete,PrimaryImageAspectRatio,ProductionYear,PremiereDate,CommunityRating,ChildCount,UserData,SeriesName,ParentIndexNumber,IndexNumber,SeriesId,RunTimeTicks`;
detail (full) `Guid,PresentationUniqueKey,MediaSources,MediaStreams,Path,Size,Bitrate,RunTimeTicks,Container,Overview,Genres,CommunityRating,People,BasicSyncInfo,SeriesName,SeasonName,IndexNumber,IndexNumberEnd,ParentIndexNumber,ParentId,SeriesId,SeasonId,CollectionType,LocationType,ChildCount,ProviderIds,DateCreated,DisplayOrder`;
image types `Primary,Backdrop,Thumb[,Logo]`; aggregate search types `Movie,Series,Episode,BoxSet`; home "my media" types `Series,Movie,Video,MusicVideo,MusicAlbum`.

Library sort → SortBy (`defpackage/xz1.java`, labels `defpackage/pz1.java`):

| enum | label | SortBy |
|---|---|---|
| LAST_CONTENT_ADDED (default) | 最新内容添加 | `DateLastContentAdded,DateCreated,SortName` |
| LAST_CONTENT_PREMIERE_DATE | 最新发布 | `LastContentPremiereDate,PremiereDate,SortName` (HTTP 500 → fallback to LAST_CONTENT_ADDED, `defpackage/lo0.java`) |
| DATE_ADDED | 加入时间 | `DateCreated` |
| TITLE | 标题名称 | `SortName` |
| YEAR | 发行年份 | `ProductionYear,PremiereDate,SortName` |
| IMDB_RATING | IMDb评分 | `CommunityRating,SortName` |
SortOrder `Ascending`/`Descending` (`defpackage/lo0.java`).

### 1.5 URL builders — `data/api/RetrofitClient.java`
* **Image** `getImageUrl$app`: `<apiBase>Items/{itemId}/Images/{imageType}?tag=<tag>&maxWidth=<w>&` + (`Logo` → `Format=png` ; else `Format=jpg&Quality=90`). Default type `Primary`.
* **Person image** `getPersonImageUrl`: `<apiBase>Items/{personId}/Images/Primary?tag=..&maxWidth=..&Format=jpg&Quality=90`.
* **Direct/static video** `getVideoUrl$app`: `<apiBase>videos/{itemId}/stream.{container}?<api_key|ApiKey>=<token>&Static=true&MediaSourceId=<id>&DeviceId=<deviceId>[&StartTimeTicks=<t>]` (default container `mkv`).
* **Transcode (HLS)** `getTranscodedVideoUrl$app`: `<apiBase>Videos/{itemId}/master.m3u8?MediaSourceId=..&DeviceId=..&Container=ts[&StartTimeTicks][&VideoBitRate][&MaxWidth][&MaxHeight][&AudioStreamIndex][&SubtitleStreamIndex][&<tokenParam>=<token>]` (numeric extras only when >0).
* **Subtitle** `getSubtitleUrl`: `<apiBase>Videos/{itemId}/{mediaSourceId}/Subtitles/{index}/Stream.{format}[?StartPositionTicks=..&<tokenParam>=<token>]` (default format `srt`).
* Server-provided `DirectStreamUrl`/`TranscodingUrl`/`DeliveryUrl` go through `resolveMediaUrl`.

Transcode quality options (`data/model/TranscodeQualityOptionKt.java`): 自动, 关闭转码, 4K-200/160/… Mbps (2160),
1080p-60/50/40/30/25/20/15/12/10/8/6/5/4 Mbps (1080), 480p-4/3/2.5 Mbps …; each = label, bitrate, maxHeight.

### 1.6 DeviceProfile — `data/model/DeviceProfileKt.createAndroidTvDeviceProfile(maxBitrate=40_000_000, maxWidth?, maxHeight?)`
```json
{
 "MaxStreamingBitrate": 40000000, "MaxStaticBitrate": 40000000, "MusicStreamingTranscodingBitrate": 40000000,
 "DirectPlayProfiles": [{"Type":"Video","Container":"mov,mp4,mkv,webm,avi,flv,m4v,ts",
   "VideoCodec":"h264,hevc,hev1,vp9,mpeg4,mpeg2video","AudioCodec":"aac,mp3,ac3,eac3,flac,opus,dts,dca,truehd,wav"}],
 "TranscodingProfiles": [{"Type":"Video","Container":"ts","VideoCodec":"h264,hevc","AudioCodec":"aac,mp3,ac3,eac3",
   "Protocol":"hls","Context":"Streaming","MaxAudioChannels":"6","MinSegments":2,"BreakOnNonKeyFrames":true}],
 "CodecProfiles": [
  {"Type":"Video","Codec":"h264","ApplyConditions":[
    {"Condition":"NotEquals","Property":"IsAnamorphic","Value":"true","IsRequired":false},
    {"Condition":"EqualsAny","Property":"VideoProfile","Value":"high|main|baseline|constrained baseline","IsRequired":false},
    {"Condition":"LessThanEqual","Property":"VideoLevel","Value":"80","IsRequired":false},
    {"Condition":"NotEquals","Property":"IsInterlaced","Value":"true","IsRequired":false}]},
  {"Type":"Video","Codec":"hevc","ApplyConditions":[ IsAnamorphic!=true, VideoProfile EqualsAny "high|main|main 10",
    VideoLevel<=175, IsInterlaced!=true ]}],
 "SubtitleProfiles": [ass/Embed, ssa/Embed, subrip/Embed, sub/Embed, pgssub/Embed,
                      subrip/External, sub/External, ass/External, ssa/External, vtt/External],
 "ResponseProfiles": [{"Type":"Video","Container":"m4v","MimeType":"video/mp4"}],
 "ContainerProfiles": []
}
```
If maxWidth/maxHeight >0: upsert `LessThanEqual Width/Height` into every Video CodecProfile.

### 1.7 PlaybackInfoRequest — `data/model/PlaybackInfoRequest.java`
`{DeviceProfile, MaxStreamingBitrate?, MaxWidth?, MaxHeight?, StartTimeTicks?, AudioStreamIndex?, SubtitleStreamIndex?, MediaSourceId?, MaxAudioChannels?, EnableDirectPlay?, EnableDirectStream?, EnableTranscoding?}` (all except DeviceProfile nullable, omitted when null).
Query `UserId`, `AutoOpenLiveStream` (true for live TV), `IsPlayback=true`. Errors: auto-refresh PlaybackInfo and retry (`defpackage/e.java` "自动重试: 已自动刷新 PlaybackInfo N 次").

### 1.8 Progress reporting — `data/api/PlaybackProgressInfo.java`, `defpackage/zx0.java`, `xx0.java`, `by0.java`, `k53.java`
Body fields: `ItemId, PositionTicks, IsPaused, PlayMethod (D:"DirectStream"), CanSeek (D:true), MediaSourceId, PlaySessionId, EventName?, IsMuted(false), PlaybackRate(1), RepeatMode("RepeatNone"), PlaylistIndex(0), PlaylistLength(1), RunTimeTicks?, NowPlayingQueue?`.
* **Start** (`zx0`): `NowPlayingQueue=[{"Id":itemId,"PlaylistItemId":"playlistItem0"}]`, IsPaused=false, PlayMethod = DirectPlay/DirectStream/Transcode.
* **Progress** (`xx0`): `EventName="TimeUpdate"`, IsPaused per state, RunTimeTicks set.
* **Stopped** (`by0`): final PositionTicks, NowPlayingQueue; preceded by a final progress (`r53.java` "event=progress_before_stop").
* Ticks = ms × 10 000. Skipped when no PlaySessionId ("reason=no_play_session").
* Cadence: progress is pushed immediately on pause/resume (`k53` events `progress_now_pause` / `progress_now_playing`)
  and from the player loop via `r53` callbacks (`ll0` cases 13/14). **Periodic interval not statically resolved** — parity target: ~10 s while playing (UNVERIFIED).
* Also: `UserDataRequest {PlaybackPositionTicks, PlayCount?, IsFavorite?, Played?, LastPlayedDate?}` for manual progress/played edits; `hideFromResume` for "删除播放记录".

## 2. Dandanplay danmaku

* Retrofit `data/api/DanmakuApiService.java`, base = user-configured API URL (ensures trailing `/`), up to 5 APIs, polled in order
  (`DanmakuConfig.apiUrls` + `apiNames` + `apiUrlsUseProxy{index:bool}`), client per `"url|useProxy"` (`DanmakuApiClient.java`).
  Default shown in UI: `https://api.dandanplay.net` (`defpackage/b40.java:81`).

| Method | HTTP | Path | Params | Response |
|---|---|---|---|---|
| matchAnime | POST | `api/v2/match` | Body `DanmakuMatchRequest{fileName, fileHash(D:""), fileSize(D:0), videoDuration(D:0), matchMode(D:"hashAndFileName")}` | `{success, errorCode, errorMessage, isMatched, matches:[{episodeId, animeId, animeTitle, episodeTitle, type, typeDescription, shift, imageUrl}]}` |
| searchAnime | GET | `api/v2/search/episodes` | `anime` (required), `episode` (optional) | `{success, errorCode, errorMessage, hasMore, animes:[{animeId, animeTitle, type, typeDescription, episodes:[{episodeId, episodeTitle}]}]}` |
| getBangumi | GET | `api/v2/bangumi/{animeId}` | – | `{bangumi:{animeId, bangumiId, animeTitle, imageUrl, isOnAir, airDay, isFavorited, rating, type, typeDescription, seasons:[{id,name,airDate,episodeCount}], episodes:[...]}}` |
| getDanmaku | GET | `api/v2/comment/{episodeId}` | (auto `withRelated=true` on official host) | `{count, comments:[{p, m}]}` |

* `chConvert` is **not used** anywhere (grep: no occurrences).
* **Official-host auth** (`data/api/DandanplayAuthConfig.java`): only when host equalsIgnoreCase `api.dandanplay.net`:
  - GET + path startsWith `/api/v2/comment/` + no `withRelated` → add `withRelated=true`.
  - Headers `X-AppId: <appId>`, `X-Timestamp: <unix seconds>`, `X-Signature: base64(sha256(appId + timestamp + encodedPath + appSecret))` (UTF-8, std Base64).
  - If id/secret blank → skip auth headers (log "弹弹play官方API鉴权信息未配置").
  - Original embeds official AppId/AppSecret (REDACTED). **Ours: AppId/AppSecret user-configurable.**
* **Match flow** (`defpackage/ja0.java`): priority 1 = per-episode/movie memory (`DanmakuMemory`), priority 2 = season memory (reuse animeId, pick episode N by index / regex `第(\d+)[集话]` + Chinese numerals), then API match/search across configured APIs, else "所有方式均未匹配到弹幕 — 建议：使用手动搜索功能". Manual search from player or phone (port 8768).
* **`p` field parsing** (`defpackage/ka0.java#b`): `p = "time,mode,color,uid..."` split on first three commas:
  `time` float seconds (default 0), `mode` int (default 1), `color` int RGB (default 0xFFFFFF). Rendering
  (`ka0.c`): mode 4 → bottom (only if `showBottomDanmaku`), mode 5 → top (only if `showTopDanmaku`), everything else → scroll (type 1).
  ARGB = color==0 ? 0xFFFFFFFF(-1) : color | 0xFF000000. timeMs = time*1000; entries with time<0 dropped; list sorted by time if unsorted.
  Text `m`: decode HTML entities if contains `&#`; strip `\[[^\]]{1,4}\]` emoji tags if contains `[`.
  Sampling cap: maxCount = clamp(round(20000 × clamp(screenPart,0.05,1)), 2000, 20000) — evenly sampled when exceeded.
* Time offset (`defpackage/o81.java:1571`): adds `timeOffsetSec` to field 0 of `p`, clamped ≥0.

## 3. Trakt — `data/api/TraktApiService.java`, `TraktRetrofitClient.java` (base `https://api.trakt.tv/`)
Headers for authed calls: `Authorization: Bearer <access_token>`, `trakt-api-key: <client_id>`, `trakt-api-version: 2`.
Original embeds client id/secret (64-hex, REDACTED; `defpackage/r74.java`, `u74.java`, `g4.java`, `s64.java`) and actively removes legacy
stored `trakt_client_id/secret` (`u74.java:25-35`). **Ours: user-configurable client id/secret.**

| Method | HTTP | Path | Params/Body |
|---|---|---|---|
| generateDeviceCode | POST | `oauth/device/code` | `{client_id}` → `{device_code,user_code,verification_url,expires_in,interval}` |
| pollDeviceToken | POST | `oauth/device/token` | `{code, client_id, client_secret}` → TraktTokenResponse |
| refreshToken | POST | `oauth/token` | `{refresh_token, client_id, client_secret, redirect_uri:"urn:ietf:wg:oauth:2.0:oob", grant_type:"refresh_token"}` |
| scrobbleStart/Pause/Stop | POST | `scrobble/start|pause|stop` | `{progress: double, movie?|show?+episode?}` |
| addToWatchedHistory | POST | `sync/history` | `{movies?, shows?, episodes?}` |
| removeFromWatchedHistory | POST | `sync/history/remove` | same |
| getMoviePlaybackProgress | GET | `sync/playback/movies` | extended |
| getEpisodePlaybackProgress | GET | `sync/playback/episodes` | extended |
| getMovieWatchedHistory | GET | `sync/history/movies/{id}` | extended |
| getShowWatchedProgress | GET | `shows/{id}/progress/watched` | hidden, specials, count_specials |
| getShowEpisode | GET | `shows/{id}/seasons/{season}/episodes/{episode}` | extended |
| lookupById | GET | `search/{idType}/{id}` | type, extended (idType ∈ imdb/tmdb/tvdb) |
Cloud progress prompt (`defpackage/o81.java`): "发现 Trakt 云端播放进度 / 使用云端进度播放 / 使用本地进度" when difference ≥ `minimumProgressDifferenceSeconds`(60).

## 4. External intro/outro — `data/api/ExternalIntroOutroApi.java`, `IntroOutroResponseParserKt.java`
* IntroDB: `GET https://api.introdb.app/segments`; TheIntroDB: `GET https://api.theintrodb.org/v4/media`.
* Query: `season`, `episode`, then IntroDB: `imdb_id`; TheIntroDB: `tvdb_id` | `tmdb_id` | `imdb_id` (first available), plus
  `mapping=<order>`, `duration_ms=<ms>`, `merge_unknown=false`, `details=true`.
* Headers `Accept: application/json`, `User-Agent: MyEmbyApp/IntroOutro`. Honors `Retry-After` (seconds or HTTP-date); size-capped body ("Marker response too large").
* Response keys parsed: `intro`, `outro`, `credits`, `start_ms`, `end_ms`, `confidence`, `no_intro`, `no_outro`, `episodes`, `versions`, `group_duration_ms`, `is_movie`, `tv`, `season`, `episode`.
  Result `ExternalIntroOutro{intro, outro: SegmentLookup(Missing|Found(ExternalSkipInterval{startMs,endMs,source,confidence?}))}`.
* Privacy: sends only public IDs + season/episode + duration (UI string `defpackage/ti0.java`).

## 5. Other external endpoints
| Purpose | Request | Evidence |
|---|---|---|
| iQiyi search suggestions (云端联想) | `GET https://suggest.video.iqiyi.com/?if=mobile&key=<urlencoded>`; response `{code, data:[{name, cname, link, year, director[], main_actor[], match_part, normalize_query, picture_url}], show_query_count}` | `data/api/IqiyiSuggestApi.java`, `IqiyiSuggestItem.java` |
| ASSRT search | `GET {base}/v1/sub/search?token=<t>&q=<kw>&pos=<i>&cnt=<n>&is_file=1`; reads `sub.subs[]` (videoname, native_name, lang, release_site, filename, upload_time, score…, vote…) | `defpackage/pm.java:90` |
| ASSRT detail | `GET {base}/v1/sub/detail?token=<t>&id=<id>` → `sub.subs[0].filelist[{f,url}]` or `url`; errors via `status/code/errmsg` | `defpackage/qm.java:179` |
| ASSRT download | direct file url; zip extracted (ass/ssa/srt/vtt/sub); RAR unsupported ("当前不支持解压 RAR"); proxy→direct fallback | `defpackage/qm.java`, `lm.java` |
| ASSRT base | `https://api.assrt.net` / `http://api.assrt.net` (protocol option) or user "API 替代域名" | `defpackage/em.java`; built-in token REDACTED in `defpackage/rj2.java:82` (used when user key blank) |
| App update | `GET https://api.github.com/repos/dh374374/ChaiChaiEmbyTV/releases/latest`, headers `Accept: application/vnd.github+json`, `X-GitHub-Api-Version: 2022-11-28`, UA chaichai/0.3.2-alpha5. Parse `tag_name,name,body,html_url,assets[{name,size,browser_download_url}]`. Pick APK matching `Build.SUPPORTED_ABIS` else "universal"; optional `<apk>-api28-30.dm` / `-api31plus.dm` (SDK≥28). Download to `cacheDir/updates/*.part`; slow/failed GitHub → retry via `https://gh-proxy.com/<url>` direct. Install via PackageInstaller (APK+DM "优化安装") or ACTION_VIEW (普通安装). Semver compare in `lk.a`. | `defpackage/hk.java`, `jk.java`, `lk.java`, `r8.java`, `wj.java`, `tk.java` |
| Network test | `GET http://ip-api.com/json/?fields=status,message,country,query` (shows 外网IP/国家; Taiwan→"China(Taiwan)"); plus reachability of `https://www.google.com` and `https://www.baidu.com` | `defpackage/z93.java`, `bv2.java`, `ll0.java` |
| WebDAV sync | `PROPFIND` (Depth:0) / `MKCOL` dir `ChaiChaiEmby/`, `GET`/`PUT` `ChaiChaiEmby/sync-config.json`, Basic auth | `defpackage/kf4.java`; snapshot `yf4.java` {schemaVersion, exportedAtMs, appVersionName, deviceModel, serverState, appSettingsState} |
| Server icon library | `GET <user URL>` → JSON `{name?, description?, icons:[{name,url}]}`-like (`data/repository/ServerIconRepository$IconLibraryPayload.java`, `$IconItemPayload.java`); icon images downloaded & validated | `data/repository/a.java`, `defpackage/ol3.java` |

## 6. Proxy routing — `data/ProxyConfig.java`, `ProxySettings.java`, `data/api/ExternalHttpClient.java`, `RetrofitClient.java`
* Protocols `HTTP | HTTPS | SOCKS5`; optional username/password (proxy authenticator); `bypassLan` → LAN/private hosts direct ("🔓 局域网不代理").
* SOCKS5: remote DNS (dummy 0.0.0.0 resolver so proxy resolves hostnames).
* Per-server `directOnly` bypasses proxy for that Emby server; danmaku per-API `useProxy`; ASSRT `useProxy`; DLNA `dlna_use_proxy_default`.
* ExternalHttpClient RouteModes: FORCE_PROXY (falls back to direct if no valid proxy), FORCE_DIRECT, global.
* mpv does not support SOCKS5 → falls back to Media3 ("mpv 不支持 SOCKS5 代理，本次播放已改用 Media3", `defpackage/qt2.java`).
