import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';

import '../emby/emby_client.dart';

/// One configured danmaku source (dandanplay-compatible API: official, danmu_api,
/// misaka_danmu_server ...). Up to five, ordered; the first that matches wins.
class DanmakuSource {
  DanmakuSource({required this.name, required this.url, this.enabled = true});
  final String name, url;
  final bool enabled;
  Map<String, dynamic> toJson() => {'name': name, 'url': url, 'enabled': enabled};
  factory DanmakuSource.fromJson(Map<String, dynamic> j) => DanmakuSource(name: '${j['name'] ?? ''}', url: '${j['url'] ?? ''}', enabled: j['enabled'] != false);
  String get base => url.trim().replaceAll(RegExp(r'/+$'), '');
  String get host => Uri.tryParse(base)?.host ?? '';
}

const maxDanmakuSources = 5;

enum DanmakuMode { scroll, bottom, top }

class DanmakuComment {
  const DanmakuComment(this.time, this.mode, this.color, this.text);
  final double time; // seconds
  final DanmakuMode mode;
  final Color color;
  final String text;

  /// dandanplay `p` = "time,mode,color,uid" with mode 1 scroll, 4 bottom, 5 top.
  /// Parsing mirrors the reference app: missing parts fall back to 0s / scroll / white.
  static DanmakuComment? parse(String p, String m) {
    final parts = p.split(',');
    final t = double.tryParse(parts.isNotEmpty ? parts[0] : '') ?? 0;
    if (!t.isFinite) return null;
    final mode = int.tryParse(parts.length > 1 ? parts[1] : '') ?? 1;
    var c = int.tryParse(parts.length > 2 ? parts[2] : '') ?? 0xFFFFFF;
    if (c == 0) c = 0xFFFFFF;
    final text = _clean(m);
    if (text.isEmpty) return null;
    return DanmakuComment(
      t,
      switch (mode) {
        4 => DanmakuMode.bottom,
        5 => DanmakuMode.top,
        _ => DanmakuMode.scroll,
      },
      Color(0xFF000000 | (c & 0xFFFFFF)),
      text,
    );
  }
}

String _clean(String m) {
  var t = m
      .replaceAll(RegExp(r'</?[a-zA-Z]{1,6}[^>]{0,20}>'), '')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&nbsp;', ' ');
  t = t.replaceAllMapped(RegExp(r'&#(x?)([0-9a-fA-F]{1,6});'), (x) {
    final n = int.tryParse(x[2]!, radix: x[1]!.isEmpty ? 10 : 16);
    return n == null || n > 0x10FFFF ? '' : String.fromCharCode(n);
  });
  return t.replaceAll('&amp;', '&').trim();
}

class DanmakuMatch {
  DanmakuMatch({required this.episodeId, required this.animeId, required this.animeTitle, required this.episodeTitle, this.type, this.source, this.shift = 0});
  final int episodeId, animeId;
  final String animeTitle, episodeTitle;
  final String? type, source;
  final double shift;
  Map<String, dynamic> toJson() => {'episodeId': episodeId, 'animeId': animeId, 'animeTitle': animeTitle, 'episodeTitle': episodeTitle, 'type': type, 'source': source, 'shift': shift};
  factory DanmakuMatch.fromJson(Map<String, dynamic> j) => DanmakuMatch(
    episodeId: (j['episodeId'] as num?)?.toInt() ?? 0,
    animeId: (j['animeId'] as num?)?.toInt() ?? 0,
    animeTitle: '${j['animeTitle'] ?? ''}',
    episodeTitle: '${j['episodeTitle'] ?? ''}',
    type: j['type'] as String?,
    source: j['source'] as String?,
    shift: (j['shift'] as num?)?.toDouble() ?? 0,
  );
}

class DanmakuAnime {
  DanmakuAnime(this.animeId, this.title, this.type, this.episodes);
  final int animeId;
  final String title;
  final String? type;
  final List<(int, String)> episodes;
}

