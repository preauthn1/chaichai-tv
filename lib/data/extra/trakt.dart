import 'dart:async';
import 'dart:convert';

import '../../app/app_state.dart';
import '../emby/emby_client.dart';
import '../emby/models.dart';

/// Trakt.tv integration: device-code OAuth, scrobble start/pause/stop, cloud-progress
/// comparison. Client ID/secret are user-supplied (Settings ▸ Trakt, or phone console).
class TraktService {
  TraktService(this.app);
  final AppState app;
  static const _base = 'https://api.trakt.tv/';

  bool get enabled => app.settings.b('trakt.enabled') && clientId.isNotEmpty && accessToken != null;
  String get clientId => app.settings.s('trakt.clientId').trim();
  String get clientSecret => app.settings.s('trakt.clientSecret').trim();

  Map<String, dynamic>? get _token {
    final raw = app.settings.privateValue('b.trakt.token');
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw);
      return data is Map<String, dynamic> ? data : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _save(Map<String, dynamic>? token) => app.settings.setPrivateValue('b.trakt.token', token == null ? null : jsonEncode(token));
  String? get accessToken => _token?['access_token'] as String?;
  String? get username => _token?['username'] as String?;

  Dio _dio() {
    final d = buildDio(trustAll: false, proxy: app.proxyFor(media: false), baseUrl: _base, receive: const Duration(seconds: 15));
    d.options.headers.addAll({'trakt-api-version': '2', 'trakt-api-key': clientId, 'Content-Type': 'application/json'});
    return d;
  }

  Future<Map<String, dynamic>> _call(String method, String path, {Object? body, bool auth = true}) async {
    if (auth) await _refreshIfNeeded();
    final d = _dio();
    try {
      final r = await d.request(
        path,
        data: body,
        options: Options(method: method, headers: {if (auth && accessToken != null) 'Authorization': 'Bearer $accessToken'}),
      );
      final code = r.statusCode ?? 0;
      if (code == 401 && auth) throw Exception('Trakt 授权已失效，请重新授权');
      if (code >= 400) throw Exception('Trakt 返回 $code');
      final v = r.data;
      if (v is Map) return v.cast();
      if (v is List) return {'list': v};
      if (v is String && v.isNotEmpty) return (jsonDecode(v) as Map).cast();
      return {};
    } finally {
      d.close(force: true);
    }
  }

  /// Step 1 of device auth: returns user_code / verification_url / device_code / interval.
  Future<Map<String, dynamic>> startDeviceAuth() async {
    if (clientId.isEmpty || clientSecret.isEmpty) throw Exception('请先填写 Trakt Client ID 和 Client Secret');
    return _call('POST', 'oauth/device/code', body: {'client_id': clientId}, auth: false);
  }

  /// Step 2: poll until approved, denied or expired.
  Future<bool> pollDeviceToken(String deviceCode, {required int intervalSec, required int expiresIn, bool Function()? cancelled}) async {
    final deadline = DateTime.now().add(Duration(seconds: expiresIn));
    while (DateTime.now().isBefore(deadline)) {
      if (cancelled?.call() == true) return false;
      await Future<void>.delayed(Duration(seconds: intervalSec.clamp(2, 30)));
      if (cancelled?.call() == true) return false;
      final d = _dio();
      try {
        final r = await d.post('oauth/device/token', data: {'code': deviceCode, 'client_id': clientId, 'client_secret': clientSecret});
        final code = r.statusCode ?? 0;
        if (code == 200) {
          final t = (r.data as Map).cast<String, dynamic>();
          t['obtained_at'] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          await _save(t);
          try {
            final me = await _call('GET', 'users/settings');
            await _save({...t, 'username': (me['user'] as Map?)?['username']});
          } catch (_) {}
          return true;
        }
        if (code == 400) continue; // pending
        if (code == 429) await Future<void>.delayed(const Duration(seconds: 5));
        if (code == 404 || code == 409 || code == 410 || code == 418) return false;
      } finally {
        d.close(force: true);
      }
    }
    return false;
  }

  Future<void> logout() => _save(null);

