import 'dart:convert';

import '../../app/app_state.dart';
import '../emby/emby_client.dart';
import '../emby/models.dart';

/// Skip segments in seconds. Any field may be null.
class SkipSegments {
  const SkipSegments({this.introStart, this.introEnd, this.outroStart, this.source = ''});
  final double? introStart, introEnd, outroStart;
  final String source;
  bool get hasIntro => introEnd != null && introEnd! > (introStart ?? 0);
  bool get hasOutro => outroStart != null;
  SkipSegments merge(SkipSegments o) =>
      SkipSegments(introStart: introStart ?? o.introStart, introEnd: introEnd ?? o.introEnd, outroStart: outroStart ?? o.outroStart, source: source.isEmpty ? o.source : source);
}

/// Resolves intro/outro from (priority configurable): manual marks per series,
/// Emby chapter markers, IntroDB (api.introdb.app/segments), TheIntroDB (v4/media).
class IntroOutroService {
  IntroOutroService(this.app);
  final AppState app;

  SkipSegments? _fromChapters(MediaItem i) {
    double? s, e, o;
    for (final c in i.chapters) {
      final mt = (c.markerType ?? '').toLowerCase();
      final n = (c.name ?? '').toLowerCase();
      final t = c.startTicks / 1e7;
      if (mt == 'introstart' || n == 'introstart' || n.contains('片头开始')) s = t;
      if (mt == 'introend' || n == 'introend' || n.contains('片头结束')) e = t;
      if (mt == 'creditsstart' || n == 'creditsstart' || n.contains('片尾')) o = t;
    }
    if (s == null && e == null && o == null) return null;
    return SkipSegments(introStart: s, introEnd: e, outroStart: o, source: '服务器章节');
  }

  SkipSegments? manual(String serverId, MediaItem i) {
    final m = app.memory.introOutro(serverId, i.seriesId ?? i.id);
    if (m == null) return null;
    return SkipSegments(introStart: (m['introStart'] as num?)?.toDouble(), introEnd: (m['introEnd'] as num?)?.toDouble(), outroStart: (m['outroStart'] as num?)?.toDouble(), source: '手动标记');
  }

  Future<SkipSegments?> _external(MediaItem i, {required bool theIntroDb}) async {
    if (!i.isEpisode || i.parentIndexNumber == null || i.indexNumber == null) return null;
    final imdb = i.providerIds['Imdb'];
    final tvdb = i.providerIds['Tvdb'];
    final tmdb = i.providerIds['Tmdb'];
    final q = <String, String>{'season': '${i.parentIndexNumber}', 'episode': '${i.indexNumber}'};
    if (!theIntroDb) {
      if (imdb == null) return null;
      q['imdb_id'] = imdb;
    } else {
      if (tvdb != null) {
        q['tvdb_id'] = tvdb;
      } else if (tmdb != null) {
        q['tmdb_id'] = tmdb;
      } else if (imdb != null) {
        q['imdb_id'] = imdb;
      } else {
        return null;
      }
      q.addAll({'mapping': 'aired', 'duration_ms': '${i.runtime.inMilliseconds}', 'merge_unknown': 'false', 'details': 'true'});
    }
    final base = theIntroDb ? 'https://api.theintrodb.org/v4/media' : 'https://api.introdb.app/segments';
    final dio = buildDio(trustAll: false, proxy: app.proxyFor(media: false), receive: const Duration(seconds: 8));
    try {
      final r = await dio.get(
        base,
        queryParameters: q,
        options: Options(responseType: ResponseType.plain, headers: {'Accept': 'application/json', 'User-Agent': 'chaichai/IntroOutro'}),
      );
      if ((r.statusCode ?? 0) != 200) return null;
      final s = '${r.data}';
      if (s.length > 256 * 1024) return null;
      final j = jsonDecode(s) as Map;
      if ('${j['season']}' != q['season'] || '${j['episode']}' != q['episode']) return null;
      final dur = i.runtime.inMilliseconds;
      (double, double)? iv(Object? o, {required bool outro}) {
        if (o is! Map) return null;
        final sv = o['start_ms'], ev = o['end_ms'];
        final st = sv is num ? sv.toInt() : (theIntroDb && !outro ? 0 : null);
        final en = ev is num ? ev.toInt() : (theIntroDb && outro ? dur : null);
        if (st == null || en == null || st < 0 || en <= st || en > dur || en - st >= dur) return null;
        final conf = o['confidence'];
        if (conf is num && (conf < 0 || conf > 1)) return null;
        return (st / 1000, en / 1000);
      }

      Object? first(Object? v) => v is List ? (v.isEmpty ? null : v.first) : v;
      final intro = iv(first(j['intro']), outro: false);
      final outro = iv(first(j['outro'] ?? j['credits']), outro: true);
      if (intro == null && outro == null) return null;
      return SkipSegments(introStart: intro?.$1, introEnd: intro?.$2, outroStart: outro?.$1, source: theIntroDb ? 'TheIntroDB' : 'IntroDB');
    } catch (_) {
      return null;
    } finally {
      dio.close(force: true);
    }
  }

  Future<SkipSegments?> resolve(String serverId, MediaItem i) async {
    final s = app.settings;
    final manual = this.manual(serverId, i);
    final chap = s.b('skip.useChapters') ? _fromChapters(i) : null;
    SkipSegments? ext;
    if (s.b('skip.introDb')) ext = await _external(i, theIntroDb: false);
    if (ext == null && s.b('skip.theIntroDb')) ext = await _external(i, theIntroDb: true);
    final order = s.b('skip.autoPriority') ? [manual, chap, ext] : [chap, ext, manual];
    SkipSegments? out;
    for (final x in order.whereType<SkipSegments>()) {
      out = out == null ? x : out.merge(x);
    }
    return out;
  }
}
