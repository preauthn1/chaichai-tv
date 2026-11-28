import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../../app/redaction.dart';
import 'models.dart';
import 'server_config.dart';

export 'package:dio/dio.dart' show CancelToken, Dio, Options, ResponseType;

const appClientName = 'chaichai';
const appDeviceName = 'AndroidTV';

/// Optional outbound proxy for every app request. When mihomo is running this is its
/// loopback mixed port managed by the app; otherwise a user-configured HTTP/SOCKS5 proxy.
class OutboundProxy {
  const OutboundProxy({required this.scheme, required this.host, required this.port, this.username, this.password});
  final String scheme; // http | socks5
  final String host;
  final int port;
  final String? username, password;

  /// dart:io's findProxy only speaks HTTP CONNECT; SOCKS5 is bridged by the app-local
  /// mihomo listener (see MihomoService), so here we only expose HTTP proxies.
  static const unavailable = OutboundProxy(scheme: 'http', host: '127.0.0.1', port: 0);
  String get pac {
    if (port == 0) throw StateError('所选代理未就绪，请先启动代理再重试');
    return 'PROXY $host:$port';
  }

  String get url => '$scheme://${username != null ? '${Uri.encodeComponent(username!)}:${Uri.encodeComponent(password ?? '')}@' : ''}$host:$port';
}

class EmbyException implements Exception {
  EmbyException(String text, {this.status, this.url}) : message = redactCredentials(text);
  final String message;
  final int? status;
  final String? url;
  bool get unauthorized => status == 401;
  @override
  String toString() => message;
}

/// Builds `MediaBrowser ... ` exactly as the reference client does.
String embyAuthHeader({String token = '', required String deviceId, required String version}) =>
    'MediaBrowser ${token.isNotEmpty ? 'Token="$token", ' : ''}Client="$appClientName", Device="$appDeviceName", DeviceId="$deviceId", Version="$version"';

/// Root URL for API calls: `<base>/emby/` for Emby unless the base already ends with /emby.
String apiBaseUrl(String baseUrl, ServerType type) {
  final b = '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/';
  if (type == ServerType.jellyfin) return b;
  final segs = Uri.parse(b).pathSegments.where((s) => s.isNotEmpty).toList();
  if (segs.isNotEmpty && segs.last.toLowerCase() == 'emby') return b;
  return '${b}emby/';
}

String tokenParam(ServerType t) => t == ServerType.jellyfin ? 'ApiKey' : 'api_key';

HttpClient appHttpClient({required bool trustAll, OutboundProxy? proxy, Duration connect = const Duration(seconds: 15)}) {
  final route = proxy?.pac ?? 'DIRECT';
  final c = HttpClient()..connectionTimeout = connect;
  c.findProxy = (_) => route;
  if (trustAll) c.badCertificateCallback = (_, _, _) => true;
  if (proxy != null) {
    if (proxy.username != null) {
      c.addProxyCredentials(proxy.host, proxy.port, '', HttpClientBasicCredentials(proxy.username!, proxy.password ?? ''));
    }
  }
  return c;
}

Dio buildDio({required bool trustAll, OutboundProxy? proxy, String? baseUrl, Duration receive = const Duration(seconds: 30)}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: baseUrl ?? '',
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: receive,
      sendTimeout: const Duration(seconds: 30),
      responseType: ResponseType.json,
      validateStatus: (s) => s != null && s < 600,
    ),
  );
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () => appHttpClient(trustAll: trustAll, proxy: proxy),
  );
  return dio;
}

const _cardFields = 'MediaSources,PrimaryImageAspectRatio,BasicSyncInfo,ProductionYear,PremiereDate,CommunityRating,ChildCount,UserData';
const _listFields = 'BasicSyncInfo,CanDelete,PrimaryImageAspectRatio,ProductionYear,PremiereDate,CommunityRating,ChildCount,UserData,SeriesName,ParentIndexNumber,IndexNumber,SeriesId,RunTimeTicks';
const detailFields =
    'Guid,PresentationUniqueKey,MediaSources,MediaStreams,Path,Size,Bitrate,RunTimeTicks,Container,Overview,Genres,Studios,CommunityRating,OfficialRating,People,BasicSyncInfo,SeriesName,SeasonName,IndexNumber,IndexNumberEnd,ParentIndexNumber,ParentId,SeriesId,SeasonId,CollectionType,LocationType,ChildCount,ProviderIds,DateCreated,DisplayOrder,UserData,Chapters,PremiereDate,ProductionYear,Taglines,RemoteTrailers';