  Future<void>? _refreshing;
  Future<void> _refreshIfNeeded() => _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    final t = _token;
    if (t == null || t['refresh_token'] == null) return;
    final exp = ((t['obtained_at'] as num?)?.toInt() ?? 0) + ((t['expires_in'] as num?)?.toInt() ?? 0);
    if (DateTime.now().millisecondsSinceEpoch ~/ 1000 < exp - 3600) return;
    final d = _dio();
    try {
      final r = await d.post(
        'oauth/token',
        data: {'refresh_token': t['refresh_token'], 'client_id': clientId, 'client_secret': clientSecret, 'redirect_uri': 'urn:ietf:wg:oauth:2.0:oob', 'grant_type': 'refresh_token'},
      );
      if (r.statusCode == 200 && _token?['refresh_token'] == t['refresh_token']) {
        final n = (r.data as Map).cast<String, dynamic>();
        n['obtained_at'] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        n['username'] = t['username'];
        await _save(n);
      }
    } finally {
      d.close(force: true);
    }
  }

  Map<String, dynamic>? _ids(MediaItem i) {
    final p = i.providerIds;
    final ids = <String, dynamic>{
      if (p['Imdb'] != null) 'imdb': p['Imdb'],
      if (p['Tmdb'] != null) 'tmdb': int.tryParse(p['Tmdb']!) ?? p['Tmdb'],
      if (p['Tvdb'] != null) 'tvdb': int.tryParse(p['Tvdb']!) ?? p['Tvdb'],
    };
    return ids.isEmpty ? null : ids;
  }

  Map<String, dynamic>? _body(MediaItem i, double progress) {
    if (i.isMovie) {
      final ids = _ids(i);
      if (ids == null) return null;
      return {
        'movie': {'title': i.name, 'year': i.productionYear, 'ids': ids},
        'progress': progress,
      };
    }
    if (i.isEpisode) {
      final ids = _ids(i);
      if (ids != null) {
        return {
          'episode': {'ids': ids},
          'progress': progress,
        };
      }
      return null;
    }
    return null;
  }

  Future<void> scrobble(MediaItem i, String action, double progress) async {
    if (!enabled || !app.settings.b('trakt.scrobble')) return;
    final b = _body(i, progress);
    if (b == null) return;
    await _call('POST', 'scrobble/$action', body: b);
  }

  /// Returns a cloud position if it differs from local by more than the threshold.
  Future<Duration?> compareProgress(MediaItem i, Duration local) async {
    if ((!i.isMovie && !i.isEpisode) || !enabled || !app.settings.b('trakt.promptCloud')) return null;
    final list = (await _call('GET', i.isMovie ? 'sync/playback/movies' : 'sync/playback/episodes'))['list'] as List? ?? const [];
    final ids = _ids(i);
    if (ids == null) return null;
    for (final e in list.whereType<Map>()) {
      final m = (e[i.isMovie ? 'movie' : 'episode'] as Map?)?['ids'] as Map?;
      if (m == null) continue;
      final hit = ids.entries.any((k) => '${m[k.key]}' == '${k.value}');
      if (!hit) continue;
      final pct = (e['progress'] as num?)?.toDouble() ?? 0;
      final cloud = Duration(milliseconds: (i.runtime.inMilliseconds * pct / 100).round());
      if ((cloud - local).inSeconds.abs() >= app.settings.i('trakt.minDiffSec') && cloud > local) return cloud;
    }
    return null;
  }

  /// Push local Emby played state of a finished item to history.
  Future<void> addHistory(MediaItem i) async {
    if ((!i.isMovie && !i.isEpisode) || !enabled || !app.settings.b('trakt.syncLocal')) return;
    final ids = _ids(i);
    if (ids == null) return;
    await _call(
      'POST',
      'sync/history',
      body: {
        if (i.isMovie)
          'movies': [
            {'ids': ids, 'watched_at': DateTime.now().toUtc().toIso8601String()},
          ],
        if (i.isEpisode)
          'episodes': [
            {'ids': ids, 'watched_at': DateTime.now().toUtc().toIso8601String()},
          ],
      },
    );
  }
}
