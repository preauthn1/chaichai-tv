import 'settings.dart';

/// Per-item / per-series memories (audio track, subtitle, version, danmaku match,
/// intro/outro marks), stored as small JSON blobs. Bounded LRU so prefs stay small.
class MemoryStore {
  MemoryStore(this._s);
  final Settings _s;
  static const _cap = 800;

  Map<String, dynamic> _bucket(String name) => (_s.blob<Map>('mem.$name') ?? {}).cast<String, dynamic>();

  Future<void> _put(String name, String key, Object? value) async {
    final m = _bucket(name)..remove(key);
    if (value != null) m[key] = value;
    while (m.length > _cap) {
      m.remove(m.keys.first);
    }
    await _s.setBlob('mem.$name', m);
  }

  T? _get<T>(String name, String key) => _bucket(name)[key] as T?;

  String _k(String serverId, String id) => '$serverId/$id';

  // Audio/subtitle choices are remembered per series (or movie) so the next episode keeps them.
  Map<String, dynamic>? audio(String serverId, String groupId) => (_get<Map>('audio', _k(serverId, groupId)))?.cast();
  Future<void> setAudio(String serverId, String groupId, {required String? language, required int index, String? title}) =>
      _put('audio', _k(serverId, groupId), {'language': language, 'index': index, 'title': title});

  Map<String, dynamic>? subtitle(String serverId, String groupId) => (_get<Map>('subtitle', _k(serverId, groupId)))?.cast();
  Future<void> setSubtitle(String serverId, String groupId, {required String? language, required int index, bool off = false, String? title, int delayMs = 0}) =>
      _put('subtitle', _k(serverId, groupId), {'language': language, 'index': index, 'off': off, 'title': title, 'delayMs': delayMs});

  String? version(String serverId, String groupId) => _get<String>('version', _k(serverId, groupId));
  Future<void> setVersion(String serverId, String groupId, String descriptor) => _put('version', _k(serverId, groupId), descriptor);

  /// Danmaku match: {episodeId, animeTitle, episodeTitle, source, offsetSec}
  Map<String, dynamic>? danmaku(String serverId, String itemId) => (_get<Map>('danmaku', _k(serverId, itemId)))?.cast();
  Future<void> setDanmaku(String serverId, String itemId, Map<String, dynamic>? m) => _put('danmaku', _k(serverId, itemId), m);

  /// Series-level danmaku anime id, so episode N+1 can be matched by index directly.
  Map<String, dynamic>? danmakuSeries(String serverId, String seriesId) => (_get<Map>('dmseries', _k(serverId, seriesId)))?.cast();
  Future<void> setDanmakuSeries(String serverId, String seriesId, Map<String, dynamic>? m) => _put('dmseries', _k(serverId, seriesId), m);

  /// Intro/outro marks in seconds, per series (manual marks apply to every episode).
  Map<String, dynamic>? introOutro(String serverId, String groupId) => (_get<Map>('intro', _k(serverId, groupId)))?.cast();
  Future<void> setIntroOutro(String serverId, String groupId, {double? introStart, double? introEnd, double? outroStart}) =>
      _put('intro', _k(serverId, groupId), {'introStart': ?introStart, 'introEnd': ?introEnd, 'outroStart': ?outroStart});
  Future<void> clearIntroOutro(String serverId, String groupId) => _put('intro', _k(serverId, groupId), null);

  List<String> searchHistory() => (_s.blob<List>('search.history') ?? []).map((e) => '$e').toList();
  Future<void> addSearch(String q) async {
    final l = searchHistory()
      ..remove(q)
      ..insert(0, q);
    await _s.setBlob('search.history', l.take(30).toList());
  }

  Future<void> clearSearch() => _s.setBlob('search.history', null);

  Map<String, Object?> exportAll() => {
    for (final n in ['audio', 'subtitle', 'version', 'danmaku', 'dmseries', 'intro']) n: _bucket(n),
    'search': searchHistory(),
  };

  Future<void> importAll(Map<String, dynamic> m) async {
    for (final n in ['audio', 'subtitle', 'version', 'danmaku', 'dmseries', 'intro']) {
      if (m[n] is Map) await _s.setBlob('mem.$n', m[n]);
    }
    if (m['search'] is List) await _s.setBlob('search.history', m['search']);
  }

  Future<int> clear() async {
    var n = 0;
    for (final b in ['audio', 'subtitle', 'version', 'danmaku', 'dmseries', 'intro']) {
      n += _bucket(b).length;
      await _s.setBlob('mem.$b', null);
    }
    return n;
  }
}