/// dandanplay v2 API client with the official-host signature
/// (X-AppId / X-Timestamp / X-Signature = base64(sha256(appId+ts+path+secret))).
class DanmakuApi {
  DanmakuApi(this.source, {this.appId = '', this.appSecret = '', OutboundProxy? proxy}) {
    _dio = buildDio(trustAll: false, proxy: proxy, baseUrl: '${source.base}/', receive: const Duration(seconds: 25));
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          o.headers['User-Agent'] = '$appClientName/danmaku';
          o.headers['Accept'] = 'application/json';
          if (isOfficial && appId.isNotEmpty && appSecret.isNotEmpty) {
            final ts = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
            o.headers['X-AppId'] = appId;
            o.headers['X-Timestamp'] = ts;
            o.headers['X-Signature'] = signature(appId, ts, o.uri.path, appSecret);
          }
          h.next(o);
        },
      ),
    );
  }

  final DanmakuSource source;
  final String appId, appSecret;
  late final Dio _dio;

  bool get isOfficial => source.host.toLowerCase() == 'api.dandanplay.net';

  static String signature(String appId, String ts, String path, String secret) => base64.encode(sha256.convert(utf8.encode('$appId$ts$path$secret')).bytes);

  Future<Map<String, dynamic>> _get(String path, [Map<String, dynamic>? q]) async {
    final r = await _dio.get(path, queryParameters: q);
    if ((r.statusCode ?? 0) >= 400) throw Exception('${source.name} 返回 ${r.statusCode}');
    final d = r.data is String ? jsonDecode(r.data as String) : r.data;
    return (d as Map).cast<String, dynamic>();
  }

  /// POST api/v2/match. matchMode: hashAndFileName | fileNameOnly | hashOnly
  Future<List<DanmakuMatch>> match({required String fileName, String fileHash = '00000000000000000000000000000000', int fileSize = 0, int durationSec = 0, String matchMode = 'fileNameOnly'}) async {
    final r = await _dio.post('api/v2/match', data: {'fileName': fileName, 'fileHash': fileHash, 'fileSize': fileSize, 'videoDuration': durationSec, 'matchMode': matchMode});
    if ((r.statusCode ?? 0) >= 400) throw Exception('${source.name} 匹配失败 ${r.statusCode}');
    final d = (r.data is String ? jsonDecode(r.data as String) : r.data) as Map;
    final list = (d['matches'] as List?) ?? const [];
    return [
      for (final m in list.whereType<Map>())
        DanmakuMatch(
          episodeId: (m['episodeId'] as num?)?.toInt() ?? 0,
          animeId: (m['animeId'] as num?)?.toInt() ?? 0,
          animeTitle: '${m['animeTitle'] ?? ''}',
          episodeTitle: '${m['episodeTitle'] ?? ''}',
          type: (m['typeDescription'] ?? m['type'])?.toString(),
          source: source.name,
          shift: (m['shift'] as num?)?.toDouble() ?? 0,
        ),
    ];
  }

  Future<List<DanmakuAnime>> searchEpisodes(String anime, {String? episode}) async {
    final d = await _get('api/v2/search/episodes', {'anime': anime, if (episode != null && episode.isNotEmpty) 'episode': episode});
    return [
      for (final a in ((d['animes'] as List?) ?? const []).whereType<Map>())
        DanmakuAnime((a['animeId'] as num?)?.toInt() ?? 0, '${a['animeTitle'] ?? ''}', (a['typeDescription'] ?? a['type'])?.toString(), [
          for (final e in ((a['episodes'] as List?) ?? const []).whereType<Map>()) ((e['episodeId'] as num?)?.toInt() ?? 0, '${e['episodeTitle'] ?? ''}'),
        ]),
    ];
  }

  Future<DanmakuAnime?> bangumi(int animeId) async {
    final d = await _get('api/v2/bangumi/$animeId');
    final b = d['bangumi'] as Map?;
    if (b == null) return null;
    return DanmakuAnime(animeId, '${b['animeTitle'] ?? ''}', b['typeDescription'] as String?, [
      for (final e in ((b['episodes'] as List?) ?? const []).whereType<Map>()) ((e['episodeId'] as num?)?.toInt() ?? 0, '${e['episodeTitle'] ?? ''}'),
    ]);
  }

  /// GET api/v2/comment/{id}?withRelated=true&chConvert=0|1|2
  Future<List<DanmakuComment>> comments(int episodeId, {int chConvert = 0}) async {
    final d = await _get('api/v2/comment/$episodeId', {'withRelated': 'true', 'chConvert': chConvert});
    final out = <DanmakuComment>[];
    for (final c in ((d['comments'] as List?) ?? const []).whereType<Map>()) {
      final x = DanmakuComment.parse('${c['p'] ?? ''}', '${c['m'] ?? ''}');
      if (x != null) out.add(x);
    }
    out.sort((a, b) => a.time.compareTo(b.time));
    return out;
  }

  void close() => _dio.close(force: true);
}

/// Filters comments by block words / mode toggles / density cap.
List<DanmakuComment> filterDanmaku(List<DanmakuComment> all, {required List<String> blockWords, bool scroll = true, bool top = true, bool bottom = true, bool colorful = true, int densityPer10s = 0}) {
  final regexes = <RegExp>[];
  final words = <String>[];
  for (final w in blockWords.map((e) => e.trim()).where((e) => e.isNotEmpty)) {
    if (w.length > 2 && w.startsWith('/') && w.endsWith('/')) {
      try {
        regexes.add(RegExp(w.substring(1, w.length - 1)));
      } catch (_) {}
    } else {
      words.add(w);
    }
  }
  final out = <DanmakuComment>[];
  final buckets = <int, int>{};
  for (final c in all) {
    if (c.mode == DanmakuMode.scroll && !scroll) continue;
    if (c.mode == DanmakuMode.top && !top) continue;
    if (c.mode == DanmakuMode.bottom && !bottom) continue;
    if (words.any(c.text.contains) || regexes.any((r) => r.hasMatch(c.text))) continue;
    if (densityPer10s > 0) {
      final b = c.time ~/ 10;
      final n = buckets[b] ?? 0;
      if (n >= densityPer10s) continue;
      buckets[b] = n + 1;
    }
    out.add(colorful || c.color.toARGB32() == 0xFFFFFFFF ? c : DanmakuComment(c.time, c.mode, const Color(0xFFFFFFFF), c.text));
  }
  return out;
}

/// Builds the file name used for matching ("Series S01E02.mkv" style when no path).
String danmakuFileName({required String? path, required String name, String? seriesName, int? season, int? episode}) {
  if (path != null && path.isNotEmpty) {
    final uri = Uri.tryParse(path);
    final filePath = uri != null && (uri.scheme == 'http' || uri.scheme == 'https') ? uri.path : path;
    final f = filePath.split(RegExp(r'[\\/]')).last;
    if (f.isNotEmpty) return f;
  }
  if (seriesName != null && episode != null) {
    final s = (season ?? 1).toString().padLeft(2, '0');
    final e = episode.toString().padLeft(2, '0');
    return '$seriesName S${s}E$e';
  }
  return name;
}