enum LibrarySort {
  nameAsc('SortName', 'Ascending', '标题正序'),
  nameDesc('SortName', 'Descending', '标题倒序'),
  dateAdded('DateCreated,SortName', 'Descending', '添加时间'),
  premiere('ProductionYear,PremiereDate,SortName', 'Descending', '发行年份'),
  rating('CommunityRating,SortName', 'Descending', '评分'),
  played('DatePlayed,SortName', 'Descending', '最近播放'),
  random('Random', 'Ascending', '随机');

  const LibrarySort(this.sortBy, this.order, this.label);
  final String sortBy, order, label;
  static LibrarySort byName(String? n) => values.firstWhere((e) => e.name == n, orElse: () => dateAdded);
}

/// Thin, typed wrapper over the Emby REST API used by the app.
class EmbyClient {
  EmbyClient({required this.server, required this.deviceId, required this.appVersion, this.proxy, ServerType? type}) : type = type ?? server.serverType ?? ServerType.emby;

  Dio _createDio() {
    final dio = buildDio(trustAll: server.trustAllCerts, proxy: proxy, baseUrl: apiBase);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          o.followRedirects = false;
          o.headers.addAll(mediaHeaders);
          o.headers['Accept'] = 'application/json';
          h.next(o);
        },
      ),
    );
    return dio;
  }

  final ServerConfig server;
  final String deviceId, appVersion;
  final OutboundProxy? proxy;
  final ServerType type;
  Dio? _transport;
  bool _closed = false;

  static final StreamController<ServerConfig> _unauthorized = StreamController.broadcast();
  static Stream<ServerConfig> get unauthorized => _unauthorized.stream;

  String get token => server.accessToken ?? '';
  String get userId => server.userId ?? '';
  String get baseUrl => server.endpoint.baseUrl;
  String get apiBase => apiBaseUrl(baseUrl, type);
  String get userAgent => '$appClientName/$appVersion';
  String get authorization => embyAuthHeader(token: token, deviceId: deviceId, version: appVersion);
  Map<String, String> get mediaHeaders => {
    'User-Agent': userAgent,
    if (type == ServerType.jellyfin) 'Authorization': authorization else ...{'X-Emby-Authorization': authorization, if (token.isNotEmpty) 'X-Emby-Token': token},
  };

  void close() {
    _closed = true;
    _transport?.close(force: true);
  }

  Future<dynamic> _req(String method, String path, {Map<String, dynamic>? query, Object? body, Duration? timeout}) async {
    final q = query == null ? null : (Map.of(query)..removeWhere((k, v) => v == null));
    Response r;
    try {
      if (_closed) throw StateError('服务器连接已关闭');
      r = await (_transport ??= _createDio()).request(
        path,
        queryParameters: q,
        data: body,
        options: Options(method: method, receiveTimeout: timeout, contentType: body == null ? null : Headers.jsonContentType),
      );
    } on DioException catch (e) {
      final msg = switch (e.type) {
        DioExceptionType.connectionTimeout => '连接超时',
        DioExceptionType.receiveTimeout => '读取超时',
        DioExceptionType.badCertificate => '证书校验失败（可在服务器设置中开启忽略证书错误）',
        DioExceptionType.connectionError => '连接失败：${e.error ?? e.message ?? ''}',
        _ => e.message ?? '网络错误',
      };
      throw EmbyException(msg, url: '$apiBase$path');
    }
    final s = r.statusCode ?? 0;
    if (s == 401) {
      if (server.isLoggedIn) _unauthorized.add(server);
      throw EmbyException('登录已失效，请重新登录', status: s, url: '$apiBase$path');
    }
    if (s >= 300 && s < 400) {
      // API redirects are not followed (auth headers must not leave the server); tell the
      // user which address to enter instead of a bare status code.
      final loc = Uri.tryParse(r.headers.value('location') ?? '');
      final target = loc == null ? null : Uri.parse('$apiBase$path').resolveUri(loc);
      final hint = target == null || target.host.isEmpty ? '' : '：${target.scheme}://${target.host}${target.hasPort ? ':${target.port}' : ''}';
      throw EmbyException('服务器地址发生跳转$hint，请在服务器设置里改成跳转后的地址', status: s, url: '$apiBase$path');
    }
    if (s < 200 || s >= 300) throw EmbyException('服务器返回 $s', status: s, url: '$apiBase$path');
    return r.data;
  }

  Map<String, dynamic> _map(dynamic v) => v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};

  // ---- System / auth ----
  Future<PublicSystemInfo> publicInfo() async => PublicSystemInfo(_map(await _req('GET', 'System/Info/Public', timeout: const Duration(seconds: 10))));

  Future<AuthResult> authenticate(String username, String password) async {
    final v = await _req('POST', 'Users/AuthenticateByName', body: {'Username': username, 'Pw': password, 'Password': password});
    final r = AuthResult(_map(v));
    if (r.accessToken.isEmpty) throw EmbyException('登录失败：服务器未返回令牌');
    return r;
  }

  Future<void> logout() async {
    try {
      await _req('POST', 'Sessions/Logout');
    } catch (_) {}
  }

  // ---- Browse ----
  Future<List<MediaItem>> views() async => QueryResult(_map(await _req('GET', 'Users/$userId/Views', query: {'Fields': 'PrimaryImageAspectRatio,ChildCount'}))).items;

  Future<List<MediaItem>> latest({String? parentId, int limit = 20}) async {
    final v = await _req('GET', 'Users/$userId/Items/Latest', query: {'Limit': limit, 'Fields': _cardFields, 'ParentId': parentId, 'EnableImageTypes': 'Primary,Backdrop,Thumb,Logo'});
    return v is List ? v.whereType<Map>().map((m) => MediaItem(m.cast())).toList() : const [];
  }

  Future<List<MediaItem>> resume({int limit = 20}) async => QueryResult(
    _map(
      await _req(
        'GET',
        'Users/$userId/Items/Resume',
        query: {'Limit': limit, 'Recursive': true, 'Fields': _listFields, 'ImageTypeLimit': 1, 'EnableImageTypes': 'Primary,Backdrop,Thumb,Logo', 'MediaTypes': 'Video'},
      ),
    ),
  ).items;

  Future<List<MediaItem>> favorites({int limit = 30}) async => QueryResult(
    _map(
      await _req(
        'GET',
        'Users/$userId/Items',
        query: {
          'Filters': 'IsFavorite',
          'Recursive': true,
          'SortBy': 'DateCreated,SortName',
          'SortOrder': 'Descending',
          'Fields': _cardFields,
          'IncludeItemTypes': 'Movie,Series,BoxSet,Episode',
          'CollapseBoxSetItems': false,
          'Limit': limit,
        },
      ),
    ),
  ).items;

  Future<QueryResult> items({
    String? parentId,
    LibrarySort sort = LibrarySort.dateAdded,
    String? includeTypes,
    String? filters,
    bool recursive = true,
    int start = 0,
    int limit = 60,
    String? genres,
    String? personIds,
    String? ids,
    String? searchTerm,
    String? years,
    bool includeSources = false,
  }) async => QueryResult(
    _map(
      await _req(
        'GET',
        'Users/$userId/Items',
        query: {
          'ParentId': parentId,
          'SortBy': sort.sortBy,
          'SortOrder': sort.order,
          'Fields': includeSources ? '$_listFields,MediaSources' : _listFields,
          'Recursive': recursive,
          'IncludeItemTypes': includeTypes,
          'EnableImageTypes': 'Primary,Backdrop,Thumb,Logo',
          'Filters': filters,
          'Genres': genres,
          'PersonIds': personIds,
          'Ids': ids,
          'SearchTerm': searchTerm,
          'Years': years,
          'StartIndex': start,
          'Limit': limit,
          'EnableTotalRecordCount': true,
        },
      ),
    ),
  );

  Future<MediaItem> item(String id) async => MediaItem(_map(await _req('GET', 'Users/$userId/Items/$id', query: {'Fields': detailFields})));

  Future<List<MediaItem>> seasons(String seriesId) async =>
      QueryResult(_map(await _req('GET', 'Shows/$seriesId/Seasons', query: {'UserId': userId, 'Fields': 'PrimaryImageAspectRatio,UserData,ChildCount'}))).items;

  Future<List<MediaItem>> episodes(String seriesId, {String? seasonId}) async => QueryResult(
    _map(
      await _req(
        'GET',
        'Shows/$seriesId/Episodes',
        query: {
          'UserId': userId,
          'SeasonId': seasonId,
          'Fields': 'Overview,PrimaryImageAspectRatio,UserData,RunTimeTicks,MediaSources,MediaStreams,Path,DateCreated,PremiereDate',
          'SortBy': 'ParentIndexNumber,IndexNumber',
          'SortOrder': 'Ascending',
        },
      ),
    ),
  ).items;

  /// Next-up for a series: the resumable episode if any, else the first unplayed.
  Future<MediaItem?> nextUp(String seriesId) async {
    final r = QueryResult(_map(await _req('GET', 'Users/$userId/Items/Resume', query: {'ParentId': seriesId, 'Limit': 1, 'Recursive': true, 'Fields': _listFields, 'MediaTypes': 'Video'})));
    if (r.items.isNotEmpty) return r.items.first;
    final eps = await episodes(seriesId);
    return eps.where((e) => e.userData?.played != true).firstOrNull ?? eps.firstOrNull;
  }

  Future<List<MediaItem>> similar(String id, {int limit = 16}) async =>
      QueryResult(_map(await _req('GET', 'Items/$id/Similar', query: {'UserId': userId, 'Limit': limit, 'ImageTypeLimit': 1, 'Fields': _cardFields, 'EnableTotalRecordCount': false}))).items;

  Future<List<MediaItem>> containingCollections(String id) async =>
      QueryResult(_map(await _req('GET', 'Users/$userId/Items', query: {'ListItemIds': id, 'IncludeItemTypes': 'BoxSet', 'Recursive': true, 'SortBy': 'SortName', 'Fields': _cardFields, 'Limit': 20})))
          .items;

  Future<QueryResult> personWorks(String personId, {int start = 0, int limit = 60}) async => QueryResult(
    _map(
      await _req(
        'GET',
        'Users/$userId/Items',
        query: {
          'PersonIds': personId,
          'StartIndex': start,
          'Recursive': true,
          'IncludeItemTypes': 'Movie,Series',
          'SortBy': 'ProductionYear,PremiereDate,SortName',
          'SortOrder': 'Descending',
          'Fields': _cardFields,
          'Limit': limit,
        },
      ),
    ),
  );

  Future<List<MediaItem>> byPerson(String personId, {int limit = 100}) async => (await personWorks(personId, limit: limit)).items;

  Future<List<MediaItem>> search(String term, {int limit = 60}) async => QueryResult(
    _map(await _req('GET', 'Users/$userId/Items', query: {'SearchTerm': term, 'Recursive': true, 'Fields': _listFields, 'IncludeItemTypes': 'Movie,Series,Episode,BoxSet,Person', 'Limit': limit})),
  ).items;

  Future<List<MediaItem>> findByProviderId(String provider, String id) async => QueryResult(
    _map(
      await _req(
        'GET',
        'Users/$userId/Items',
        query: {'AnyProviderIdEquals': '$provider.$id', 'IncludeItemTypes': 'Movie,Series', 'Recursive': true, 'Fields': '$_cardFields,ProviderIds,MediaSources', 'Limit': 10},
      ),
    ),
  ).items;

  Future<QueryResult> liveTvChannels({int start = 0, int limit = 200}) async => QueryResult(
    _map(
      await _req(
        'GET',
        'LiveTv/Channels',
        query: {
          'UserId': userId,
          'Fields': 'PrimaryImageAspectRatio,ChannelInfo',
          'EnableImages': true,
          'ImageTypeLimit': 1,
          'EnableImageTypes': 'Primary,Thumb',
          'EnableUserData': true,
          'AddCurrentProgram': true,
          'SortBy': 'SortName',
          'SortOrder': 'Ascending',
          'StartIndex': start,
          'Limit': limit,
        },
      ),
    ),
  );

  // ---- User data ----
  Future<void> setFavorite(String id, bool fav) => _req(fav ? 'POST' : 'DELETE', 'Users/$userId/FavoriteItems/$id');
  Future<void> setPlayed(String id, bool played) => _req(played ? 'POST' : 'DELETE', 'Users/$userId/PlayedItems/$id');
  Future<void> hideFromResume(String id) => _req('POST', 'Users/$userId/Items/$id/HideFromResume', query: {'Hide': true});

  // ---- Playback ----
  Future<PlaybackInfo> playbackInfo(String itemId, Map<String, dynamic> body) async =>
      PlaybackInfo(_map(await _req('POST', 'Items/$itemId/PlaybackInfo', query: {'UserId': userId, 'AutoOpenLiveStream': true, 'IsPlayback': true}, body: body)));

  Future<void> reportStart(Map<String, dynamic> body) => _req('POST', 'Sessions/Playing', body: body);
  Future<void> reportProgress(Map<String, dynamic> body) => _req('POST', 'Sessions/Playing/Progress', body: body);
  Future<void> reportStopped(Map<String, dynamic> body) => _req('POST', 'Sessions/Playing/Stopped', body: body);
  Future<void> closeLiveStream(String liveStreamId) => _req('POST', 'LiveStreams/Close', query: {'LiveStreamId': liveStreamId});

  // ---- URLs ----
  String imageUrl(String itemId, String type, {String? tag, int? maxWidth}) {
    final q = <String>[
      if (tag != null) 'tag=${Uri.encodeQueryComponent(tag)}',
      if (maxWidth != null) 'maxWidth=$maxWidth',
      if (type == 'Logo') 'Format=png' else ...['Format=jpg', 'Quality=90'],
    ];
    return '${apiBase}Items/$itemId/Images/$type?${q.join('&')}';
  }

  String streamUrl(String itemId, String mediaSourceId, String container, {int startTicks = 0, bool staticFile = true}) {
    final q = [
      if (token.isNotEmpty) '${tokenParam(type)}=${Uri.encodeQueryComponent(token)}',
      'Static=$staticFile',
      'MediaSourceId=${Uri.encodeQueryComponent(mediaSourceId)}',
      'DeviceId=${Uri.encodeQueryComponent(deviceId)}',
      if (startTicks > 0) 'StartTimeTicks=$startTicks',
    ];
    return '${apiBase}videos/$itemId/stream.$container?${q.join('&')}';
  }

  String transcodeUrl(String itemId, String mediaSourceId, {int startTicks = 0, int? bitrate, int? maxWidth, int? maxHeight, int? audioIndex, int? subtitleIndex, String? playSessionId}) {
    final q = [
      'MediaSourceId=${Uri.encodeQueryComponent(mediaSourceId)}',
      'DeviceId=${Uri.encodeQueryComponent(deviceId)}',
      'Container=ts',
      if (startTicks > 0) 'StartTimeTicks=$startTicks',
      if ((bitrate ?? 0) > 0) 'VideoBitRate=$bitrate',
      if ((maxWidth ?? 0) > 0) 'MaxWidth=$maxWidth',
      if ((maxHeight ?? 0) > 0) 'MaxHeight=$maxHeight',
      if (audioIndex != null) 'AudioStreamIndex=$audioIndex',
      if (subtitleIndex != null) 'SubtitleStreamIndex=$subtitleIndex',
      if (playSessionId != null) 'PlaySessionId=${Uri.encodeQueryComponent(playSessionId)}',
      'VideoCodec=h264,hevc',
      'AudioCodec=aac,mp3,ac3,eac3',
      if (token.isNotEmpty) '${tokenParam(type)}=${Uri.encodeQueryComponent(token)}',
    ];
    return '${apiBase}Videos/$itemId/master.m3u8?${q.join('&')}';
  }

  String subtitleUrl(String itemId, String mediaSourceId, int index, String format) =>
      '${apiBase}Videos/$itemId/$mediaSourceId/Subtitles/$index/Stream.$format${token.isNotEmpty ? '?${tokenParam(type)}=${Uri.encodeQueryComponent(token)}' : ''}';

  bool ownsUrl(Uri u) {
    final base = Uri.parse(baseUrl);
    final path = base.path.replaceFirst(RegExp(r'/+$'), '');
    return u.isScheme(base.scheme) && u.host == base.host && u.port == base.port && (u.path == path || u.path.startsWith('$path/'));
  }

  /// Keep auth in the server URL. Player-wide headers would also reach CDN redirects.
  String resolve(String raw) {
    final u = Uri.parse(raw);
    if (u.hasScheme || u.hasAuthority) {
      final absolute = Uri.parse(baseUrl).resolveUri(u);
      if (!ownsUrl(absolute)) return absolute.toString();
    }
    var path = u.path.replaceFirst(RegExp(r'^/+'), '');
    final basePath = Uri.parse(baseUrl).path.replaceAll(RegExp(r'^/+|/+$'), '');
    if (basePath.isNotEmpty && path.startsWith('$basePath/')) path = path.substring(basePath.length + 1);
    if (path.toLowerCase().startsWith('emby/')) path = path.substring(5);
    final params = Map.of(u.queryParametersAll);
    final key = params.keys.where((k) => ['api_key', 'apikey'].contains(k.toLowerCase())).firstOrNull;
    if (key != null) {
      final values = params.remove(key)!;
      params[tokenParam(type)] = values;
    } else if (token.isNotEmpty) {
      params[tokenParam(type)] = [token];
    }
    final query = params.isEmpty ? '' : '?${Uri(queryParameters: params).query}';
    return '$apiBase$path$query${u.hasFragment ? '#${u.fragment}' : ''}';
  }
}
